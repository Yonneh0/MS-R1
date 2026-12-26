#!/bin/sh
# ort-models-attest.sh — run every ORT model the vendor ships for the Zhouyi EP, attested.
#
# WHY. The board ships 9 int8/QDQ models under /usr/share/cix/testdata/npu/onnxruntime/ precisely for
# `ZhouyiExecutionProvider`, and the question "can the ORT route produce a defensible NPU number?" is
# answered by running all of them, not by reasoning about one op. Each run is wrapped in
# device-attest.sh, so a model that "succeeds" on the host is reported as what it is (see
# docs/platform/npu-zhouyi.md §5: `QLinearAdd_uint8` exits 0 with "Total errors: 0" and zero `aipu`
# interrupts; `MatMulInteger` returns a byte-exact golden at 0.212 TOPS with 11.8 cores busy).
#
# LAUNCHING THE VENDOR SCRIPT. /usr/share/cix/bin/npu/run_model.py is not pip-installed and the system
# python3 has no `onnxruntime` (ModuleNotFoundError), which makes the vendor example look broken. The
# vendor ships the EP as WHEELS in /usr/share/cix/pypi/ (onnxruntime_zhouyi-1.19.0-cp311,
# ZhouyiOperators_x2-24.12.16) and nothing installs them; this script uses an unpacked copy via
# PYTHONPATH. Set ORT_PY to any unpacked location holding `onnxruntime/` + `ZhouyiOperators/`.
#
# USAGE  ort-models-attest.sh [MODEL_DIR]     default /usr/share/cix/testdata/npu/onnxruntime
#        ORT_PY=/path/to/unpacked/ort  RUN_TIMEOUT=180  overrides
# Output: one line per model: name | exit | irq delta | real/user. Evidence, not a result: the doc
# line is what gets updated. Nothing here writes to the board beyond /tmp.
set -u

DATA=${1:-/usr/share/cix/testdata/npu/onnxruntime}
ORT_PY=${ORT_PY:-/usr/src/msr1-bench/ort}
RUN_TIMEOUT=${RUN_TIMEOUT:-180}
ATTEST=${ATTEST:-/usr/src/msr1-bench/device-attest.sh}
RUNNER=${RUNNER:-/usr/share/cix/bin/npu/run_model.py}

[ -d "$DATA" ]    || { echo "no model dir: $DATA" >&2; exit 4; }
[ -x "$ATTEST" ]  || { echo "no device-attest.sh at $ATTEST" >&2; exit 4; }
[ -d "$ORT_PY/onnxruntime" ] || { echo "no onnxruntime under $ORT_PY (set ORT_PY)" >&2; exit 4; }

# The input file differs per model: some carry test_data_set_0/, some a bare input_0.pb.
pick_input() {
  for c in test_data_set_0/input_0.pb input_0.pb; do
    [ -f "$1/$c" ] && { printf '%s' "$c"; return 0; }
  done
  return 1
}

printf '%-24s %-6s %-10s %s\n' MODEL EXIT "IRQ_delta" "real_s user_s (ratio)"
for d in "$DATA"/*/; do
  name=$(basename "$d")
  inp=$(pick_input "$d") || { printf '%-24s %s\n' "$name" "no-input-file"; continue; }
  m=$(ls "$d"/*.onnx 2>/dev/null | head -1)
  [ -n "$m" ] || { printf '%-24s %s\n' "$name" "no-onnx"; continue; }
  out=$("$ATTEST" -- sh -c "cd '$d' && PYTHONPATH=$ORT_PY timeout $RUN_TIMEOUT python3 $RUNNER -m $(basename "$m") -i $inp -e ZHOUYI >/dev/null 2>&1" 2>&1)
  rc=$?
  irq=$(printf '%s' "$out" | sed -n 's/.*irq aipu delta \(-\?[0-9]*\).*/\1/p' | head -1)
  tl=$(printf '%s' "$out" | sed -n 's/.*real \([0-9.]*\) s  user \([0-9.]*\) s.*user\/real \([0-9.]*\) cores.*/\1 \2 (\3)/p' | head -1)
  nm=$(printf '%s' "$out" | sed -n 's/.*exit \([0-9]*\)$/\1/p' | head -1)
  printf '%-24s %-6s %-10s %s\n' "$name" "${nm:-$rc}" "${irq:-?}" "${tl:-no-timing}"
done
