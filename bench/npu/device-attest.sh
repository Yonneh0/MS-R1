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
#   1. The CHILD's own CPU time (utime+stime from /usr/bin/time, i.e. /proc/PID/stat fields 14+15).
#      Device execution parks in ioctl/poll, so user/real ≪ 1 is expected; user/real approaching
#      nproc means the host did the work.
#      DO NOT substitute /proc/stat totals: those include idle, so their delta is ~nproc x real for
#      EVERY command and the test degenerates (measured: it called the genuine NPU run "host-bound"
#      at ratio 11.97 while the child itself used 0.057 s of CPU in 0.293 s of wall).
#   2. IRQ `aipu` (/proc/interrupts, summed over all CPUs) before and after. Measured: the `.cix`
#      path raises +10,251 interrupts over 2,050 inferences (~5 each) and the host-bound ORT run
#      raises 0, so a delta PROVES device submissions and zero, on this machine, means none happened.
#      That zero is only evidence because the line is known to move for real work: on a machine where
#      the driver polls, IRQ 0 would prove nothing. Say which case you are in when you quote it.
#
# USAGE   device-attest.sh [-n NCORES] -- CMD...      (anything after -- is run verbatim, timed)
#                           -n overrides nproc for the band check; use it when the command is threaded.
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

MEASURE=""
if [ -x /usr/bin/time ]; then
  # -o keeps the three numbers off the command's own stdout/stderr so they can be parsed.
  MEASURE=/usr/bin/time
else
  printf 'device-attest: /usr/bin/time not found; falling back to the shell builtin, which reports\n' >&2
  printf '  the shell and its children together (still the child CPU for a single command).\n' >&2
fi

TMP=$(mktemp) || exit 1
trap 'rm -f "$TMP"' EXIT INT TERM

irq_b=$(irq_sum)
if [ -n "$MEASURE" ]; then
  "$MEASURE" -p -o "$TMP" "$@"; rc=$?
  real=$(awk '/^real /{print $2}' "$TMP"); user=$(awk '/^user /{print $2}' "$TMP")
  sys=$(awk '/^sys /{print $2}' "$TMP")
else
  ( TIMEFORMAT='%R %U %S'; time "$@" ) > /dev/null 2> "$TMP"; rc=$?
  real=$(awk '{print $1}' "$TMP"); user=$(awk '{print $2}' "$TMP"); sys=$(awk '{print $3}' "$TMP")
fi
irq_a=$(irq_sum)

# Quote every -v value: an unquoted `$real` with a space word-splits and awk then reads the tail as a
# FILE name and prints nothing at all.
awk -v real="$real" -v user="$user" -v sys="$sys" -v ncpu="$NCPU" \
    -v ib="$irq_b" -v ia="$irq_a" -v rc="$rc" '
BEGIN {
  ratio = (real + 0 > 0) ? (user + 0) / (real + 0) : 0
  irqdev = (ib == "absent" || ia == "absent")
  printf "child: real %.3f s  user %.3f s  sys %.3f s  ->  user/real %.2f cores (nproc=%s)\n",
         real + 0, user + 0, sys + 0, ratio, ncpu
  if (irqdev) printf "irq aipu: line absent (no aipu in /proc/interrupts - not an NPU measurement)\n"
  else        printf "irq aipu delta %d (%s -> %s)\n", ia - ib, ib, ia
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
