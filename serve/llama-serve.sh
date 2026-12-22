#!/bin/sh
# llama-serve.sh -- the door for R1's llama.cpp serve (docs/services.md sec.5 shape).
# Deployed copy: /home/llama/llama-serve.sh, owned llama:llama, 0755.
# Unit: /etc/systemd/system/llama-serve.service  (staged DISABLED; see the note at the bottom)
#
# Naming follows the fleet standard: unit <backend>-serve.service, door
# /home/<backend>/<backend>-serve.sh, root /home/<backend>, logs /home/<backend>/logs/.
# No model name and no quant in the unit name -- the model is data, named by --alias below,
# so swapping the quant never renames a unit or breaks a route (services.md sec.6: routes
# address ports; alias changes are the thing that must be edited in cordis.patch.yml).
#
# WHY NO SPECULATION HERE.
# gap-analysis.md:131 makes the serving config conditional: "MTP needle gate ... -> PASS =>
# serving config --spec-type draft-mtp --spec-draft-n-max 3". That gate has never produced a
# verdict on this box: docs/llama-cpp/needle-mtp-checkpoint.md ends at a RESUME PLAN written
# after the board was reflashed mid-run (its own line 118 predicts NEEDLE_DIVERGE @ 75 from
# salvaged prefixes, which is a prediction, not a result), and upstream PR #34213 records
# draft-mtp diverging across repeated requests on Qwen4 servers. Absent a recorded PASS the
# honest config is the plain arm. Adding draft-mtp is a bench decision with a bq run-id in
# front of it, not a flag to sprinkle in.
#
# CORES: pinned to the big eight (0,1,6-11), the same set gate-qwen4.sh measures. Serving
# past the big-core count is a measured decode collapse (-42%), see bench/gate-qwen4.sh.
#
# RAM: no swap on this box (free -b: Swap total 0), 66,896,535,552 B total, 58,752,397,312
# available at 05:19 UTC. The IQ4_XS pair is 32,036,540,704 B; mmap+mlock therefore holds
# ~30 GiB resident, which fits. MemoryHigh in the unit, never MemoryMax.

ENGINE=${ENGINE:-/home/llama/llama.cpp/build-cpu}
ROOT=${ROOT:-/home/llama}
MODELDIR=${MODELDIR:-/srv/models/Qwen4-35B-A3B}
MODEL=${MODEL:-$MODELDIR/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf}
LOGDIR=${LOGDIR:-/home/llama/logs}
PORT=${PORT:-8080}
ALIAS=${ALIAS:-qwen4-35b-a3b:iq4_xs}
BIN=${BIN:-$ENGINE/bin/llama-server}
BIG8=${BIG8:-0,1,6-11}
CTX=${CTX:-8192}
UBATCH=${UBATCH:-512}
BATCH=${BATCH:-2048}
THREADS=${THREADS:-8}

mkdir -p "$LOGDIR"
export LD_LIBRARY_PATH="$ENGINE/bin${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

log() { printf '%s llama-serve %s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" "$*" >>"$LOGDIR/llama-serve.log"; }

# PORT GUARD FIRST, before any model work. :8080 is the primary serve port and it is
# exclusive; another engine already holding it means this unit must not compete, and
# exiting 0 (not failing) keeps systemd from restarting into a loop against a healthy
# neighbour. X1's llama-serve lane is guarded the same way ("8080 guarded").
if ss -ltn "sport = :$PORT" 2>/dev/null | grep -q LISTEN; then
	log "port $PORT already listening -- not starting (exit 0)"
	printf 'llama-serve: port %s already in use, exiting 0\n' "$PORT"
	exit 0
fi

[ -x "$BIN" ]   || { log "FATAL engine missing: $BIN"; exit 1; }
[ -r "$MODEL" ] || { log "FATAL model unreadable: $MODEL"; exit 1; }

log "start bin=$BIN head=$(cd /home/llama/llama.cpp 2>/dev/null && git rev-parse --short HEAD 2>/dev/null) alias=$ALIAS port=$PORT ctx=$CTX cores=$BIG8 t=$THREADS"

# --load-mode mmap+mlock: the flag surface moved (--mlock/--no-mmap are gone); verified
# against this build's own --help dump, build-cpu/llama-server-help.txt.
taskset -c "$BIG8" "$BIN" \
	-m "$MODEL" \
	--alias "$ALIAS" \
	--host 127.0.0.1 --port "$PORT" \
	-ngl 0 -t "$THREADS" \
	-c "$CTX" -b "$BATCH" -ub "$UBATCH" \
	--load-mode mmap+mlock \
	>>"$LOGDIR/llama-serve.err.log" 2>&1
rc=$?
log "exit rc=$rc"
exit $rc
