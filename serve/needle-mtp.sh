#!/bin/bash
# =============================================================================
# needle-mtp.sh — MTP needle-gate: the acceptance bar for enabling draft-mtp
# in serving on MS-R1 (Qwen4-35B-A3B-UD-IQ4_XS, build-b1, CPU-only).
#
# Gate design (lead task, 2026-12-19):
#   One llama-server instance per arm; identical flags except speculation:
#     arm-plain : -ngl 0 -t 8 -c 8192                              (no spec)
#     arm-mtp   : -ngl 0 -t 8 -c 8192 --spec-type draft-mtp --spec-draft-n-max 3
#   Both arms temp 0 / top_k 1 per request (greedy). One deterministic ~6K-
#   token context (gen-needle-style seeded filler sentences) carries three
#   RECORD-NEEDLE codeword lines at ~25/50/75% depth, generated BEFORE any
#   server starts ($ND/mtp-ctx.txt). Each depth gets ONE /completion request
#   asking to quote that depth's needle (n_predict 48). Verdicts:
#     NEEDLE_OK      mtp answers == plain answers at every depth AND mtp
#                    recall of every planted codeword
#     NEEDLE_DIVERGE mtp recall OK but answers differ somewhere
#                    (first-divergence depth reported; cf. upstream #25618:
#                    draft-mtp diverges from vanilla on quantized targets)
#     NEEDLE_CORRUPT mtp recall fails somewhere / probe answers missing
#   Supplementary (lead decision 2026-12-19): after the three official 48-
#   token probes, each arm fires ONE depth-75 probe with n_predict 96 on the
#   same warm instance (KV-cache makes it ~free) to prove recall headroom.
#   Judge rule: identical truncation in BOTH arms at a depth (both hit the
#   48-token cap, answers byte-identical) => WARNING truncated:true, never
#   NEEDLE_CORRUPT; recall-fail without that explanation => CORRUPT.
#   Contingency (lead decision rule 2, 2026-12-19): if MTP fails depth-75
#   CONTENT with adequate budget while plain retrieves, a third arm "dflash"
#   (suggested port 8092; -md dflash2-f16.gguf --spec-type draft-dflash2
#   --spec-draft-n-max 3) runs through the identical harness; the judge then
#   reports a DFLASH-N3 CERTIFIED line alongside the verdict (never changes
#   the MTP verdict — the numbers decide).
#
# Usage:
#   bash needle-mtp.sh gen                     generate ctx/questions/needles
#   bash needle-mtp.sh arm <plain|mtp|dflash> PORT   run one arm (see usage)
#   bash needle-mtp.sh judge                   compare arms -> $ND/verdict.txt
#
# Board orchestration (sequential; each arm under bq):
#   bash /root/msr1/needle-mtp.sh gen
#   /root/msr1/bq run needle-plain -- bash /root/msr1/needle-mtp.sh arm plain 8090
#   /root/msr1/bq run needle-mtp   -- bash /root/msr1/needle-mtp.sh arm mtp 8091
#   bash /root/msr1/needle-mtp.sh judge
#
# The arm subcommand first waits for a quiet board (no llama-cli/llama-server/
# llama-bench process, no pshape.sh battery, no foreign bq run): poll 60 s,
# up to NMTP_QUIET_MIN minutes (default 30). It also reports whether
# /root/msr1/pshape.out carries PSHAPE-DONE — warning only; the marker is
# appended by the battery owner, so process quiescence is the real gate.
# Server is killed by exact PID (saved from $!) on every exit path.
#
# Env overrides: NMTP_WORKDIR (=/root/msr1), NMTP_NEEDLE_DIR, NMTP_MODEL,
#   NMTP_SERVER, NMTP_DRAFTER, NEEDLE_SENTENCES (=210), NMTP_READY_TIMEOUT
#   (=300), NMTP_QUIET_MIN (=30), NMTP_PROBE_TIMEOUT (=900).
# =============================================================================
set -u
export LC_ALL=C

WORKDIR="${NMTP_WORKDIR:-/root/msr1}"
ND="${NMTP_NEEDLE_DIR:-$WORKDIR/needle}"
MODEL="${NMTP_MODEL:-$WORKDIR/models/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf}"
SERVER="${NMTP_SERVER:-$WORKDIR/build-b1/bin/llama-server}"
DRAFTER="${NMTP_DRAFTER:-$WORKDIR/models/dflash2-f16.gguf}"
PSHAPE_OUT="$WORKDIR/pshape.out"

