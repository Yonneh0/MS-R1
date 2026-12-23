# DECISIONS — usb-gadget (cycle 7 first pass)

Baseline: `ANSWERS-B1-B3.md` (2026-12-23, boot 0) supersedes RESEARCH/PLAN/NOTES inferences.
Read-only pass; no other file touched. Corrections below are for the lead to apply.

## 1. Claim audit vs measurements

**DWC3-as-UDC: CLEAN — not present.** RESEARCH.md/PLAN.md have zero `dwc`; the UDC is named Cadence
throughout (§2.1:344-345 `CDNSP_SKY1`/`CDNSP_GADGET`; §3:422-482 `cdnsp-sky1`/`cdns3`; M2:154,219;
§13:942-945). Only `dwc` strings: NOTES:63 (diagnostic grep) and ANSWERS:6-12 (dismissing it). The
live-session DWC3 error did not propagate. Nothing to kill.

**"No UDC ⇒ impossible / config gap": CLEAN, one clarification.** The earlier uncertainty was already
resolved (M2:217-219; no risk-register entry). Clarify §13:925-927: an empty `/sys/class/udc/` here
is **not** "gadget core off" — per ANSWERS B3 both Type-C ports sit at `data=host`, so the OTG
controller's peripheral side is unregistered. Add: "empty udc + role=host is expected, not a gap."

**"DT entry/driver must be authored for role switching": OVERSTATED in 3 places — correct.**
- §4.3:523-530 "forcing peripheral on USBC3 realistically means a DT change + reboot … lead must
  own." Wrong for an otg+role-switch controller. ANSWERS B2: four controllers expose
  `/sys/class/usb_role/<ctrl>-role-switch/role`; B3: `9080000` is `dr_mode=otg` + role-switch. For
  those, device mode = `echo device > /sys/class/usb_role/9080000.usb-controller-role-switch/role`
  — no DT authoring, no reboot. DT+reboot applies ONLY to a controller stuck at `dr_mode=host`
  without role-switch (§3.1:438-440 is correct on that constraint).
- §12 R6:912 backout "fall back to DT `dr_mode` + reboot" — same overstatement; last-resort only.
- PLAN §1:64-66 "USBC3 … forced by DT `dr_mode = "peripheral"` + reboot." Same fix.
- ANSWERS B2 already states the task is satisfied ("nothing to author there"). Keep that.

**Storage fallback: MOOT — close it.** §5.4:611-617 and §12 R7:913 ("f_mass_storage absent") are
resolved: ANSWERS B1 + M2:156 confirm `CONFIG_USB_F_MASS_STORAGE=y` +
`CONFIG_USB_CONFIGFS_MASS_STORAGE=y`, `mass_storage` creatable. No fallback needed. HID real status:
`# CONFIG_USB_CONFIGFS_F_HID is not set` (ANSWERS B1, M2:157) → out-of-tree `f_hid` (Route 1)
required; PLAN C8/§2 correct. NOTES B1 "Why" (65-68) hedge is moot (shipped .config has it;
fragment/shipped disagreement already noted M2:166-168).

**Power-role claim contradicted per port.** §12 R2:908 + NOTES C3:133-137 + PLAN §1:62-63 say "R1's
Type-C ports are `power_role=source` today." ANSWERS B2: `port0 power=sink` (partner attached),
`port1 power=source`. Blanket "source" is wrong for port0; qualify per port. The source-source /
VBUS-collision risk applies to port1 only. (ANSWERS B3 consequence #3 agrees.)

**dr_mode statements need live refresh.** §0:237-240 (vendor-EVB otg) + lead-briefing §0:249-253
("dr_mode=host today") are superseded by ANSWERS B3 live values: `9080000=otg`, `91e0000=host`,
`9260000` unrecorded. Update §0 to the live per-node table.

**Socket-mapping inconsistency (resolve before flipping).** §0:238 maps `9080000`→USBC1 (Type-C);
§0:240 maps USBC3 (Type-A)→`9160000`. But ANSWERS B3 names `9080000` as "the candidate for device
personality" and the plan targets it, while C3/PLAN say "keep Type-C host, demo on USBC3." Either
9080000 is not USBC1, or the demo target conflicts with "Type-C stays host." Step 1 resolves it.

## 2. Source-verified vs assumed — mirror asks (NOTES §A)

Checked `reference/vendor-kernel/` (gitignored; explicit paths). All five gadget asks are **MISSING**:
1. `drivers/usb/gadget/functions.c` — MISSING
2. `drivers/usb/gadget/configfs.c` — MISSING
3. `include/linux/usb/composite.h` — MISSING
4. `drivers/usb/gadget/function/f_hid.c` (+`u_f.h`,`u_hid.h`,`Makefile`,`Kconfig`) — MISSING
5. `drivers/usb/gadget/udc/core.c` (+`legacy/Kconfig`) — MISSING

Also MISSING: `drivers/usb/cdns3/` (NOTES says it is in the lead's `/root/msr1/tools/gadget-src.tgz`,
not in this repo). PRESENT: `drivers_usb_typec_rts5453.c`, `arch_arm64_boot_dts_cix_sky1{,-evb,-alcor}.dts*`,
`arch_arm64_configs_cix.config`, `drivers_phy_cix_phy-cix-usbdp.{c,h}`.

**Consequence: Route 1 (out-of-tree `f_hid`) CANNOT be assessed from what we hold** — functions.c /
configfs.c / composite.h / f_hid.c are all absent. Mirror `drivers/usb/gadget/` from
`/root/src/linux-cix-6.6/` before confirming the f_hid route. Two NOTES items stay open: "mirrored
rts5453 matches tree?" (needs board source); "dts/cix has MS-R1 board DTS?" (mirror has sky1-alcor +
sky1-evb + sky1.dtsi; no MGP1WSB-named DTS; alcor==MS-R1 unconfirmed).

