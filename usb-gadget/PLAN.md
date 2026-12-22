# MS-R1 USB gadget — implementation plan (Phase 2 draft)

Companion to `RESEARCH.md` (citations live there) and `NOTES-for-lead.md` (asks of the lead).
Status: **plan only — no implementation code yet.** Nothing here has been run on the board.

---

## 0. Level-by-level verdict (the hub / hot-plug question) — read this first

Full analysis + citations in `RESEARCH.md` §"The hub / hot-plug requirement". Summary:

| Level | What it means | Verdict |
|---|---|---|
| **1. Multi-function composite per port** | HID keyboard + HID mouse + MSC on one socket, simultaneously | **DELIVERABLE.** This is exactly what configfs composite does. Satisfies "multiple simultaneous devices" with **no hub**. |
| **2. Hot-plug inside an enumerated device, no re-enumeration** | add/remove a *device* while the cable stays plugged | **Mostly no.** `f_mass_storage` can only medium-swap a LUN at runtime (`ro`/`file`/`forced_eject`), not add/remove LUNs (that forces unbind→rebind = re-enumeration). `f_tcm`/LIO can remap LUNs at runtime but a *new* LUN still needs a host rescan. **HID interfaces cannot appear/vanish without re-enumeration — proven** (`config_usb_cfg_link` returns `-EINVAL` while bound; `config_usb_cfg_unlink` forces unbind). |
| **3. A real hub in front, per-downstream-port connect/disconnect** | host sees a hub with N ports it can plug into | **NOT achievable in software on one UDC.** One UDC = one transceiver = one link = one "port"; a hub's downstream ports are separate physical links. No in-tree hub-emulation function. The board's USB sockets expose no per-port switchable downstream ports (to be confirmed by the probes in NOTES). |

**Honest bottom line for the operator:** the *effect* he wants — several devices on one port,
switchable at runtime, cable untouched — is delivered by **Level 1 (fixed composite) + Level 2
medium-swap for storage + fast configfs re-bind for structural personality changes**. A literal
USB hub is not deliverable on this silicon and will not be pretended. Structural personality
changes (adding/removing an interface, changing VID/PID or LUN count) *are* re-enumerations —
the host sees a fast automatic disconnect/reconnect; we document that plainly rather than hide it.

**Port inventory (restated, authoritative):** 2 × Type-C with CC/PD = **USBC0, USBC1**;
1 × Type-A, no CC = **USBC3** (device mode software-forced only); **USBC2 = live DisplayPort
output, OFF LIMITS — never configured**. "Per port" = **three independent UDCs** (`usbss_0/1/3`)
→ the daemon runs **three independent gadgets** (`g_msr1_0/1/2`), each with its own UDC bind,
lifecycle, and failure domain. One bad personality must not take down the other two.

---

## 1. Architecture chosen, and why

**Chosen: stock Linux gadget/composite stack driven by a userspace manager daemon.** No custom
kernel module is required for the primary design.

- Each usable socket gets its own configfs gadget bound to its own UDC. The host enumerates
  one USB device per socket.
- **Default personality per socket is a fixed composite** so all requested functions coexist:
  - USBC0 (Port A, default): **MSC** (folder `/srv/usbstorage/` via a loop-backed image).
  - USBC1 (Port B, default): **HID mouse** (slow-circle demo).
  - USBC3 (Port C, default): **HID keyboard** (102-key, idle, no phantom keys).
  - Because composite is per-socket and configurable, any socket can be reconfigured to carry
  *several* functions at once (kbd+mouse+MSC) — that is the Level-1 answer to "multiple
  simultaneous devices", and it needs no hub.
- **Runtime detach/configure** = configfs: `echo "" > …/UDC` to detach, rebuild functions,
  `echo <udc> > …/UDC` to re-attach. `/srv/usbdevice.json` is the source of truth; a daemon
  applies it and hot-reloads.