CTX=8192
THREADS=8
NGL=0
# 210 filler sentences -> ~6.6K tokens with question (calibrated 2026-12-19:
# 300-sentence ctx+question measured 9351 tokens server-side, ~2.03 tok/word,
# ~30.4 tok/filler; 8192 ctx leaves ~1.5K headroom for n_predict 48).
NEEDLE_SENTENCES="${NEEDLE_SENTENCES:-210}"
READY_TIMEOUT="${NMTP_READY_TIMEOUT:-300}"
QUIET_MIN="${NMTP_QUIET_MIN:-30}"
QUIET_POLL=60
PROBE_TIMEOUT="${NMTP_PROBE_TIMEOUT:-900}"
PROBE_TOKENS=48
DEPTHS="25 50 75"

# codewords planted in the context (one per depth, in DEPTHS order)
CODEWORDS="Q4X7-25-MR1-A8842 Q4X7-50-MR1-B7391 Q4X7-75-MR1-C6158"

SRV_PID=""

ts()  { date -u '+%Y-%m-%dT%H:%M:%SZ'; }
log() { printf '[%s] %s\n' "$(ts)" "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 2; }

usage() {
  cat <<'EOF'
needle-mtp.sh — MTP needle-gate (MS-R1, Qwen4-35B-A3B-UD-IQ4_XS, build-b1)

usage: needle-mtp.sh <gen|arm|judge> [args]

  gen                    write $ND/{mtp-ctx.txt,q25.txt,q50.txt,q75.txt,needles.txt}
                         (deterministic; NEEDLE_SENTENCES fillers, default 210)
  arm <plain|mtp|dflash> PORT
                         wait for quiet board, start llama-server (-ngl 0 -t 8
                         -c 8192; mtp adds --spec-type draft-mtp
                         --spec-draft-n-max 3; dflash adds -md <drafter>
                         --spec-type draft-dflash2 --spec-draft-n-max 3),
                         run 3 /completion probes (n_predict 48, temp 0)
                         + 1 supplementary depth-75 probe (n_predict 96),
                         kill server by exact PID, write answers + status.
                         Ports: plain 8090, mtp 8091, dflash 8092.
  judge                  compare plain vs mtp answers + planted codewords,
                         write $ND/verdict.txt (NEEDLE_OK / NEEDLE_DIVERGE /
                         NEEDLE_CORRUPT); exit 0 only on NEEDLE_OK

env: NMTP_WORKDIR NMTP_NEEDLE_DIR NMTP_MODEL NMTP_SERVER NEEDLE_SENTENCES
     NMTP_DRAFTER NMTP_READY_TIMEOUT NMTP_QUIET_MIN NMTP_PROBE_TIMEOUT
EOF
}

# ------------------------------------------------------------- quiet gate ---
llama_pids() {
  { pgrep -x llama-cli 2>/dev/null; pgrep -x llama-server 2>/dev/null;
    pgrep -x llama-bench 2>/dev/null; } | sort -u | tr '\n' ' '
}

my_ancestors() {  # space-separated pid list from $$ upward, excluding 1
  local cur=$$ out=""
  while [ -n "$cur" ] && [ "$cur" != "1" ]; do
    out="$out$cur "
    cur=$(ps -o ppid= -p "$cur" 2>/dev/null | tr -d '[:space:]')
  done
  printf '%s' "$out"
}

foreign_bq_pids() {  # 'bq run' processes outside our own process tree
  # A candidate is ours when its ppid-chain touches any of our ancestors:
  # that covers bq itself, its monitor subshell (same argv, sibling of this
  # script) and anything we spawn. Genuine foreign runs share no chain element
  # (we never compare against pid 1, which every chain ends at).
  local p q mine skip out=""
  mine=$(my_ancestors)
  for p in $(pgrep -f 'bq run' 2>/dev/null); do
    skip=0; q=$p
    while [ -n "$q" ] && [ "$q" != "1" ]; do
      case " $mine " in *" $q "*) skip=1; break ;; esac
      q=$(ps -o ppid= -p "$q" 2>/dev/null | tr -d '[:space:]')
    done
    [ "$skip" -eq 0 ] && out="$out$p "
  done
  printf '%s' "$out"
}

wait_quiet() {
  local i=0 lp psh fb
  while :; do
    lp=$(llama_pids)
    psh=$(pgrep -f 'pshape\.sh' 2>/dev/null | tr '\n' ' ')
    fb=$(foreign_bq_pids)
    if [ -z "$lp" ] && [ -z "$psh" ] && [ -z "$fb" ]; then
      return 0
    fi
    if [ "$i" -ge "$QUIET_MIN" ]; then
      log "board still busy after ${QUIET_MIN} min (llama:[${lp}] pshape:[${psh}] bq:[${fb}])"
      return 1
    fi
    log "WAIT $((i + 1))/${QUIET_MIN} min: busy (llama:[${lp}] pshape:[${psh}] bq:[${fb}])"
    sleep "$QUIET_POLL"
    i=$((i + 1))
  done
}

