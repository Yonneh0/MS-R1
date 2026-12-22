# NOTES for lead — what I need from you (MS-R1 USB gadget, Phase 1 → 2)

You own all board access; I have none and have not touched the board. Everything below is
either (A) vendor source to mirror into `reference/vendor-kernel/`, (B) live commands to run
and paste back, or (C) decisions/facts only you can settle. Ordered by how much they block me.

> **Correction (2026-12-22, measured on r1):** `10.255.0.2` is on physical NIC `enP3p1s0` (`ip -br addr`), **not** a USB gadget; default route is via Wi-Fi `wlP2p97s0`; `/sys/class/udc` is empty and no usb-gadget unit exists.

---

## A. Vendor source to mirror (by path under `/root/src/linux-cix-6.6/`)

You already have `/root/msr1/tools/gadget-src.tgz` containing `drivers/usb/cdns3`,
`drivers/usb/typec`, `drivers/phy/cix`, `arch/arm64/boot/dts/cix`, and
`Documentation/devicetree/bindings/usb` — that covers my old asks for cdns3, the PD driver, the
PHY drivers, the DT bindings, and the board DTS (*if* `dts/cix` includes the **MS-R1** board file,
not just `sky1-evb` — please confirm). The `cixtech/cix-linux-main` GitHub repo is only a patch
repo (its `drivers/usb` path 404s), so the board tree is the source of truth.

**Yes — please add `drivers/usb/gadget/`.** It is now the decisive ask, because it settles the
HID route (RESEARCH "Measured facts" M4; PLAN §2 C8). Specifically, to confirm the vendor fork
matches upstream v6.6 on the function-registration path (and to see what it changed):

1. `drivers/usb/gadget/functions.c` — the runtime function registry (`func_list`,
   `usb_function_register`/`usb_function_unregister`, `usb_get_function_instance` and its
   `request_module("usbfunc:%s")` autoload). **This one file decides whether Route 1
   (out-of-tree `f_hid`) works.**
2. `drivers/usb/gadget/configfs.c` — `function_make()` → `usb_get_function_instance()`, and the
   `UDC`/`max_speed` stores (confirm no fork-specific guards).
3. `include/linux/usb/composite.h` — `struct usb_function_driver`, `DECLARE_USB_FUNCTION[_INIT]`
   (the macro `f_hid.c` uses), and the `usb_function_register`/`unregister` prototypes.
4. `drivers/usb/gadget/function/f_hid.c` + `function/u_f.h` + `function/u_hid.h` +
   `function/Makefile` + the gadget `Kconfig` (`drivers/usb/gadget/Kconfig`) — to vendor `f_hid.c`
   into the out-of-tree module and to confirm its external symbol deps are all exported.
5. `drivers/usb/gadget/udc/core.c` + `drivers/usb/gadget/legacy/Kconfig` — for the Route-2
   fallback symbols (`usb_gadget_register_driver`/`unregister`, `usb_composite_probe`) and
   `soft_connect`/`state`.

With `functions.c` + `configfs.c` + `composite.h` + `f_hid.c` I can confirm Route 1 end-to-end and
say exactly what the minimal out-of-tree module must contain. With `cdns3/` (already in the tgz) I
can diff the `cdnsp-sky1` fork against upstream v6.6 and report what it changed
(`dr_mode`/`usb-role-switch`/`allow_userspace_control` survival).

Still outstanding from before: confirm the mirrored `drivers_usb_typec_rts5453.c` I have matches
the tree's RT5453H driver (I rely on "it registers no `typec_port_ops`"), and confirm `dts/cix`
contains the **MS-R1** board DTS (not only `sky1-evb`).

---

## B. Live commands to run (paste output back; group by group)

### B1 — kernel config / gadget presence (decides whether Port A works as-is)
```sh
uname -a
ls /sys/class/udc/
mount | grep configfs; ls /sys/kernel/config/usb_gadget/ 2>&1
find /lib/modules/$(uname -r) -name '*.ko*' | grep -iE 'mass|hid|composite|configfs|cdns|udc|gadget|loop|uinput|hidraw'
grep -iE 'mass_storage|f_hid|libcomposite|configfs|cdns|udc|loop|uinput|hidraw' \
  /lib/modules/$(uname -r)/modules.builtin /lib/modules/$(uname -r)/modules.builtin.modinfo 2>&1
lsmod | grep -iE 'mass|hid|composite|configfs|cdns|udc|gadget|loop|uinput|hidraw'
ls /sys/module/ | grep -iE 'mass|hid|composite|configfs|cdns|udc|gadget|loop|uinput|hidraw'
ls -la /usr/src/linux-headers-$(uname -r)/.config 2>&1
ls /sys/bus/platform/drivers/ | grep -iE 'cdns|usb|dwc|xhci'
```
**Why:** the vendor config fragment enables `CONFIG_USB_CONFIGFS` + `CONFIG_USB_CONFIGFS_F_HID`
but lists **no** `CONFIG_USB_F_MASS_STORAGE` / `CONFIG_USB_CONFIGFS_MASS_STORAGE` /
`CONFIG_USB_MASS_STORAGE` / `CONFIG_BLK_DEV_LOOP`. If the shipped kernel really lacks them,
Port A (the default personality!) needs a fallback decision before I write the storage backend.
Note: `modprobe` has no `--showconfig`; these are the real ways to read config presence.

### B2 — role switch / typec / udc live state (decides the host↔device lever)
```sh
ls /sys/class/usb_role/ 2>&1
for f in /sys/class/usb_role/*/role; do echo "$f = $(cat "$f" 2>/dev/null)"; done
ls /sys/class/typec/ 2>&1
for p in /sys/class/typec/port*; do echo "== $p"; cat "$p"/data_role "$p"/power_role "$p"/port_type "$p"/preferred_role 2>/dev/null; done
ls /sys/class/udc/
```
**Why:** tells me (a) whether the cdnsp fork exposes the userspace role knob
(`/sys/class/usb_role/*/role`, present iff `allow_userspace_control`), and (b) the current
data/power role of each Type-C port (expect `power_role=source` today).

