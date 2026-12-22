#!/usr/bin/env bash
# f1md5.sh - re-verify Q4_K_M shard integrity vs lead-supplied md5s (MS-R1 F1)
set -u
M1=/root/msr1/models/Qwen4-35B-A3B-UD-Q4_K_M-00001-of-00002.gguf
M2=/root/msr1/models/Qwen4-35B-A3B-UD-Q4_K_M-00002-of-00002.gguf
# POC-MODEL-GATE (operator 2026-12-22): Qwen4-35B is proof-of-concept only — no benchmark runs
# on it. Refuse a resolved 35B model path unless POC_QWEN4_OK=1 is set deliberately (logged then).
# (The IQ4_XS shard loop further down is downstream of this gate: it only runs under the override.)
for _poc_m in "${M1}" "${M2}"; do
  case "${_poc_m}" in
    *Qwen4-35B*)
      if [ "${POC_QWEN4_OK:-0}" = 1 ]; then
        printf 'poc  POC-MODEL-GATE: POC_QWEN4_OK=1 override ACTIVE — Qwen4-35B run intentional, NOT comparable to canary data: %s\n' "${_poc_m}" >&2
      else
        printf 'POC-MODEL-GATE: Qwen4-35B is proof-of-concept only (operator 2026-12-22) — no benchmark runs. Set POC_QWEN4_OK=1 to override deliberately.\n' >&2
        exit 3
      fi
      ;;
  esac
done
E1=17BE63240BD30FE9F3B8AB8586126898
E2=9F97738645271FC9AB2123CAADFA0266
S1=23664328800
S2=11520258240
rc=0
check() {
  f="$1"; e="$2"; s="$3"
  a=$(stat -c %s "$f" 2>/dev/null || echo 0)
  h=$(md5sum "$f" 2>/dev/null | awk '{print $1}')
  if [ "$a" = "$s" ] && [ "$h" = "$e" ]; then
    echo "OK   $f size=$a md5=$h"
  else
    echo "FAIL $f size=$a (want $s) md5=$h (want $e)"
    rc=1
  fi
}
check "$M1" "$E1" "$S1"
check "$M2" "$E2" "$S2"
# record IQ4_XS hashes for the record (no expected values supplied)
for f in /root/msr1/models/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf /root/msr1/models/Qwen4-35B-A3B-UD-IQ4_XS-00002-of-00002.gguf; do
  [ -f "$f" ] && echo "REC  $f size=$(stat -c %s "$f") md5=$(md5sum "$f" | awk '{print $1}')"
done
if [ $rc -eq 0 ]; then echo "F1MD5:PASS"; else echo "F1MD5:FAIL"; fi
exit $rc