- **Why libcomposite/configfs (and what still needs a module):** `f_mass_storage` +
  libcomposite are in-kernel and **confirmed present** (measured: `CONFIG_USB_F_MASS_STORAGE=y`,
  `mass_storage` creatable) — the MSC personality needs **no** new kernel code. `f_hid` is
  **not** built in (`CONFIG_USB_CONFIGFS_F_HID` not set), but the gadget function registry is
  runtime (`usb_function_register`, exported; `usb_get_function_instance` even auto-loads a
  `usbfunc:hid` alias), so an **out-of-tree `f_hid` module** registers the `hid` function at
  insmod — see §2 (C8) and RESEARCH "Measured facts" M4. `raw-gadget` is documented "strictly
  debugging … not for production"; FunctionFS is not needed now that `f_mass_storage` is native.
- **Role (host↔device)** is a separate, gated concern from "personality":
  - USBC0/USBC1 (Type-C, RT5453H TCPC): role is driven by the PD controller + `rts5453`
    driver; the userspace lever that exists is the controller's `usb_role_switch` sysfs
    (`/sys/class/usb_role/<ctrl>-role-switch/role`, present iff the cdnsp fork keeps
    `allow_userspace_control`) — **verify on the board**. Power-role (source↔sink) is the
    hard part (§12 R2) and is **not** something this daemon should force blindly.
  - USBC3 (Type-A, no CC): device mode is forced by DT `dr_mode = "peripheral"` + reboot
    (board-side change the lead owns). Once in device mode it is always a device; personality
    changes are gadget-level only.

### What the host sees (enumeration), per approach
- Chosen (composite): one USB device per socket; descriptors from configfs; host loads
  `usb-storage` / `usbhid` per interface. Composite (kbd+mouse+MSC) loads `usbhid` twice +
  `usb-storage`.
- "Hub + device behind it": host would enumerate a Hub-class device whose downstream port has
  nothing attached (no second UDC exists). Not useful; not built.

### Storage backend decision (Port A — folder → mass storage)
**Implement: loop-backed image + native `f_mass_storage`, exFAT default, RW default with a `ro`
option, removable medium-swap semantics.**
- `/srv/usbstorage.img` (fixed-size sparse, e.g. 8 GiB) → `losetup -f` → `/dev/loopN` → format
  **exFAT** → mount at `/srv/usbstorage` → point the LUN's `file` at `/dev/loopN`.
- **Why loop+image, not a bare-file LUN:** the operator wants the *folder* to be the storage. A
  bare-file LUN (`file = /srv/usbstorage.img`) gives the host a disk but no R1-side folder; the
  loop+mount makes `/srv/usbstorage` the same storage the host sees. (`CONFIG_BLK_DEV_LOOP=y`,
  `MIN_COUNT=16` — measured.)
- **exFAT over FAT32:** >4 GiB files, native on Windows + macOS + Linux (`exfat`). Offer FAT32 as
  a config option for legacy hosts (4 GiB cap). (Confirm `exfat`/`fat` module availability —
  Phase-2 command 2.)
- **RW default, `ro` option:** `ro 1` for a sticky export (avoids corruption). No CD-ROM mode
  (that is for ISOs, not a folder).
- **Single-writer rule:** the same block device must not be mounted on R1 and held by the host at
  once. The daemon unmounts the R1-side mount when the gadget is attached (host owns the volume)
  and remounts on detach. Host writes land in the image → visible in `/srv/usbstorage`; folder
  writes (while detached) land in the image too.
- **Runtime "hot-plug" feel:** `f_mass_storage` medium-swap attrs (`ro`/`file`/`forced_eject`)
  let us eject/re-insert the volume without re-enumeration (RESEARCH §Level 2). Adding/removing a
  *LUN* would re-enumerate — not needed for a single-folder export.
- **Not chosen:** bare-file LUN (no R1 folder); `f_tcm`/UASP (heavy LIO deps, likely absent,
  Windows-UASP risk); custom MSC driver (reimplements a filesystem + target — RESEARCH §5.5).

---

## 2. Component list