## 3. Decision card (board, in order; paste-able)

SSH unaffected by any step (ANSWERS B3). Input-drop risk is concentrated in step 3.

**Step 1 — Map USB topology; locate the touchscreen chain BEFORE any flip.** (read-only)
```sh
lsusb -t 2>/dev/null | sed -n '1,60p'
lsusb 2>/dev/null | grep -iE '27c0:0859|1a40:0801'   # touchscreen / Terminus hub
for u in /sys/bus/usb/devices/usb*; do
  printf '%s -> %s\n' "$(basename "$u")" "$(basename "$(readlink -f "$u/device" 2>/dev/null)")"
done
```
Expect: tree showing whether `27c0:0859` sits behind `1a40:0801` and under which `usbN`; the
`usbN -> <controller>` map says if `9080000` carries that chain. **If it does, step 3 drops input
until step 6.** Rollback: none (read-only).

**Step 2 — Baseline role/power state to restore.** (read-only)
```sh
for f in /sys/class/usb_role/*/role; do echo "$f = $(cat "$f")"; done
for p in /sys/class/typec/port*; do echo "== $p"; cat "$p"/data_role "$p"/power_role 2>/dev/null; done
ls /sys/class/udc/
```
Expect: role per controller (all `host`), port0 `data=host power=sink`, port1 `data=host
power=source`, `/sys/class/udc/` empty. Keep this — it is the restore reference.

**Step 3 — Flip 9080000 to device.** (WRITE — the risky step)
```sh
echo device > /sys/class/usb_role/9080000.usb-controller-role-switch/role
cat /sys/class/usb_role/9080000.usb-controller-role-switch/role
```
Expect: role reads `device`; dmesg shows 9080000's xHCI root hub going away and the peripheral/UDC
side starting (§4.4:540-545). **Risk:** if step 1 put the touchscreen chain on 9080000, input is
dead until step 6. If 9080000's Type-C port is `power=source` (port1), cabling a PC as a device
without a power-role swap may not attach (source-source) — do NOT cable a PC yet; test locally.
Rollback: `echo host > /sys/class/usb_role/9080000.usb-controller-role-switch/role`.

**Step 4 — Confirm a UDC appeared.** (read-only)
```sh
ls /sys/class/udc/
```
Expect: a UDC name (e.g. `9080000.usb-controller`) now present (was empty). If still empty, the fork
did not register the peripheral side — stop, do not proceed, roll back (step 3), report.

**Step 5 — Minimal configfs MSC gadget (only if step 4 showed a UDC).** (WRITE)
```sh
mount -t configfs none /sys/kernel/config 2>/dev/null
G=/sys/kernel/config/usb_gadget/msr1test
mkdir -p $G/functions/mass_storage.usb0/lun.0 $G/configs/c.1
echo 0x1d6b > $G/idVendor; echo 0x0107 > $G/idProduct
BACK=$(losetup -f --show <(truncate -s 64M /tmp/msr1test.img))   # backing block dev for the LUN
echo "$BACK" > $G/functions/mass_storage.usb0/lun.0/file
ln -s $G/functions/mass_storage.usb0 $G/configs/c.1/
echo "<UDC-FROM-STEP-4>" > $G/UDC
```
Expect: gadget binds; `cat /sys/class/udc/<udc>/state` → `configured`/`powered` once a host is
attached (`powered`/`default` with no host). Rollback: `echo "" > $G/UDC; rm -rf $G; losetup -d "$BACK"`.

**Step 6 — Detach and restore role.** (WRITE — cleanup; run even if step 5 failed)
```sh
echo "" > $G/UDC
rm -rf $G
[ -n "$BACK" ] && losetup -d "$BACK"
echo host > /sys/class/usb_role/9080000.usb-controller-role-switch/role
cat /sys/class/usb_role/9080000.usb-controller-role-switch/role   # verify host
ls /sys/class/udc/                                                # verify back to empty/original
```
Expect: role back to `host`, xHCI root hub returns, touchscreen (if on 9080000) re-enumerates,
`/sys/class/udc/` empty again. Leave the board as found.

## 4. Open questions — need meter / schematic / complete listing (not research)

- **R8 VBUS direction on the Type-A port (USBC3).** Closing observation: meter pin 1 (VBUS) of the
  Type-A receptacle while the port is in host mode — ~5 V = it sources (A-to-A to a PC ties two
  sources; do not force device mode); 0 V = sinks/absent. Schematic alternative: check the port's
  VBUS FET / whether it can sink. (RESEARCH R8:914; NOTES B6:116-119.)
- **C6 hub silicon — NOT closed.** The B3 i2c listing was truncated. Closing observation: a complete
  `ls /sys/bus/i2c/devices/` and `ls /sys/bus/spi/devices/`, plus
  `dtc -I fs -O dts /sys/firmware/devicetree/base 2>/dev/null | grep -iE 'usb3503|hub|mux|retimer|ts3usb|hd3ss|pi3usb'`.
  B3 already found no `usb3503`/mux node in the fdt; the i2c/spi enumeration is the missing half.
  (NOTES C6:144-146.)
- **Which physical socket is 9080000?** Board-resolvable first (step 1 `usbN -> controller` map +
  `lsusb -t`); if sysfs is ambiguous, confirm against the connector schematic — needed before
  reconciling "Type-C stays host" vs "demo on 9080000" (§1 inconsistency).
- **Touchscreen chain physical wiring.** If step 1 shows `27c0:0859`/`1a40:0801` but not which
  controller leg, the schematic (which USB controller the hub is wired to) is the closing observation.