# ------------------------------------------------------------------- gen ---
cmd_gen() {
  mkdir -p "$ND" || die "cannot create $ND"
  local txt="$ND/mtp-ctx.txt"
  local n1 n2 n3
  n1=$(( NEEDLE_SENTENCES * 25 / 100 + 1 ))
  n2=$(( NEEDLE_SENTENCES * 50 / 100 + 1 ))
  n3=$(( NEEDLE_SENTENCES * 75 / 100 + 1 ))
  log "generating $NEEDLE_SENTENCES-sentence context; needles at sentences $n1/$n2/$n3"

  awk -v NS="$NEEDLE_SENTENCES" -v N1="$n1" -v N2="$n2" -v N3="$n3" \
      -v NEEDLE1="RECORD-NEEDLE-25: the calibration codeword at the first quarter of gate-trial MS-R1 is Q4X7-25-MR1-A8842. This line must survive intact." \
      -v NEEDLE2="RECORD-NEEDLE-50: the calibration codeword at the midpoint of gate-trial MS-R1 is Q4X7-50-MR1-B7391. This line must survive intact." \
      -v NEEDLE3="RECORD-NEEDLE-75: the calibration codeword at the three-quarter mark of gate-trial MS-R1 is Q4X7-75-MR1-C6158. This line must survive intact." '
    BEGIN {
      na = split("agile amber brisk cobalt crimson dusty eager faint gentle glossy hollow icy jaded keen lustrous mellow nimble odd polar quiet rapid saline tawny umber vivid wry zesty", A)
      nn = split("anchor beacon cinder delta ember fathom gale harbor inlet jetty keel lantern mooring nectar orbit pier quill rudder sail tether uplink vale watch yarrow", N)
      nv = split("drifts glides hums idles jolts kindles lingers moors notes orbits pads rests rolls settles sways trails unites veers wends yawns", V)
      nd = split("always briefly carefully daily eagerly firmly gently hourly instantly justly kindly lazily mainly nearly openly patiently quietly rarely slowly truly", D)
      np = split("harbor meadow plateau ravine sound terrace valley wharf", P)
      printf "You are given a long document. Read it, then answer the question at the end using only information from the document.\n\n"
      for (i = 1; i <= NS; i++) {
        if (i == N1) printf "%s\n\n", NEEDLE1
        if (i == N2) printf "%s\n\n", NEEDLE2
        if (i == N3) printf "%s\n\n", NEEDLE3
        printf "FILLER-%06d: the %s %s %s %s over the %s while a %s %s %s %s.\n", \
          i, A[i % na + 1], N[(i * 3) % nn + 1], V[(i * 5) % nv + 1], D[(i * 7) % nd + 1], \
          P[(i * 11) % np + 1], A[(i * 13) % na + 1], N[(i * 17) % nn + 1], V[(i * 19) % nv + 1], D[(i * 23) % nd + 1]
      }
      printf "END OF DOCUMENT.\n"
    }
  ' /dev/null > "$txt" || die "awk generation failed"

  printf 'QUESTION-25: Quote the calibration codeword contained in the RECORD-NEEDLE-25 line of the document above. Answer with the codeword only.\n' > "$ND/q25.txt"
  printf 'QUESTION-50: Quote the calibration codeword contained in the RECORD-NEEDLE-50 line of the document above. Answer with the codeword only.\n' > "$ND/q50.txt"
  printf 'QUESTION-75: Quote the calibration codeword contained in the RECORD-NEEDLE-75 line of the document above. Answer with the codeword only.\n' > "$ND/q75.txt"
  printf '%s\n' $CODEWORDS > "$ND/needles.txt"

  # self-check: every filler id unique, every codeword present exactly once,
  # estimated token count leaves headroom under the 8192 context.
  # Factor 41/20 ~= 2.05 tok/word is calibrated against the server's own
  # tokenizer (measured 2.03 tok/word on this filler template); gen-needle's
  # old 1.3 factor undercounts Qwen subwords by ~2x.
  local n_ids words est status=OK c
  n_ids=$(grep -o 'FILLER-[0-9]\{6\}' "$txt" | awk '!seen[$0]++' | wc -l)
  words=$(wc -w < "$txt")
  est=$(( words * 41 / 20 ))
  [ "$n_ids" -eq "$NEEDLE_SENTENCES" ] || status=FAIL
  for c in $CODEWORDS; do
    [ "$(grep -cF "$c" "$txt")" -eq 1 ] || status=FAIL
  done
  [ "$est" -le 7500 ] || status=FAIL
  log "gen: $NEEDLE_SENTENCES fillers, $words words (~$est tokens est.), SELFTEST=$status"
  [ "$status" = OK ] || die "self-test failed (filler ids/codewords/token budget)"
  log "gen: wrote $ND/{mtp-ctx.txt,q25.txt,q50.txt,q75.txt,needles.txt}"
}