| # | Component | Where | Role |
|---|---|---|---|
| C1 | `msr1-usbd` manager daemon | userspace (C) | Loads/validates `/srv/usbdevice.json`; builds/tears down one configfs gadget per socket; binds/unbinds UDCs; runs event sources; watches config for hot-reload; journald logging; per-socket failure isolation. |
| C2 | config builder | userspace (C, inside C1) | Turns a personality spec into configfs mkdir/symlink/attr writes; enforces "unbind before structural change"; atomic per-socket apply with rollback. |
| C3 | HID report-descriptor generator | userspace (C, pure logic) | Emits the binary report descriptors for 102-key keyboard (+LED output) and relative/absolute mouse; validated on X1. |
| C4 | event sources | userspace (C) | `simulated` (circle/script), `recorded` (JSON playback), `mirror` (evdev pass-through). Produce HID reports → write `/dev/hidgN`. Enforce "all-released on stop". |
| C5 | storage backend | userspace (C) + shell | Create/own the loop-backed image, `losetup`, format, point `f_mass_storage` LUN at it; runtime `ro`/`file`/`forced_eject` medium-swap. |
| C6 | role/attach helper | userspace (C) | Read `/sys/class/udc`, `/sys/class/usb_role`, `/sys/class/typec`; perform gated role/attach actions; refuse forbidden ports. |
| C7 | default config + service | `etc/` | `usbdevice.json` (defaults = the three personalities), `usb-gadget.service` (systemd), `usbdevice.schema.json`. |
| C8 | out-of-tree `f_hid` module (**PRIMARY** for personalities B/C) | `kernel/msr1_hid/` | Builds the in-tree `f_hid.c` (+ `u_f.h`/`u_hid.h`) as a module against the board headers; `insmod` registers the `hid` function type via `usb_function_register` (runtime registry, exported; `usbfunc:hid` alias auto-loads). This is the fix for `CONFIG_USB_CONFIGFS_F_HID` not set. |
| C9 | (fallback) legacy-composite `msr1_hid` | `kernel/` | Only if the out-of-tree `f_hid` route fails to link/load: a purpose-built `usb_composite_driver` bypassing configfs (symbols: `usb_composite_probe`, `usb_gadget_register_driver`, `usb_add_config`, `usb_add_function`; note the lead's `usb_gadget_unregister_driver_owner` was a wrong name — upstream is `usb_gadget_unregister_driver`). |

---

## 3. File layout

```
usb-gadget/
├── RESEARCH.md
├── PLAN.md                      (this file)
├── NOTES-for-lead.md
├── userspace/                   ← checkable on X1 (clang -fsyntax-only + python tests)
│   ├── Makefile                 (cc, -std=gnu11; builds msr1-usbd + libmsr1 + msr1ctl)
│   ├── src/
│   │   ├── main.c               daemon: config load, inotify/SIGUSR1 loop, per-socket workers
│   │   ├── config.c/.h          usbdevice.json parse + validate (schema + semantics)
│   │   ├── gadget.c/.h          configfs build/teardown, UDC bind/unbind, rollback
│   │   ├── hid_desc.c/.h        report-descriptor generation (keyboard/mouse)  [pure logic]
│   │   ├── circle.c/.h          slow-circle relative-mouse math                [pure logic]
│   │   ├── script.c/.h          recorded/scripted event playback state machine  [pure logic]
│   │   ├── source.c/.h          evdev mirror / hidraw LED round-trip
│   │   ├── storage.c/.h         loop image + f_mass_storage LUN management
│   │   ├── role.c/.h            udc/usb_role/typec sysfs helpers + interlocks
│   │   └── log.h                journald (stderr) helper
│   ├── tests/                   ← run on X1
│   │   ├── test_circle.c        (compiled+run with clang; golden vectors)
│   │   ├── test_hid_desc.c      (descriptor bytes vs reference)
│   │   ├── test_script.c        (playback determinism, release-all)
│   │   ├── test_config.py       (jsonschema validation of usbdevice.json + bad cases)
│   │   └── run_tests.sh
│   └── etc/
│       ├── usbdevice.json       (default: A=MSC, B=mouse-circle, C=keyboard-idle)
│       ├── usbdevice.schema.json
│       └── usb-gadget.service
├── kernel/                      ← built on the BOARD only (lead runs it)
│   ├── msr1_hid/                (PRIMARY: out-of-tree f_hid for personalities B/C)
│   │   ├── Makefile             (obj-m += msr1_hid.o; f_hid.c + u_f.h + u_hid.h vendored)
│   │   ├── f_hid.c              (verbatim copy of drivers/usb/gadget/function/f_hid.c)
│   │   ├── u_f.h   u_hid.h      (local headers f_hid.c includes)
│   │   └── README.md            (why: CONFIG_USB_CONFIGFS_F_HID not set; runtime registry)
│   ├── msr1_hid_legacy/         (FALLBACK C9: purpose-built usb_composite_driver)
│   └── msr1_role_helper.c       (OPTIONAL: usb_role_switch_set_role wrapper if fork lacks the sysfs knob)
├── scripts/
│   ├── check-config.sh          (RESEARCH §13 probes; run on board, paste output back)
│   ├── build-kernel.sh          (make -C /usr/src/linux-headers-6.6.10-cix-build-generic M=$PWD modules)
│   └── deploy.sh                (copy userspace/ + etc/ to board, enable service)
└── docs/
    └── OPERATOR-GUIDE.md        (how to use personalities; the honest re-enumeration statement)
```

Split rationale (per the lead's toolchain constraint): `userspace/` is plain C + Python and is
fully checkable on X1 (`clang -fsyntax-only -std=gnu11`, run tests). `kernel/` is the only
board-built part and is a fallback, not the primary path.

---

## 4. `/srv/usbdevice.json` — schema and defaults

Design goals: per-port personality, per-function options, event-source selection, hard
interlocks, atomic apply, never half-configured.

```jsonc
{
  "version": 1,
  "forbidden_ports": ["USBC2"],          // hard interlock: DP display port, never touched
  "ports": {
    "USBC0": {
      "enabled": true,
      "personality": "mass_storage",     // mass_storage | hid_mouse | hid_keyboard | composite | disabled
      "udc": "auto",                     // "auto" = resolve from DT; or pin a UDC name
      "mass_storage": {
        "image": "/srv/usbstorage.img", // loop-backed image file
        "size_mb": 8192,
        "fs": "exfat",                   // exfat | fat32 | ntfs (host-visible FS inside image)
        "mount": "/srv/usbstorage",     // R1-side mount of the image (folder == exported volume)
        "ro": false,
        "removable": true,
        "cdrom": false,
        "lun": 0
      }
    },
    "USBC1": {
      "enabled": true,
      "personality": "hid_mouse",
      "hid_mouse": {
        "mode": "circle",                // circle | script | mirror | idle
        "radius_px": 200,
        "rate_hz": 100,
        "absolute": false,               // relative (±127) vs absolute pointer
        "source": "simulated"            // simulated | recorded | mirror
      }
    },
    "USBC3": {
      "enabled": true,
      "personality": "hid_keyboard",
      "hid_keyboard": {
        "source": "idle",                // idle | script | recorded | mirror  (idle = register, send nothing)
        "boot_protocol": true            // subclass=1/protocol=1 boot keyboard + report protocol for media keys
      }
    }
  }
}
```

Validation rules (enforced before anything is applied):
- `personality` ∈ known set; unknown port name → reject.
- `forbidden_ports` entries are never configured, even if listed under `ports`.
- `mass_storage.image` exists/is creatable, `size_mb` > 0, `fs` ∈ known set.
- HID `source: mirror` requires a resolvable source device (checked at apply time, not just
  parse time); `source: recorded` requires a readable script file.
- Only one personality per port (composite is expressed by listing multiple functions in a
  future `composite.functions[]`; v1 = one personality per port).
- Apply is **atomic per socket**: validate whole file → for each changed socket, unbind →
  rebuild → rebind; on any error, roll that socket to last-known-good and log; **never** leave
  a half-built gadget; a failure on one socket never touches the others.

Defaults are exactly the operator's three: A = mass storage (`/srv/usbstorage/`), B = mouse
slow-circle, C = keyboard idle (registers, sends nothing).

---

## 5. Build / deploy / test plan

### Runs on X1 (no board, no kernel build)
- `clang -fsyntax-only -std=gnu11` over `userspace/src/*.c` (syntax gate).
- `userspace/tests/run_tests.sh`: compile + run `test_circle`, `test_hid_desc`, `test_script`
  with clang; run `test_config.py` (Python `jsonschema`) against `usbdevice.json` + malformed
  variants. These cover the pure-logic parts the lead called out (circle math, descriptor
  generation, scripting engine, JSON validation).
- `shellcheck scripts/*.sh`.

### Runs on the board (lead executes; I do not touch the board)
- `scripts/check-config.sh` — the RESEARCH §13 probes (gadget/UDC/function/config presence,
  role-switch/typec/udc sysfs, live DT dump, hub-silicon probes). Output pasted back to me.
- `scripts/build-kernel.sh` — **only if** a fallback kernel module is needed:
  `make -C /usr/src/linux-headers-6.6.10-cix-build-generic M=$PWD/kernel modules` (the
  proven out-of-tree path). Primary design needs **no** kernel build.
- `scripts/deploy.sh` — copy `userspace/` + `etc/` to the board, `systemctl enable --now
  usb-gadget.service`, then functional tests (below).

### Functional test plan (board, with a host PC)
1. Each socket enumerates with the right descriptors (`lsusb -v` on the host; `dmesg`).
2. MSC: host mounts the volume, writes a file, sees it appear under `/srv/usbstorage`.
3. Mouse: slow circle visible on the host; stop → pointer stops; detach → no stuck button.
4. Keyboard: registers as a keyboard; **idle sends nothing** (host log shows no input);
   on enable, types a known sequence then all-released.
5. Hot-reload: edit `usbdevice.json`, confirm atomic re-apply, no half-state, other sockets
   unaffected.
6. Failure injection: bad config → service logs error, keeps last-good, other sockets live.
7. Role/attach: detach/reattach via `UDC` write; confirm host sees disconnect/reconnect.

---

## 6. Ordered implementation checklist

1. [x] Phase-1 research + this plan (done).
2. [~] Config presence **measured** (lead, 2026-12-22): `f_mass_storage`/configfs/UDC/loop/
       uinput/hidraw all present; **only `f_hid` absent** (`CONFIG_USB_CONFIGFS_F_HID` not set).
       Remaining board checks: role-switch sysfs, live DT (USBC3 controller node), hub-silicon
       probes, and the `ff`/`loopback` `=y`-but-not-creatable discrepancy (open, non-blocking).
3. [ ] Scaffold `userspace/` (Makefile, log.h, config.c/h) + `etc/usbdevice.json` + schema;
       X1 syntax gate + `test_config.py` green.
4. [ ] `hid_desc.c/h` (keyboard + mouse descriptors) + `test_hid_desc.c` green on X1.
5. [ ] `circle.c/h` + `test_circle.c` green on X1.
6. [ ] `script.c/h` (playback + release-all) + `test_script.c` green on X1.
7. [ ] `gadget.c/h` (configfs build/teardown/bind/unbind/rollback) — board-test on one socket.
8. [ ] `storage.c/h` (loop image + LUN) — board-test MSC on USBC0.
9. [ ] `source.c/h` (simulated circle → mouse; idle keyboard; mirror via evdev/hidraw) —
       board-test B and C.
10. [ ] `role.c/h` + interlocks (forbidden ports, refuse unsafe role ops) — board-test.
11. [ ] `main.c` daemon loop (inotify/SIGUSR1, per-socket workers, failure isolation) +
       `usb-gadget.service`; board-test hot-reload + failure injection.
12. [ ] `docs/OPERATOR-GUIDE.md` with the honest re-enumeration statement.
13. [ ] (Only if needed) `kernel/` fallback module; lead builds + tests on the board.

### Phase 2 — first three board commands (lead runs; I do not)
1. **Running-config + registration-symbol cross-check** (settles whether the headers `.config`
   is the running config, and that the runtime function registry is live in the running kernel):
   ```sh
   grep -E 'CONFIG_USB_(GADGET|LIBCOMPOSITE|CONFIGFS|F_MASS_STORAGE|CONFIGFS_MASS_STORAGE|F_HID|CONFIGFS_F_HID|F_FS|CONFIGFS_F_FS|F_SS_LB|CONFIGFS_F_LB_SS|CDNS3|CDNS3_GADGET)=' /usr/src/linux-headers-$(uname -r)/.config
   grep -wE 'usb_function_register|usb_function_unregister|usb_get_function_instance|usb_put_function_instance|usb_add_function|usb_string_ids_n' /proc/kallsyms
   ls /sys/class/udc/; ls -d /sys/kernel/config/usb_gadget 2>&1
   ```
2. **Storage backing prerequisites** (loop + exFAT/FAT32 for the chosen storage design):
   ```sh
   losetup -f; ls /dev/loop* 2>&1 | head -3
   modprobe -n -v loop 2>&1 | head -2; modprobe -n -v exfat 2>&1 | head -2; modprobe -n -v fat 2>&1 | head -2
   grep -E 'CONFIG_(BLK_DEV_LOOP|BLK_DEV_LOOP_MIN_COUNT|EXFAT_FS|FAT_FS|NLS_UTF8|NLS_ISO8859_1)=' /usr/src/linux-headers-$(uname -r)/.config
   ```
3. **Route-1 end-to-end smoke test** (the decisive proof that an out-of-tree module can create a
   configfs function entry — I will hand over a ~20-line throwaway module + Makefile as Phase-2
   step 1; it registers a dummy `usb_function_driver` named `probe`, then):
   ```sh
   insmod probe.ko
   mkdir /sys/kernel/config/usb_gadget/probe_g/functions/probe.0 && echo OK \
     && rmdir /sys/kernel/config/usb_gadget/probe_g/functions/probe.0
   rmmod probe
   ```
   If `mkdir …/functions/probe.0` succeeds, Route 1 is proven and `f_hid` will work identically.
   (No-code alternative for now: `modprobe -n -v usb_f_hid 2>&1 | head -3; ls
   /lib/modules/$(uname -r)/kernel/drivers/usb/gadget/function/ 2>&1` to confirm no built-in
   `f_hid`.)

---

## 7. Open questions for the lead (also in NOTES-for-lead.md)

1. ~~Is `f_mass_storage` (and `f_hid`) actually in the shipped kernel?~~ **RESOLVED (measured):**
   `CONFIG_USB_F_MASS_STORAGE=y`, `CONFIG_USB_CONFIGFS_MASS_STORAGE=y`, `mass_storage` creatable →
   Port A works natively. The one real gap is `CONFIG_USB_CONFIGFS_F_HID` not set → out-of-tree
   `f_hid` module (§2 C8). **New open item:** `CONFIG_USB_CONFIGFS_F_FS=y`+`CONFIG_USB_F_FS=y` yet
   `ff` not creatable, and same for `F_LB_SS`/`loopback` — confirm whether the headers `.config`
   is exactly the running config (clean re-test of those two under verified names). Non-blocking
   for HID/MSC.
2. **Which controller node is USBC3 (Type-A)?** Lead's table says `92?0000.usb-controller`;
   the vendor EVB dts pairs `usb-phy@9180000` with `usb-controller@9160000` (`usbss_3`). The
   live DT decides which `dr_mode`/role-switch/sysfs paths apply. → DT dump.
3. **Does the cdnsp-sky1 fork keep `allow_userspace_control` on its `usb_role_switch`?**
   Decides whether `/sys/class/usb_role/*/role` exists for a userspace host↔device flip, or
   whether USBC0/1 role changes must go through the PD driver / DT only. → live check + vendor
   source.
4. **Vendor `cdns3`/`cdnsp` source to mirror** (paths in NOTES) so I can diff the fork against
   upstream v6.6 and say concretely what it changed/removed.
5. **Power-role policy for the Type-C ports.** R1 is `power_role=source` today; a device
   personality wants to be a sink. Forcing device mode without a power-role swap risks a
   source-source no-attach or wrong VBUS direction. Should the daemon ever attempt a role
   swap on USBC0/1, or is device-mode-on-Type-C out of scope until the PD work lands? (My
   recommendation: keep Type-C in host mode; do device demos on USBC3 first.)
6. **VBUS direction on USBC3 (Type-A).** If its receptacle sources VBUS, a A-to-A cable to a
   PC ties two sources together. Confirm before forcing device mode. → meter/schematic.
7. **Hub-silicon probes** (`usb3503`, `ec@76`, RT5453H GPIOs, any USB mux/hub chip) — run the
   NOTES command list so we can state definitively whether per-port switchable downstream
   ports exist (they almost certainly don't, but prove it).
8. **Target host OSes** for the MSC/HID personalities (Windows? Linux? both?) — affects exFAT
   vs FAT32 choice and whether UASP (`f_tcm`) is worth the complexity.
