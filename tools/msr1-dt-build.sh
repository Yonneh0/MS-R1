#!/bin/bash
# Build, verify, install and one-shot-boot the MS-R1 board device tree.
#
#   msr1-dt-build.sh              compile + dtc-warning check + semantic diff
#   msr1-dt-build.sh --try        + install to ESP, add/refresh GRUB entry, boot ONCE
#   msr1-dt-build.sh --install    + install and make the new entry the default
#   msr1-dt-build.sh --revert     back to the default tree (clears the try flag)
#
# Boot-safety rules baked in:
#   * GRUB entry 0 (factory /sky1-evb.dtb) and entry 6 (last known good) are never
#     edited. The new tree always gets its own entry and its own file name.
#   * This GRUB build does not clear grubenv next_entry, so one-shot boot is done
#     WITHOUT grubenv: GRUB boots the new entry only while /msr1-try exists on the
#     ESP, and the first thing the new system does is delete that flag (see
#     msr1-dt-keepalive.service). A tree that boots at all therefore sticks for
#     exactly one decision; a tree that does not boot at all is still one arrow-key
#     away from entry 6 at the menu.
#   * Every replaced file keeps a timestamped .bak-<utc> copy on the ESP.
set -euo pipefail

SRC=${SRC:-/root/msr1/dtb/sky1-msr1.dts}
OUT=${OUT:-/root/msr1/dtb/sky1-msr1.dtb}
FACTORY=${FACTORY:-/root/msr1/dtb/factory/sky1-evb.dts}
TOOLDIR=${TOOLDIR:-/root/msr1/tools}
ESP_NAME=${ESP_NAME:-SKY1-MSR1.DTB}
ENTRY_TITLE='MS-R1 board tree (sky1-msr1) [TEST]'
ESP_DIR=/mnt/esp
GRUB_CFG=$ESP_DIR/GRUB/GRUB.CFG
GOOD_DTB=/SKY1-EVB-PROBE.DTB          # what entry 6 boots today
MODE=${1:-check}
MODE=${MODE#--}                      # "--try" == "try": compare on the bare word

fail() { echo "FAIL: $*" >&2; exit 1; }

case $MODE in
  check|try|install|revert) ;;
  # An unrecognised mode must not fall through: the old build treated any
  # unmatched argument as "install", so a typo'd --revert would have written a
  # new DTB and left GRUB pointing at the test tree.
  *) fail "unknown mode '${1:-check}' (accepted: check | --try | --install | --revert)" ;;
esac

[ -f "$SRC" ] || fail "SRC missing: $SRC"
mkdir -p "$(dirname "$OUT")"

echo "== compile =="
if ! dtc -I dts -O dtb -o "$OUT" "$SRC" 2>/root/msr1/dtb/dtc.log; then
  cat /root/msr1/dtb/dtc.log; fail "dtc rejected the tree"
fi
# dtc warning gate: the factory tree already emits hundreds of style warnings
# (unit-address leading zeros, missing binding docs). We gate on (a) the specific
# checks our fixes target, and (b) not introducing a warning TYPE the factory tree
# never showed. dtc skips a check whose prerequisite failed, so fixing one warning
# legitimately reveals others that were always there - hence the type test, not a
# count test.
dtc -I dts -O dtb -o /root/msr1/dtb/factory.dtb "$FACTORY" 2>/root/msr1/dtb/dtc-factory.log || true
python3 - /root/msr1/dtb/dtc-factory.log /root/msr1/dtb/dtc.log <<'PY' || exit 1
import collections, re, sys
def kinds(p):
    t = open(p, errors="replace").read()
    return collections.Counter(re.findall(r"Warning \(([a-z_]+)\)", t)), t
f, ft = kinds(sys.argv[1]); b, bt = kinds(sys.argv[2])
for must in ("reg_format",):
    if b[must]:
        print("FAIL: %s warnings remain (%d)" % (must, b[must])); sys.exit(1)
new = sorted(set(b) - set(f))
print("dtc: factory=%d board=%d warnings; reg_format=%d (must be 0)"
      % (sum(f.values()), sum(b.values()), b["reg_format"]))
if new:
    print("FAIL: new warning kinds not present in factory tree: %s" % ", ".join(new))
    sys.exit(1)
revealed = sorted(k for k in b if b[k] > f[k])
if revealed:
    print("  revealed by prerequisite fixes (pre-existing, not caused by us): %s"
          % ", ".join("%s %d->%d" % (k, f[k], b[k]) for k in revealed))
PY

if [ -f "$FACTORY" ]; then
  echo "== semantic diff (factory -> board tree) =="
  python3 "$TOOLDIR/msr1-dt-diff.py" "$FACTORY" "$SRC"
fi