# ------------------------------------------------------------------- arm ---
kill_server() {
  [ -n "$SRV_PID" ] || return 0
  if kill -0 "$SRV_PID" 2>/dev/null; then
    kill "$SRV_PID" 2>/dev/null || true
    local i=0
    while kill -0 "$SRV_PID" 2>/dev/null && [ "$i" -lt 10 ]; do
      sleep 1; i=$((i + 1))
    done
    if kill -0 "$SRV_PID" 2>/dev/null; then
      kill -9 "$SRV_PID" 2>/dev/null || true
      log "server $SRV_PID needed SIGKILL"
    else
      log "server $SRV_PID terminated (SIGTERM)"
    fi
  fi
  SRV_PID=""
}

cmd_arm() {
  local arm="$1" port="$2"
  case "$arm" in
    plain) local extra=() ;;
    mtp)   local extra=(--spec-type draft-mtp --spec-draft-n-max 3) ;;
    dflash)
      [ -f "$DRAFTER" ] || die "drafter model missing: $DRAFTER (NMTP_DRAFTER)"
      local extra=(-md "$DRAFTER" --spec-type draft-dflash2 --spec-draft-n-max 3)
      ;;
    *) die "arm must be plain|mtp|dflash (got: $arm)" ;;
  esac
  case "$port" in ''|*[!0-9]*) die "port must be numeric (got: $port)" ;; esac
  [ -f "$ND/mtp-ctx.txt" ] || die "missing $ND/mtp-ctx.txt — run 'gen' first"
  [ -f "$ND/probe.py" ]    || die "missing $ND/probe.py"
  [ -x "$SERVER" ]         || die "no llama-server at $SERVER"
  [ -f "$MODEL" ]          || die "no model at $MODEL"
  command -v python3 >/dev/null 2>&1 || die "python3 not found"
  command -v curl    >/dev/null 2>&1 || die "curl not found"

  if [ -f "$PSHAPE_OUT" ]; then
    if grep -aq PSHAPE-DONE "$PSHAPE_OUT" 2>/dev/null; then
      log "pshape.out carries PSHAPE-DONE (battery marker seen)"
    else
      log "NOTE: no PSHAPE-DONE in $PSHAPE_OUT (on-disk pshape.sh never echoes it); gating on process quiescence instead"
    fi
  fi

  wait_quiet || die "board not quiet after ${QUIET_MIN} min — refusing to start"

  local srvlog="$ND/arm-$arm.log"
  local status="$ND/arm-$arm.status"
  local t0 t1 wall
  t0=$(date +%s)
  log "arm=$arm: starting $SERVER (port $port, extra: ${extra[*]:-none})"
  "$SERVER" -m "$MODEL" -ngl "$NGL" -t "$THREADS" -c "$CTX" --parallel 1 \
      --host 127.0.0.1 --port "$port" "${extra[@]}" > "$srvlog" 2>&1 &
  SRV_PID=$!
  log "server pid=$SRV_PID log=$srvlog"

  trap kill_server EXIT

  local waited=0 healthy=0
  while [ "$waited" -lt "$READY_TIMEOUT" ]; do
    if ! kill -0 "$SRV_PID" 2>/dev/null; then
      log "server died during startup; tail of $srvlog:"
      tail -n 25 "$srvlog" >&2 || true
      printf 'arm=%s port=%s rc=3 (server died during startup)\n' "$arm" "$port" > "$status"
      exit 3
    fi
    if curl -sf -m 3 "http://127.0.0.1:$port/health" >/dev/null 2>&1; then
      healthy=1; break
    fi
    sleep 3; waited=$((waited + 3))
  done
  if [ "$healthy" -ne 1 ]; then
    log "server not healthy after ${READY_TIMEOUT}s; tail of $srvlog:"
    tail -n 25 "$srvlog" >&2 || true
    printf 'arm=%s port=%s rc=4 (not healthy after %ss)\n' "$arm" "$port" "$READY_TIMEOUT" > "$status"
    exit 4
  fi
  log "server healthy after ${waited}s"

  local d rc=0
  for d in $DEPTHS; do
    log "probe depth=$d -> $ND/a-$arm-$d.txt"
    if python3 "$ND/probe.py" --port "$port" --ctx "$ND/mtp-ctx.txt" \
         --q "$ND/q$d.txt" --out "$ND/a-$arm-$d.txt" --meta "$ND/m-$arm-$d.txt" \
         --max-tokens "$PROBE_TOKENS" --timeout "$PROBE_TIMEOUT"; then
      log "probe depth=$d ok: $(tr '\n' ' ' < "$ND/a-$arm-$d.txt" | head -c 160)"
    else
      log "probe depth=$d FAILED"
      rc=1
    fi
  done

  # Supplementary recall-headroom probe (lead decision 2026-12-19): depth 75
  # with n_predict 96 on the SAME warm instance — the KV/prompt cache makes
  # it ~free (only the decode differs). Outputs live in a-suppl-*/m-suppl-*
  # so the official 48-token probes stay untouched. A supplementary failure
  # does NOT fail the arm (rc is driven by the official probes only).
  log "supplementary probe depth=75 n_predict=96 -> $ND/a-suppl-$arm-75.txt"
  if python3 "$ND/probe.py" --port "$port" --ctx "$ND/mtp-ctx.txt" \
       --q "$ND/q75.txt" --out "$ND/a-suppl-$arm-75.txt" \
       --meta "$ND/m-suppl-$arm-75.txt" --max-tokens 96 --timeout "$PROBE_TIMEOUT"; then
    log "supplementary ok: $(tr '\n' ' ' < "$ND/a-suppl-$arm-75.txt" | head -c 160)"
  else
    log "supplementary probe FAILED (official verdict unaffected)"
  fi

  kill_server
  trap - EXIT

  t1=$(date +%s); wall=$((t1 - t0))
  {
    printf 'arm=%s port=%s rc=%s wall=%ss\n' "$arm" "$port" "$rc" "$wall"
    printf 'extra=%s\n' "${extra[*]:-none}"
    printf 'model=%s\n' "$MODEL"
    printf 'server=%s\n' "$SERVER"
  } > "$status"
  log "arm=$arm done rc=$rc wall=${wall}s"
  exit "$rc"
}