### B3 — live device tree (resolves USBC3 + dr_mode + role-switch + hub silicon)
```sh
dtc -I fs -O dts /sys/firmware/devicetree/base > /tmp/live.dts 2>/tmp/dtc.err; echo "dtc rc=$?"; head -5 /tmp/dtc.err
grep -nE 'usbssp|usb-controller|dr_mode|usb-role-switch|cdns,usb|cix,sky1-usb' /tmp/live.dts
grep -n -A3 -B1 'dr_mode' /tmp/live.dts
grep -niE 'usb3503|hub|gpio-expander|ec@|04070000|mux|switch|retimer|ts3usb|hd3ss|pi3usb' /tmp/live.dts
ls /sys/bus/i2c/devices/
ls /sys/bus/spi/devices/ 2>/dev/null
ls /sys/bus/usb/devices/
lsusb -t 2>/dev/null; lsusb 2>/dev/null
modinfo usb3503 2>&1 | head -3
dmesg | grep -iE 'usb3503|hub|rts5453|cdns|usbssp' | head -40
```
**Why:** resolves §C1 (which controller node USBC3 really is), shows each socket's `dr_mode`,
and probes for the hub/port-switch silicon you flagged (`usb3503`, `ec@76`, RT5453H GPIOs).
Board is DT-only (`acpi=off`), so the DT is authoritative; no ACPI tables at runtime.

### B4 — input devices + hidraw (for the mirror feature)
```sh
cat /proc/bus/input/devices
ls -l /dev/input/ /dev/hidraw* 2>&1
ls /sys/class/input/
```

### B5 — storage-backing prerequisites
```sh
losetup -f 2>&1
modprobe -n -v loop 2>&1 | head
ls /dev/loop* 2>&1
grep -iE 'exfat|fat|ntfs' /lib/modules/$(uname -r)/modules.builtin 2>&1
modprobe -n -v exfat 2>&1 | head -2; modprobe -n -v fat 2>&1 | head -2
```

### B6 — not a command (needs a meter / schematic): VBUS direction on USBC3
Confirm whether the Type-A receptacle **sources** VBUS (standard host port) or can **sink**
it. If it sources, a A-to-A cable to a PC ties two VBUS sources together — do not force device
mode on USBC3 until this is known. (Flagged as risk R8 in RESEARCH.md.)

---

## C. Decisions / facts only you can settle

- **C1 — USBC3 controller node.** Your table says `92?0000.usb-controller`; the vendor EVB dts
  pairs `usb-phy@9180000` with `usb-controller@9160000` (`usbss_3`), and `usbhs_0` is at
  `9260000`. Which node is the Type-A port *actually* on the live board, what is its `dr_mode`,
  and does it have `usb-role-switch`? (B3 answers this.) It decides whether USBC3 device mode
  is a `dr_mode`-in-DT change or a role-switch write.
- **C2 — does the cdnsp fork keep `allow_userspace_control`?** (B2 + vendor source A1.) If yes,
  USBC0/1 host↔device can be flipped from userspace via `/sys/class/usb_role/*/role`; if no,
  role changes on Type-C go through the PD driver / DT only.
- **C3 — power-role policy for the Type-C ports.** R1 is `power_role=source` today; a device
  personality wants to be a **sink**. Forcing device mode without a power-role swap risks a
  source-source no-attach or wrong VBUS direction. My recommendation: **keep USBC0/1 in host
  mode; do device demos on USBC3 first**, and treat Type-C device mode as out of scope until
  your PD work lands. Confirm or override.
- **C4 — target host OSes** for the MSC/HID personalities (Windows? Linux? both?). Affects
  exFAT-vs-FAT32 and whether UASP (`f_tcm`) is worth its complexity.
- **C5 — ~~fallback choice if `f_mass_storage` is absent~~ RESOLVED:** `f_mass_storage` is
  present (measured: `CONFIG_USB_F_MASS_STORAGE=y`, creatable), so no storage fallback is needed.
  The only out-of-tree module is `f_hid` (Route 1, PLAN §2 C8); Route 2 (legacy composite) is the
  fallback only if Route 1 fails to link/load.
- **C6 — hub-silicon verdict** (pending B3): confirm there is **no** per-port switchable
  downstream port on the USB sockets, so we can state definitively that a real USB hub is not
  an option and the composite + re-bind design is the ceiling.

---

## D. Method / tooling notes (so you know what I did and didn't do)

(Mirror list = **§A**, updated this round: `drivers/usb/gadget/` is now the decisive ask.)

- I did **not** use `browsermcp` (it drives your real Chrome and would need a pairing code
  relayed through you). All web research used `web_fetch` against primary sources:
  `raw.githubusercontent.com/torvalds/linux/v6.6/…`, `docs.kernel.org`, `usb.org/documents`,
  and the GitHub contents API. Every citation in RESEARCH.md is a URL I actually opened.
- The `websearch` MCP tool returned irrelevant results this session (generic Linux pages), so
  I did **not** rely on it for any external prior-art claim. The one place that matters —
  "is there prior art for a software USB hub in the Linux gadget framework" — is therefore
  **not exhaustively verified externally**; I verified only that v6.6 has no in-tree hub
  function (function-directory listing). Flagged as a gap in RESEARCH.md §Level 3. If you want
  that closed, I can drive `browsermcp` for a real search — say the word.
- I have written **no implementation code** and touched nothing outside `usb-gadget/`. The
  board is untouched.