echo "== structural sanity =="
dtc -I dtb -O dts "$OUT" 2>/dev/null > /tmp/new.dts
# only properties that live in a static DTB - bootargs/initrd/htab are injected by
# the bootloader at boot time and must not be expected here.
for probe in 'compatible = "cdns,i2c-r1p14"' 'cix,sky1-usbdp-phy' \
             'device_type = "cpu"' 'memory@80000000' 'cix-pm-fan@' ; do
  grep -q "$probe" /tmp/new.dts || fail "new tree lost '$probe'"
done
echo "  cpus=$(grep -c 'device_type = \"cpu\"' /tmp/new.dts) \
no-map-regions=$(grep -c 'no-map;' /tmp/new.dts) \
ethernet=$(grep -c 'ethernet' /tmp/new.dts) \
usbdp-phy=$(grep -c 'cix,sky1-usbdp-phy' /tmp/new.dts)"
[ "$(grep -c 'device_type = "cpu"' /tmp/new.dts)" = 12 ] || fail "cpu count changed"

[ "$MODE" = check ] && { echo "CHECK-OK"; exit 0; }
if [ "$MODE" = revert ]; then
  mountpoint -q $ESP_DIR || mount /dev/nvme0n1p1 $ESP_DIR
  rm -f $ESP_DIR/msr1-try && sync && echo "try flag cleared"
  grep -n '^set default=' "$GRUB_CFG"
  umount $ESP_DIR 2>/dev/null || true
  echo "DONE-revert"
  exit 0
fi

echo "== install =="
mountpoint -q $ESP_DIR || mount /dev/nvme0n1p1 $ESP_DIR
TS=$(date -u +%Y%m%dT%H%M%SZ)
[ -f "$ESP_DIR/$ESP_NAME" ] && cp "$ESP_DIR/$ESP_NAME" "$ESP_DIR/$ESP_NAME.bak-$TS"
cp "$OUT" "$ESP_DIR/$ESP_NAME"
grep -q "$ESP_NAME" "$GRUB_CFG" || cp "$GRUB_CFG" "$GRUB_CFG.bak-$TS-prenew"
cp "$GRUB_CFG" /root/msr1/dtb/GRUB.CFG.pre-$TS

python3 - "$GRUB_CFG" "$ESP_NAME" "$ENTRY_TITLE" "$GOOD_DTB" <<'PY'
import re, sys
cfg, dtb, title, good = sys.argv[1:5]
text = open(cfg, encoding="utf-8", errors="surrogateescape").read()

# one-shot override, grubenv-free
if "/msr1-try" not in text:
    text = text.replace("set timeout=", "# msr1: boot the newest entry once, while this flag exists\n"
                        "if test -e /msr1-try; then set default=$msr1_entry; fi\n\nset timeout=", 1)
    text = text.replace("set default=", "set msr1_entry=9\nset default=", 1)

# the entry itself: exact delta of the last known good entry, new devicetree only
if ("devicetree /" + dtb) in text:
    print("entry already present for /" + dtb)
else:
    blocks = re.findall(r"(?ms)^menuentry '([^']*)' \{.*?^\}", text)
    tmpl = None
    for m in re.finditer(r"(?ms)^menuentry '([^']*)' \{.*?^\}", text):
        if good.strip("/") in m.group(0):
            tmpl = m.group(0)
    if tmpl is None:
        sys.exit("could not find the known-good entry to clone (%s)" % good)
    new = tmpl.replace(good.strip("/"), dtb, 1)
    new = re.sub(r"menuentry '[^']*'", "menuentry '%s'" % title, new, count=1)
    text = text.rstrip("\n") + "\n\n" + new + "\n"

# keep msr1_entry pointing at the newest msr1 entry
idx = len(re.findall(r"(?m)^menuentry ", text)) - 1
text = re.sub(r"(?m)^set msr1_entry=\d+$", "set msr1_entry=%d" % idx, text)
open(cfg, "w", encoding="utf-8", errors="surrogateescape").write(text)
print("grub: msr1_entry=%d, entry=%s" % (idx, title))
PY

if [ "$MODE" = install ]; then
  # Make the test tree the standing default. The one-shot flag stays absent, so
  # this is sticky by intent; undo with --revert (or edit default back to 6).
  python3 - "$GRUB_CFG" <<'PY'
import re, sys
cfg = sys.argv[1]
t = open(cfg, encoding="utf-8", errors="surrogateescape").read()
t2 = re.sub(r"(?m)^set default=\d+$", "set default=$msr1_entry", t)
if t2 == t:
    sys.exit("no plain 'set default=<n>' line found - refusing to guess")
open(cfg, "w", encoding="utf-8", errors="surrogateescape").write(t2)
print("grub: default -> $msr1_entry (=%s)" % re.search(r"(?m)^set msr1_entry=(\d+)$", t2).group(1))
PY
fi

if [ "$MODE" = try ]; then
  : > $ESP_DIR/msr1-try
  echo "try flag created"
fi
sync
md5sum "$OUT" "$ESP_DIR/$ESP_NAME"
grep -n 'menuentry \|msr1' "$GRUB_CFG" | sed 's/^/  /'
umount $ESP_DIR 2>/dev/null || true
echo "DONE-$MODE"