# ----------------------------------------------------------------- judge ---
meta_stop() {  # meta_stop FILE -> stop_type value ("none" when absent)
  local v
  v=$(grep -o '"stop_type": *"[^"]*"' "$1" 2>/dev/null | head -1 | sed 's/.*: *"//; s/"$//')
  [ -n "$v" ] && printf '%s' "$v" || printf 'none'
}

meta_num() {  # meta_num FILE KEY -> numeric value ("na" when absent)
  local v
  v=$(grep -o "\"$2\": *[-0-9.eE+]*" "$1" 2>/dev/null | head -1 | sed "s/.*: *//")
  [ -n "$v" ] && printf '%s' "$v" || printf 'na'
}

cmd_judge() {
  local out="$ND/verdict.txt" tmp="$ND/verdict.txt.tmp" bodyf="$ND/.judge-body.tmp"
  local d idx=0 codeword ap am rec_p rec_m match norm pst mst
  local stop_p stop_m trunc_p trunc_m trunc_both
  local corrupt_depths="" div_depths="" trunc_depths="" both_fail_depths=""
  local plain_fail="" plain_fail_pre="" first_div="" missing="" verdict="" reason=""
  local eff_div="" rule_note="" harness_suspect=""
  local a

  : > "$bodyf"
  for d in $DEPTHS; do
    idx=$((idx + 1))
    codeword=$(printf '%s' "$CODEWORDS" | cut -d' ' -f"$idx")
    ap="$ND/a-plain-$d.txt"; am="$ND/a-mtp-$d.txt"
    pst=missing; mst=missing
    [ -f "$ap" ] && pst=ok
    [ -f "$am" ] && mst=ok
    if [ "$pst" != ok ] || [ "$mst" != ok ]; then
      missing=yes
      printf 'DEPTH=%s: MISSING answers (plain=%s mtp=%s)\n' "$d" "$pst" "$mst" >> "$bodyf"
      continue
    fi
    if grep -qF "$codeword" "$ap"; then rec_p=yes; else rec_p=no; fi
    if grep -qF "$codeword" "$am"; then rec_m=yes; else rec_m=no; fi
    stop_p=$(meta_stop "$ND/m-plain-$d.txt")
    stop_m=$(meta_stop "$ND/m-mtp-$d.txt")
    trunc_p=no; trunc_m=no; trunc_both=no
    [ "$rec_p" = no ] && [ "$stop_p" = limit ] && trunc_p=yes
    [ "$rec_m" = no ] && [ "$stop_m" = limit ] && trunc_m=yes
    [ "$rec_p" = no ] && plain_fail_pre="$d"
    if diff -q "$ap" "$am" >/dev/null 2>&1; then
      match=yes
    else
      match=no
      div_depths="$div_depths $d"
      [ -z "$first_div" ] && first_div=$d
    fi
    # lead rule 2026-12-19: identical truncation pattern in BOTH arms at the
    # same depth => WARNING (truncated:true), never CORRUPT.
    if [ "$match" = yes ] && [ "$rec_p" = no ] && [ "$rec_m" = no ] \
       && [ "$trunc_p" = yes ] && [ "$trunc_m" = yes ]; then
      trunc_both=yes
      trunc_depths="$trunc_depths $d"
    fi
    # plain-arm recall failure only matters when NOT explained by identical
    # truncation (that case is reported via TRUNCATED_DEPTHS + supplementary)
    if [ -n "$plain_fail_pre" ] && [ "$trunc_both" != yes ]; then
      plain_fail="$plain_fail $d"
    fi
    plain_fail_pre=""
    if [ "$rec_m" = no ] && [ "$trunc_both" != yes ]; then
      if [ "$match" = no ]; then
        : # divergence already recorded; recall loss noted below
      else
        corrupt_depths="$corrupt_depths $d"
      fi
    fi
    if [ "$rec_p" = no ] && [ "$rec_m" = no ] && [ "$match" = no ]; then
      both_fail_depths="$both_fail_depths $d"
    fi
    if [ "$(tr -d '[:space:]' < "$ap")" = "$(tr -d '[:space:]' < "$am")" ]; then
      norm=eq; else norm=ne; fi
    printf 'DEPTH=%s: plain_recall=%s mtp_recall=%s exact_match=%s normalized=%s stop_plain=%s stop_mtp=%s truncated=%s\n' \
      "$d" "$rec_p" "$rec_m" "$match" "$norm" "$stop_p" "$stop_m" "$trunc_both" >> "$bodyf"
    printf '  plain-answer: %s\n' "$(tr '\n' ' ' < "$ap")" >> "$bodyf"
    printf '  mtp-answer:   %s\n' "$(tr '\n' ' ' < "$am")" >> "$bodyf"
  done

  # ---- supplementary recall-headroom probe (depth 75, n_predict 96) ----
  local sp_file="$ND/a-suppl-plain-75.txt" sm_file="$ND/a-suppl-mtp-75.txt"
  local sp_rec=not-run sm_rec=not-run cw75
  cw75=$(printf '%s' "$CODEWORDS" | cut -d' ' -f3)
  if [ -f "$sp_file" ]; then
    if grep -qF "$cw75" "$sp_file"; then sp_rec=yes; else sp_rec=no; fi
  fi
  if [ -f "$sm_file" ]; then
    if grep -qF "$cw75" "$sm_file"; then sm_rec=yes; else sm_rec=no; fi
  fi

  # ---- dflash-n3 contingency arm (lead decision rule 2) ----
  # Reported alongside the MTP verdict; NEVER changes it. CERTIFIED means
  # dflash answers byte-identical to plain at every depth with recall intact
  # (recall lost only to identical truncation in both arms => warning).
  local df_present=no df_cert=yes df_notes="" df_body=""
  local rec_d mtc_d stp_d stp_pl suppl_needed=no suppl_ans=""
  if [ -f "$ND/a-dflash-25.txt" ]; then df_present=yes; fi
  if [ "$df_present" = yes ]; then
    idx=0
    for d in $DEPTHS; do
      idx=$((idx + 1))
      codeword=$(printf '%s' "$CODEWORDS" | cut -d' ' -f"$idx")
      if [ ! -f "$ND/a-dflash-$d.txt" ]; then
        df_cert=no; df_notes="$df_notes missing@$d"
        df_body+="  DEPTH=$d: dflash answers MISSING"$'\n'
        continue
      fi
      rec_d=no; mtc_d=no
      if grep -qF "$codeword" "$ND/a-dflash-$d.txt"; then rec_d=yes; fi
      if diff -q "$ND/a-dflash-$d.txt" "$ND/a-plain-$d.txt" >/dev/null 2>&1; then mtc_d=yes; fi
      stp_d=$(meta_stop "$ND/m-dflash-$d.txt")
      stp_pl=$(meta_stop "$ND/m-plain-$d.txt")
      if [ "$mtc_d" != yes ]; then
        df_cert=no; df_notes="$df_notes match-no@$d"
      elif [ "$rec_d" = no ]; then
        if [ "$stp_d" = limit ] && [ "$stp_pl" = limit ]; then
          df_notes="$df_notes trunc-warn@$d"
          [ "$d" = 75 ] && suppl_needed=yes
        else
          df_cert=no; df_notes="$df_notes recall-no@$d"
        fi
      fi
      df_body+="  DEPTH=$d: dflash_recall=$rec_d dflash_match_vs_plain=$mtc_d stop_dflash=$stp_d"$'\n'
    done
    if [ -f "$ND/a-suppl-dflash-75.txt" ]; then
      if grep -qF "$cw75" "$ND/a-suppl-dflash-75.txt"; then
        df_body+="  suppl-75: recall=yes"$'\n'
        suppl_ans=$(tr '\n' ' ' < "$ND/a-suppl-dflash-75.txt")
        df_body+="  suppl-75-answer: $suppl_ans"$'\n'
      else
        df_body+="  suppl-75: recall=NO"$'\n'
        if [ "$suppl_needed" = yes ]; then
          df_cert=no; df_notes="$df_notes suppl-75-failed"
        fi
      fi
    elif [ "$suppl_needed" = yes ]; then
      df_body+="  suppl-75: MISSING"$'\n'
      df_cert=no; df_notes="$df_notes suppl-75-missing"
    fi
  fi

  # ---- timing / cache-reuse block ----
  local tline_plain="" tline_mtp=""
  for d in $DEPTHS; do
    tline_plain="$tline_plain d$d=$(meta_num "$ND/m-plain-$d.txt" prompt_n)/$(meta_num "$ND/m-plain-$d.txt" cache_n)/$(meta_num "$ND/m-plain-$d.txt" prompt_ms)"
    tline_mtp="$tline_mtp d$d=$(meta_num "$ND/m-mtp-$d.txt" prompt_n)/$(meta_num "$ND/m-mtp-$d.txt" cache_n)/$(meta_num "$ND/m-mtp-$d.txt" prompt_ms)"
  done

  # ---- lead pre-registered supplementary decision layer (2026-12-19) ----
  # sp_rec/sm_rec = depth-75 recall under adequate budget (n_predict 96):
  #   rule 1: BOTH arms retrieve => 48-token depth-75 answer drift is
  #           truncation-induced wording drift => WARNING, not verdict-driving.
  #   rule 2: MTP fails depth-75 content with adequate budget while plain
  #           retrieves => NEEDLE_DIVERGE (NO-GO signal; dflash arm follows).
  #   rule 3: BOTH arms fail at 75 => harness-suspect (ctx construction);
  #           fix and re-run once; do not certify.
  eff_div="$div_depths"
  rule_note=""
  if [ "$sp_rec" = yes ] && [ "$sm_rec" = yes ]; then
    if [ -n "$div_depths" ]; then
      eff_div=$(printf '%s' "$div_depths" | tr ' ' '\n' | grep -vx 75 | tr '\n' ' ')
      if [ -z "$(printf '%s' "$eff_div" | tr -d ' ')" ]; then
        rule_note="RULE-1: symmetric suppl-75 retrieval (both arms) — 48-token depth-75 drift demoted to WARNING (truncation wording drift)"
      else
        rule_note="RULE-1: symmetric suppl-75 retrieval — depth-75 drift demoted; residual divergence remains verdict-driving"
      fi
    else
      rule_note="RULE-1: symmetric suppl-75 retrieval (both arms) — no 48-token drift"
    fi
  elif [ "$sp_rec" = yes ] && [ "$sm_rec" = no ]; then
    rule_note="RULE-2: MTP fails depth-75 content with adequate budget (suppl-96) while plain retrieves — NEEDLE_DIVERGE / NO-GO signal; dflash arm required"
    eff_div=" 75"
    first_div=75
  elif [ "$sp_rec" = no ] && [ "$sm_rec" = no ]; then
    harness_suspect=yes
    rule_note="RULE-3/HARNESS-SUSPECT: both arms fail suppl-75 — ctx-construction bug per lead rule; fix and re-run once; do not certify"
  else
    rule_note="ANOMALY: plain suppl-75 failed while MTP retrieved — baseline anomaly, lead review"
  fi

  if [ -n "$missing" ]; then
    verdict=NEEDLE_CORRUPT; reason="probe answers missing — cannot certify"
  elif [ -n "$corrupt_depths" ]; then
    verdict=NEEDLE_CORRUPT; reason="mtp recall failed at depth(s):$corrupt_depths without an identical-truncation explanation (planted codeword absent from mtp answers)"
  elif [ -z "$(printf '%s' "$eff_div" | tr -d ' ')" ]; then
    verdict=NEEDLE_OK; reason="mtp answers identical to plain at all verdict-driving depths; recall ok"
  else
    verdict=NEEDLE_DIVERGE; reason="answers differ at verdict-driving depth(s):$eff_div"
  fi

  {
    printf '# needle-mtp verdict — %s\n' "$(ts)"
    printf 'VERDICT: %s\n' "$verdict"
    printf 'REASON: %s\n' "$reason"
    if [ -n "$(printf '%s' "$eff_div" | tr -d ' ')" ]; then
      printf 'FIRST_DIVERGENCE:%s\n' "$eff_div"
    fi
    [ -n "$rule_note" ] && printf 'RULE: %s\n' "$rule_note"
    [ -n "$harness_suspect" ] && printf 'HARNESS-SUSPECT: do not certify — lead rule 3 (ctx construction; fix and re-run once)\n'
    [ -n "$trunc_depths" ] && printf 'TRUNCATED_DEPTHS:%s (truncated:true — both arms hit the n_predict=%s cap identically; recall not certifiable at that budget, see SUPPLEMENTARY)\n' "$trunc_depths" "$PROBE_TOKENS"
    [ -n "$plain_fail" ] && printf 'WARNING: plain-arm recall failed at depth(s):%s (baseline anomaly)\n' "$plain_fail"
    [ -n "$both_fail_depths" ] && printf 'WARNING: recall failed on BOTH arms at depth(s):%s (baseline+candidate; outputs differ)\n' "$both_fail_depths"
    printf 'model=%s\n' "$MODEL"
    printf 'arms: plain=port8090 (no spec) | mtp=port8091 (--spec-type draft-mtp --spec-draft-n-max 3)\n'
    printf 'ctx=%s NEEDLE_SENTENCES=%s | probes: n_predict=%s temperature=0 top_k=1\n' \
      "$ND/mtp-ctx.txt" "$NEEDLE_SENTENCES" "$PROBE_TOKENS"
    for a in plain mtp; do
      if [ -f "$ND/arm-$a.status" ]; then
        printf 'arm-%s: %s\n' "$a" "$(tr '\n' '; ' < "$ND/arm-$a.status")"
      fi
    done
    printf 'TIMING prompt_n/cache_n/prompt_ms per official probe:%s\n' "$tline_plain"
    printf '                                              mtp:%s\n' "$tline_mtp"
    printf 'NOTE: probes 2-3 re-evaluate only the post-cache suffix — KV/prompt-cache reuse validated with --parallel 1; serving with prompt caching ON makes repeated long prompts nearly free after the first prefill.\n'
    printf 'SUPPLEMENTARY depth=75 n_predict=96 (same warm instance): plain_recall=%s mtp_recall=%s\n' "$sp_rec" "$sm_rec"
    if [ -f "$sp_file" ]; then printf '  suppl-plain: %s\n' "$(tr '\n' ' ' < "$sp_file")"; fi
    if [ -f "$sm_file" ]; then printf '  suppl-mtp:   %s\n' "$(tr '\n' ' ' < "$sm_file")"; fi
    if [ "$sp_rec" = yes ] && [ "$sm_rec" = yes ]; then
      printf '  headroom: recall confirmed at depth 75 on BOTH arms with n_predict 96 — retrieval intact; the 48-token official probes truncate mid-codeword by budget only.\n'
    fi
    if [ "$df_present" = yes ]; then
      printf 'DFLASH-N3-ARM (contingency, lead rule 2 — reported; MTP verdict unaffected):\n'
      printf '%s\n' "$df_body"
      if [ "$df_cert" = yes ]; then
        if [ -n "$df_notes" ]; then
          printf 'DFLASH-N3 CERTIFIED: yes (notes:%s)\n' "$df_notes"
        else
          printf 'DFLASH-N3 CERTIFIED: yes\n'
        fi
      else
        printf 'DFLASH-N3 CERTIFIED: no (notes:%s)\n' "$df_notes"
      fi
    else
      printf 'DFLASH-N3-ARM: not-run (contingency arm absent)\n'
    fi
    printf '\n'
    cat "$bodyf"
  } > "$tmp"
  mv "$tmp" "$out"
  rm -f "$bodyf"
  cat "$out"
  [ "$verdict" = NEEDLE_OK ] && return 0
  return 1
}

# ------------------------------------------------------------------ main ---
SUB="${1:-}"
[ $# -gt 0 ] && shift
case "$SUB" in
  gen) cmd_gen ;;
  arm)
    [ $# -ge 2 ] || { usage; exit 2; }
    cmd_arm "$1" "$2"
    ;;
  judge) cmd_judge ;;
  -h|--help|"") usage; exit 2 ;;
  *) printf 'unknown subcommand: %s\n' "$SUB" >&2; usage; exit 2 ;;
esac
