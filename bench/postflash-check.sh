#!/bin/sh
# postflash-check.sh — READ-ONLY post-BIOS-flash verification for MS-R1 (CIX P1).
# Run after the type-7 UEFI flash to the 0429 build and the first boot(s).
# STRICTLY read-only: zero writes, zero efibootmgr -o/-b/-n, zero reboot,
# zero flash commands; nothing under /boot/efi beyond ls/md5sum; no module
# load/unload; no workload launches. Every section is independent and
# failure-tolerant; final line is POSTFLASH-OK or POSTFLASH-SUSPECT <list>.

# Vendor ssh PATH lacks /usr/sbin (dmidecode/ip live there); efibootmgr is in
# /usr/bin. Extend PATH for THIS process only — no system change, no write.
PATH="$PATH:/usr/sbin:/sbin"
export PATH

echo "=== postflash-check (READ-ONLY) $(date '+%Y-%m-%d %H:%M:%S %z') ==="
echo "host: $(uname -a 2>/dev/null)"

SUSPECT=""

# ---------- A: firmware identity (report AS-IS) ----------
echo
echo "== A: firmware identity (dmidecode -t 0) =="
id_out=$(dmidecode -t 0 2>/dev/null | grep -iE 'BIOS Version|BIOS Release Date')
if [ -n "$id_out" ]; then
  printf '%s\n' "$id_out"
else
  echo "SECTION-A-FAIL: dmidecode -t 0 produced no BIOS Version/Release Date"
fi
echo "bios-version=[$(dmidecode -s bios-version 2>/dev/null)]  bios-release-date=[$(dmidecode -s bios-release-date 2>/dev/null)]"
echo "note: pre-flash baseline 1.0 / 10/25/2025; expect a CHANGE. New string unknown — reported AS-IS."

# ---------- B: boot health ----------
echo
echo "== B: boot health =="
uptime 2>/dev/null || echo "SECTION-B-FAIL: uptime"
lb=$(journalctl --list-boots --no-pager 2>/dev/null)
if [ -n "$lb" ]; then
  printf '%s\n' "$lb" | tail -8
else
  echo "SECTION-B-FAIL: journalctl --list-boots produced no output"
fi
b0err=$(journalctl -b 0 -p err --no-pager 2>/dev/null)
if [ -n "$b0err" ]; then
  printf '%s\n' "$b0err" | head -20
else
  echo "(no err+ messages in current boot)"
fi
# micro-boot scan: lifetime < 60s among the last 4 boots (feeds the verdict)
mb_lines=$(printf '%s\n' "$lb" | awk 'NF>=10' | tail -4)
mb_hits=""
if [ -n "$mb_lines" ]; then
  mb_hits=$(printf '%s\n' "$mb_lines" | while read -r idx bid wk1 d1 t1 tz1 wk2 d2 t2 tz2; do
    if [ "$idx" = "0" ]; then
      # current boot is in-progress: its journal tail is 'now', not a death time
      up=$(cut -d. -f1 /proc/uptime 2>/dev/null || echo 0)
      echo "idx=0 RUNNING up=${up}s (not counted)"
      continue
    fi
    s1=$(date -d "$d1 $t1" +%s 2>/dev/null)
    s2=$(date -d "$d2 $t2" +%s 2>/dev/null)
    if [ -n "$s1" ] && [ -n "$s2" ]; then
      dur=$((s2 - s1))
      if [ "$dur" -lt 60 ]; then echo "idx=$idx lifetime=${dur}s"; fi
    fi
  done)
# drop the informational RUNNING line before deciding
mb_hits=$(printf '%s\n' "$mb_hits" | grep -v 'RUNNING' || true)
fi
if [ -n "$mb_hits" ]; then
  echo "micro-boot(s) — lifetime < 60s in last 4 boots:"
  printf '%s\n' "$mb_hits"
  SUSPECT="$SUSPECT micro-boot"
fi

# ---------- C: kbase crash matrix (OOPS-DECODE-DEC20 §5 canary batteries) ----------
echo
echo "== C: kbase crash matrix (journalctl -b 0 -k) =="
kj=$(journalctl -b 0 -k --no-pager 2>/dev/null)
if [ -z "$kj" ]; then
  echo "SECTION-C-FAIL: journalctl -b 0 -k produced no kernel lines"
