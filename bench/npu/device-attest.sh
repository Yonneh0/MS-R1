#!/bin/sh
# device-attest.sh — decide whether a command's compute happened on the MS-R1 NPU or on the CPU.
#
# WHY THIS EXISTS. An ONNX Runtime execution provider that does not support a graph leaves it on the
# host, and a run can be byte-exact against a golden output *because the host computes the same
# thing*. Correctness therefore proves nothing about which device computed. Measured here:
# `MatMulInteger` on `ZhouyiExecutionProvider` returned mismatches=0 maxdiff=0 at 0.212 TOPS with
# `real 20.970 user 247.186` — 11.8 cores busy — against the same graph forced to
# `CPUExecutionProvider` at the same median time. That is a CPU benchmark wearing an NPU label.
# docs/platform/npu-zhouyi.md §5b states the rule this script implements; §5 has the failure it catches.
#
# THE TWO TESTS
#   1. The CHILD's own CPU time (utime+stime of the timed command, not of this script). Device
#      execution parks in ioctl/poll, so user/real << 1 is expected; user/real approaching nproc
#      means the host did the work.
#      DO NOT substitute /proc/stat totals: those include idle, so their delta is ~nproc x real for
#      EVERY command and the test degenerates (measured: it called the genuine NPU run "host-bound"
#      at ratio 11.97 while the child itself used 0.057 s of CPU in 0.293 s of wall).
#   2. IRQ `aipu` (/proc/interrupts, summed over all CPUs) before and after. Measured: the `.cix`
#      path raises +10,251 interrupts over 2,050 inferences (~5 each) and the host-bound ORT run
#      raises 0, so a delta PROVES device submissions and zero, on this machine, means none happened.
#      That zero is only evidence because the line is known to move for real work: on a machine where
#      the driver polls, IRQ 0 would prove nothing. Say which case you are in when you quote it.
#
# THE TIMING SOURCE, AND WHY IT IS CHOSEN THIS WAY. /usr/bin/time is NOT installed on this board, and
# the shell-builtin fallback is a trap: under dash, TIMEFORMAT is ignored, `time` prints
# `real 0m11.000s`, and a parser expecting three numbers returns real=0.000 (from the word "real"),
# user=11.000 (the leading digits of "0m11.000s") — a self-consistent-looking line whose ratio is
# nonsense, and which this script then called "consistent with device execution" for a command that
# had died in 0 s (ModuleNotFoundError). So: bash is used when present (its `time` honours TIMEFORMAT
# and reports the timed pipeline's rusage), and EVERY number is validated before any verdict is
# printed. Nonsense in the measurement produces "NOT MEASURED", never a verdict.
#
# USAGE   device-attest.sh [-n NCORES] -- CMD...      (anything after -- is run verbatim, timed)
#         -n overrides nproc for the band check; use it when the command is threaded.
# Output: the measurement, then a verdict. Exit status is the command's.
set -u

NCPU=""
while [ $# -gt 0 ]; do
  case "$1" in
    -n) NCPU="$2"; shift 2 ;;
    --) shift; break ;;
    *) printf 'device-attest: unknown argument %s (usage: device-attest.sh [-n NCORES] -- CMD)\n' "$1" >&2; exit 4 ;;
  esac
done
[ $# -gt 0 ] || { echo 'device-attest: nothing to run (put the command after --)' >&2; exit 4; }
[ -n "$NCPU" ] || NCPU=$(nproc)

irq_sum() {
  # The line looks like `245: 0 0 ... PDCv1 327 Level  aipu`; sum the per-CPU counters.
  awk '/aipu[[:space:]]*$/{ s=0; for (i=2;i<=NF;i++) if ($i ~ /^[0-9]+$/) s+=$i; print s; found=1 }
       END { if (!found) print "absent" }' /proc/interrupts
}

isnum() { case "$1" in *[!0-9.]*|'') return 1 ;; *) return 0 ;; esac; }

TMP=$(mktemp) || exit 1
trap 'rm -f "$TMP"' EXIT INT TERM

irq_b=$(irq_sum)
if [ -x /usr/bin/time ]; then
  # -o keeps the three numbers off the command's own stdout/stderr so they can be parsed.
  /usr/bin/time -p -o "$TMP" "$@"; rc=$?
  real=$(awk '/^real /{print $2}' "$TMP"); user=$(awk '/^user /{print $2}' "$TMP")
  sys=$(awk '/^sys /{print $2}' "$TMP")
  HOW="/usr/bin/time"
