#!/usr/bin/env bash
# STATUS 2026-12-26 (lead): SUPERSEDED. No bootguard unit is installed on the board (systemctl
# list-unit-files finds none) and the copy that actually ran lives at /usr/src/msr1-archive/
# bootguard/. This file stays as the readable source - the archive is scratch - but the paths here
# name the dead /root/msr1 layout, including BACKUPS=/root/msr1/esp-backup. Anything that writes
# the ESP must re-read docs/platform/boot-chain.md §5 first: read the ESP before writing it, inside
# an explicit maintenance window, and the NORMAL slot is frozen operator-only.
# Install the bootguard on R1. Run ON R1 as root (or via ssh from X1).
#
#   install-bootguard.sh            install / update
#   install-bootguard.sh --check    report only, write nothing
#
# Prerequisite: /usr/local/sbin/{r1-bootguard,grub-env.py} installed, ESP mounted rw at
# /mnt/esp. The ESP is backed up first (tar to /root/msr1/esp-backup) - never skip that.
# This script does not reboot.
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
ESP=${ESP:-/mnt/esp}
CFG=${CFG:-$ESP/GRUB/GRUB.CFG}
BACKUPS=/root/msr1/esp-backup

[ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
[ -x /usr/local/sbin/r1-bootguard ] || { echo "missing /usr/local/sbin/r1-bootguard" >&2; exit 1; }
[ -f /usr/local/sbin/grub-env.py ] || { echo "missing /usr/local/sbin/grub-env.py" >&2; exit 1; }

mountpoint -q "$ESP" || { echo "$ESP not mounted" >&2; exit 1; }
findmnt -no OPTIONS "$ESP" | grep -qw rw || mount -o remount,rw "$ESP"

if [ "${1:-}" != "--check" ]; then
  mkdir -p "$BACKUPS"
  f="$BACKUPS/esp-$(date +%Y%m%dT%H%M%S).tar.gz"
  echo "backing up ESP -> $f"
  tar czf "$f" -C "$ESP" .
  # keep the five newest ESP snapshots
  ls -1t "$BACKUPS"/esp-*.tar.gz 2>/dev/null | tail -n +6 | xargs -r rm -f
fi

python3 "$HERE/install-bootguard.py" --snippet "$HERE/grub-recovery.snippet" --cfg "$CFG" "$@"

if [ "${1:-}" != "--check" ]; then
  cp -f "$HERE/msr1-bootguard-confirm.service" /etc/systemd/system/
  systemctl daemon-reload
  systemctl enable msr1-bootguard-confirm.service >/dev/null 2>&1 || true
  echo "confirm unit: $(systemctl is-enabled msr1-bootguard-confirm.service 2>&1)"
  echo
  /usr/local/sbin/r1-bootguard status
fi