fi
b1=$(printf '%s\n' "$kj" | grep -iE 'mali|kbase|devfreq|IPA|EPROBE|-517')
if [ -n "$b1" ]; then printf '%s\n' "$b1"; else echo "(battery1 mali/kbase/devfreq/IPA/-517: none)"; fi
b2=$(printf '%s\n' "$kj" | grep -iE 'tzgt|thermal')
if [ -n "$b2" ]; then printf '%s\n' "$b2"; else echo "(battery2 tzgt/thermal: none)"; fi
b3=$(printf '%s\n' "$kj" | grep -E 'kbase_get_real_power|sky1_power|Unable to handle kernel')
if [ -n "$b3" ]; then
  printf '%s\n' "$b3"
  SUSPECT="$SUSPECT kbase-nullderef"
else
  echo "(battery3 kbase_get_real_power/sky1_power/NULL-deref: none — good)"
fi
echo "-- pstore: console-ramoops mtime/size only (DO NOT cat — copy off separately) --"
ls -la /var/lib/systemd/pstore/ 2>/dev/null || echo "SECTION-C-FAIL: /var/lib/systemd/pstore/ not listable"
ls -la /sys/fs/pstore/ 2>/dev/null || echo "(no /sys/fs/pstore)"

# ---------- D: boot variables (efibootmgr READ-ONLY; never -o/-b/-n) ----------
echo
echo "== D: boot variables (efibootmgr, read-only) =="
ebm=$(efibootmgr 2>/dev/null)
if [ -n "$ebm" ]; then
  printf '%s\n' "$ebm" | grep -iE 'BootCurrent|BootOrder' || echo "(no BootCurrent/BootOrder lines)"
  if printf '%s\n' "$ebm" | grep -qi 'BootNext'; then
    echo "D: BootNext PRESENT (unexpected after clean flash)"
    printf '%s\n' "$ebm" | grep -i 'BootNext'
    SUSPECT="$SUSPECT BootNext-present"
  else
    echo "D: BootNext ABSENT (OK)"
  fi
  echo "note: expect BootCurrent=0001 (NVMe); BootOrder should hold no shell entry."
else
  echo "SECTION-D-FAIL: efibootmgr produced no output (missing or NVRAM unreadable)"
fi

# ---------- E: memory ----------
echo
echo "== E: memory (expect 5500 MT/s stock) =="
cms=$(dmidecode -t 17 2>/dev/null | grep -i 'configured memory speed' | sort -u)
if [ -n "$cms" ]; then printf '%s\n' "$cms"; else echo "SECTION-E-FAIL: no 'configured memory speed' from dmidecode -t 17"; fi
free -g 2>/dev/null || echo "SECTION-E-FAIL: free -g"

# ---------- F: network faces ----------
echo
echo "== F: network faces =="
ip -br a 2>/dev/null || echo "SECTION-F-FAIL: ip -br a"
echo "note: confirm BOTH faces ssh-reachable — wired (10.255.0.2, fixed eth to X1 10.255.0.3) and Wi-Fi fallback (192.168.1.209)."

# ---------- G: ESP inventory (read-only: ls + md5sum only under /boot/efi) ----------
echo
echo "== G: ESP inventory (/boot/efi/EFI/UPD) =="
ls -la /boot/efi/EFI/UPD/ 2>/dev/null || echo "SECTION-G-FAIL: cannot list /boot/efi/EFI/UPD/"
for f in /boot/efi/EFI/UPD/backup.bin /boot/efi/EFI/UPD/preflash.bin; do
  [ -f "$f" ] && md5sum "$f" 2>/dev/null
done
bak=$(md5sum /boot/efi/EFI/UPD/backup.bin 2>/dev/null | cut -d' ' -f1)
case "$bak" in
  8f5ac387*) echo "G: backup.bin md5 anchor OK ($bak)" ;;
  *)         echo "G: WARNING backup.bin md5 UNEXPECTED (${bak:-missing})" ;;
esac
ls -la /boot/efi/startup.nsh 2>/dev/null && echo "G: WARNING startup.nsh PRESENT at /boot/efi/startup.nsh" || echo "G: startup.nsh ABSENT (OK)"

# ---------- H: load / thermal sanity ----------
echo
echo "== H: load / thermal sanity =="
uptime 2>/dev/null || echo "SECTION-H-FAIL: uptime"
sn=$(sensors 2>/dev/null)
if [ -n "$sn" ]; then printf '%s\n' "$sn" | head -15; else echo "SECTION-H-FAIL: sensors produced no output (lm-sensors missing?)"; fi
dt=$(dmesg 2>/dev/null | grep -iE 'thermal|throttl' | tail -5)
if [ -n "$dt" ]; then printf '%s\n' "$dt"; else echo "(no thermal/throttle lines in dmesg)"; fi

# ---------- I: verdict (read by the runner) ----------
echo
echo "== I: verdict =="
if [ -z "$SUSPECT" ]; then
  echo "POSTFLASH-OK"
else
  echo "POSTFLASH-SUSPECT$SUSPECT"
fi

exit 0