elif [ -x /bin/bash ]; then
  # bash honours TIMEFORMAT; `_` absorbs $0 so "$@" is exactly the requested command.
  # The child's stderr must NOT land in the timing file: doing so made the parser read the child's
  # own traceback as the numbers (measured: "child exit 1. Raw timing output:" followed by an ORT
  # traceback and, on its last line, the real timing). So FD 3 is the real stderr, the child writes
  # there, and only bash's `time` line reaches $TMP.
  exec 3>&2
  /bin/bash -c 'TIMEFORMAT="%R %U %S"; time "$@" 2>&3' _ "$@" 2> "$TMP"; rc=$?
  exec 3>&-
  real=$(awk 'END{print $1}' "$TMP"); user=$(awk 'END{print $2}' "$TMP")
  sys=$(awk 'END{print $3}' "$TMP")
  HOW="/bin/bash builtin time"
else
  printf 'device-attest: no usable timing source (/usr/bin/time absent, no /bin/bash)\n' >&2
  printf '  The /bin/sh builtin cannot be used: dash ignores TIMEFORMAT.\n' >&2
  "$@"; rc=$?
  printf 'NOT MEASURED (no timing source). child exit %s\n' "$rc"
  exit "$rc"
fi
irq_a=$(irq_sum)

# Validate before concluding anything. A ratio can only be believed if all three fields are numbers,
# the wall time is nonzero, and the CPU total is not physically impossible for the elapsed wall time.
if ! isnum "$real" || ! isnum "$user" || ! isnum "$sys"; then
  printf 'NOT MEASURED: timing source produced non-numeric fields (real=[%s] user=[%s] sys=[%s], source=%s)\n' \
         "$real" "$user" "$sys" "$HOW"
  printf 'child exit %s. Raw timing output:\n' "$rc"; sed -e 's/^/  /' "$TMP"
  exit "$rc"
fi

# Quote every -v value: an unquoted `$real` containing a space word-splits and awk then reads the tail
# as a FILE name and prints nothing at all.
awk -v real="$real" -v user="$user" -v sys="$sys" -v ncpu="$NCPU" \
    -v ib="$irq_b" -v ia="$irq_a" -v rc="$rc" -v how="$HOW" '
BEGIN {
  r = real + 0; u = user + 0; s = sys + 0
  printf "child (via %s): real %.3f s  user %.3f s  sys %.3f s  ->  user/real %.2f cores (nproc=%s), exit %s\n",
         how, r, u, s, (r > 0 ? u / r : 0), ncpu, rc
  if (ib == "absent" || ia == "absent")
    printf "irq aipu: line absent (no aipu in /proc/interrupts - not an NPU measurement)\n"
  else
    printf "irq aipu delta %d (%s -> %s)\n", ia - ib, ib, ia

  # Impossible measurement: more CPU than nproc could have burned in the elapsed wall time.
  if (r <= 0 || (u + s) > 1.6 * ncpu * r) {
    printf "NOT MEASURED: real=%.3f but user+sys=%.3f is impossible on %s cores in that time.\n", r, u + s, ncpu
    printf "The timing source lied; there is no verdict. Do not quote a ratio from this run.\n"
    exit rc + 0
  }
  # A child that did nothing is not a child that parked on a device.
  if (r < 0.05 && (u + s) < 0.05) {
    printf "NOT MEASURED: the child did essentially no work (real %.3f s, cpu %.3f s, exit %s).\n", r, u + s, rc
    printf "Fix whatever failed before reading anything into the ratio or the IRQ delta.\n"
    exit rc + 0
  }
  ratio = u / r
  if (ratio >= 0.8 * ncpu)
    printf "VERDICT: host-CPU bound. The host did the work; this figure is NOT a device figure.\n"
  else if (ratio <= 0.3)
    printf "VERDICT: consistent with device execution (the child parked). Confirm with the IRQ delta.\n"
  else
    printf "VERDICT: INCONCLUSIVE (between the bands). Make the timed loop dominate setup.\n"
  printf "Setup counts: import/compile/graph-load/first-touch are host CPU. If setup is most of the\n"
  printf " run, raise --iters until the loop dominates or the verdict is not about the loop.\n"
  exit rc + 0
}'
