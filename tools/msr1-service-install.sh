#!/bin/bash
# Install (or remove) an MS-R1 systemd unit from system/ into the live system.
#
#   msr1-service-install.sh <unit>[.service]      copy + enable + start now
#   msr1-service-install.sh --remove <unit>       stop + disable + delete
#
# Units live in system/ in this repo, which is the only place they are edited.
# /etc/systemd/system is the install target, and the previous file (if any) is
# replaced only after being kept as <unit>.bak-<utc>.
set -euo pipefail

MSR1_HOME=${MSR1_HOME:-/usr/src/msr1}
REPO=${REPO:-$MSR1_HOME}
SRC_DIR=$REPO/system
DEST=/etc/systemd/system

remove=0
if [ "${1:-}" = --remove ]; then remove=1; shift; fi
[ $# -ge 1 ] || { echo "usage: $(basename "$0") [--remove] <unit>"; exit 2; }
unit=$1
case $unit in *.service|*.timer) ;; *) unit=$unit.service ;; esac
src=$SRC_DIR/$unit

if [ $remove = 1 ]; then
  systemctl disable --now "$unit" 2>/dev/null || true
  rm -f "$DEST/$unit"
  systemctl daemon-reload
  echo "removed $unit"
  exit 0
fi

[ -f "$src" ] || { echo "no such unit in $SRC_DIR: $unit"; ls "$SRC_DIR"; exit 1; }
if [ -f "$DEST/$unit" ] && ! cmp -s "$src" "$DEST/$unit"; then
  cp "$DEST/$unit" "$DEST/$unit.bak-$(date -u +%Y%m%dT%H%M%SZ)"
fi
install -m 0644 "$src" "$DEST/$unit"
# vendor units we deliberately override sometimes carry an exec-less stub that
# systemd refuses; make sure our copy is syntactically the one that wins
systemd-analyze verify "$DEST/$unit" 2>&1 | grep -v "^$" || true
systemctl daemon-reload
systemctl enable --now "$unit"
systemctl --no-pager --full status "$unit" | sed -n '1,6p'
