# MS-R1 USB gadget — Phase 1 research

Scope: how to give each MS-R1 USB socket a runtime-selectable "device personality"
(mass storage / HID mouse / HID keyboard), driven from `/srv/usbdevice.json`, on kernel
`6.6.10-cix-build-generic` (aarch64, CIX P1 / CP8180 "Sky1", device-tree-only boot).

Method: primary sources only — kernel.org docs, the v6.6 kernel tree (read via
raw.githubusercontent.com/torvalds/linux/v6.6 and the USB-IF document library), and the
vendor sources already mirrored in this repo. Every claim below carries the URL or repo
path it came from. Board-side facts are stated as *configured facts + the command that
reads live state*; nothing here was measured on the board (I have no board access — the
lead owns it).

Repo-local sources cited by path (read-only, in this repo):
- `reference/vendor-kernel/arch_arm64_configs_cix.config` — vendor defconfig fragment.
- `reference/vendor-kernel/arch_arm64_boot_dts_cix_sky1.dtsi` + `…-evb.dts` — vendor DT.
- `reference/vendor-kernel/drivers_usb_typec_rts5453.c` — RT5453H TCPC driver.
- `reference/vendor-kernel/drivers_phy_cix_phy-cix-usbdp.c` / `.h` — combo PHY driver.
- `reference/q3-research/edk2-cix-sky1/…/MGP1WSB/ACPI/LinuxAcpiConfig.h` — UEFI board tree.
- `FACTS.md` — consolidated factbook (board facts inherited; re-verified where noted).

---

## The hub / hot-plug requirement — level-by-level verdict

(Operator requirement, escalated mid-research: each device-mode port must appear to the host
as a USB **hub**, so that (1) devices can be added/removed while the cable stays plugged in,
and (2) each port carries multiple simultaneous devices, e.g. keyboard + mouse + mass
storage.)

**Port inventory (restated):** 2 × Type-C with CC/PD = **USBC0, USBC1**; 1 × Type-A with no
CC = **USBC3** (device mode software-forced only, no cable-based role signalling);
**USBC2 = the live DisplayPort output, OFF LIMITS**. "Per port" therefore means **three
independent UDCs** (`usbss_0/1/3`), and the manager daemon runs **three independent gadgets**
(`g_msr1_0/1/2`), each with its own UDC bind, its own lifecycle, and its own failure domain —
one bad personality must not take down the other two.

### Level 1 — multi-function composite per port: DELIVERABLE (this is the right tool).
A configfs composite gadget puts several *interfaces* on one USB device: HID keyboard +
HID mouse + MSC simultaneously, on one socket. The host enumerates one device and loads
`usbhid` (×2 HID interfaces) + `usb-storage` (MSC interface). This satisfies the operator's
"multiple simultaneous devices" goal **without a hub** — a composite device *is* multiple
logical devices on one physical link.
[configfs gadget doc](https://docs.kernel.org/usb/gadget_configfs.html);
[configfs.c](https://raw.githubusercontent.com/torvalds/linux/v6.6/drivers/usb/gadget/configfs.c)
(functions are symlinked into `configs/c.1/`; several functions = several interfaces;
`configfs_composite_bind()` attaches every function of every config at bind time).

### Level 2 — hot-plug *within* an enumerated device, no re-enumeration: PARTIAL, mostly no.
- **MSC LUN add/remove with `f_mass_storage`: NO (needs re-enumeration).** Adding a LUN
  (`fsg_lun_make`) returns `-EBUSY` unless the function is unbound (`refcnt == 0`); removing
  one (`fsg_lun_drop`) calls `unregister_gadget_item()` (unbinds the whole gadget) if bound.
  So a LUN appearing/disappearing = unbind + rebind = the host sees disconnect/reconnect.
  What you **can** change at runtime without re-enumeration: a LUN's `ro`, its backing `file`
  (for removable LUNs), `nofua`, and `forced_eject` — i.e. **medium-swap semantics** (eject /
  re-insert in the *same* drive), not a new drive appearing.
  [f_mass_storage.c](https://raw.githubusercontent.com/torvalds/linux/v6.6/drivers/usb/gadget/function/f_mass_storage.c)
  (`fsg_lun_make`, `fsg_lun_drop`, `fsg_opts_stall_store` all gate on `refcnt`).
- **UASP / `f_tcm` (LIO target): runtime LUN *mapping* yes, USB-level hot-plug still no.**
  `f_tcm` is the "Target based USB-Gadget": it implements **both BOT/BBB (alt 0) and UAS/UASP
  (alt 1)** and is a `target_core` fabric (`usb_gadget`), so LUNs and backstores are managed
  through the **LIO configfs** (`/sys/kernel/config/target/...`), not the gadget configfs.
  You can add/remove backstores and link/unlink LUNs on a live TPG. But a *new LUN* is only
  discovered by the host on a SCSI rescan / at enumeration; USB MSC enumerates LUNs at
  attach (`US_BULK_GET_MAX_LUN` returns the TPG's linked-LUN count). So "a new disk appears
  with the cable plugged in" still needs a host-side rescan and is not guaranteed without
  re-enumeration.
  [f_tcm.c](https://raw.githubusercontent.com/torvalds/linux/v6.6/drivers/usb/gadget/function/f_tcm.c)
  (header comment; `bot_intf_desc`/`uasp_intf_desc`; `target_register_template(&usbg_ops)`;
  `US_BULK_GET_MAX_LUN` → `tpg->tpg_port_count`);
  [gadget Kconfig `USB_CONFIGFS_F_TCM`](https://raw.githubusercontent.com/torvalds/linux/v6.6/drivers/usb/gadget/Kconfig)
  ("BOT ... alt 0 ... UAS ... alt 1").
  - **Windows driver binding:** BOT → `usbstor.sys`; UAS → `uaspstor.sys`. UASP support on
    Windows hosts is real but historically finicky — **verify on the target hosts** before
    choosing UAS; BOT/BBB is the safe default. (Verify-on-host, not a kernel fact.)
  - **Directory tree → LUN:** identical problem to `f_mass_storage` — no native "directory"
    backstore; you still map a folder to a block device (loop image) per LUN.
- **HID interface appear/vanish without re-enumeration: NO — proven from source.** A USB
  device's interfaces are fixed by its **configuration descriptor** and enumerated by the
  host at `SET_CONFIGURATION`. In configfs, linking a function into a config is **rejected
  with `-EINVAL` while the gadget is bound to a UDC** (`config_usb_cfg_link`), and unlinking
  **forces an unbind** (`config_usb_cfg_unlink`: *"ideally I would like to forbid to unlink
  functions while a gadget is bound to an UDC … we simply force an unbind"*). `f_hid`
  creates its interface at bind and has no runtime add/remove path. So a keyboard/mouse
  interface cannot appear or vanish without a re-enumeration (unbind → rebind). There is no
  "unplug one HID interface" operation.
  [configfs.c](https://raw.githubusercontent.com/torvalds/linux/v6.6/drivers/usb/gadget/configfs.c)
  (`config_usb_cfg_link`, `config_usb_cfg_unlink`, `configfs_composite_bind`);
  [f_hid.c](https://raw.githubusercontent.com/torvalds/linux/v6.6/drivers/usb/gadget/function/f_hid.c).
  **Design the UX around this:** personalities that change HID *content/source* need no
  re-enumeration; personalities that change HID *topology* do.

### Level 3 — a real hub in front, per-downstream-port connect/disconnect: NOT achievable in software on one UDC; needs silicon this board doesn't expose on its USB sockets.
- **One UDC = one transceiver = one link = one "port".** A USB hub's downstream ports are
  separate physical links (each with its own transceiver); the host's hub driver resets and
  enumerates each downstream port independently, talking to the device behind *that port's*
  lines. A single UDC has one pair of D+/D− (and one SS pair) — there is no second set of
  lines for a downstream device to answer on, so a software "hub" cannot present working
  downstream ports. (Architectural conclusion from the one-UDC-one-device model; the USB
  spec is the authority and was not independently fetched this session.)
- **No in-tree hub-emulation function.** The v6.6 gadget function directory contains no
  `f_hub`/hub function
  ([function dir listing](https://api.github.com/repos/torvalds/linux/contents/drivers/usb/gadget/function?ref=v6.6)).
  I did **not** exhaustively verify external prior art (the session's web-search tool
  returned irrelevant results); flagged as a gap, but nothing in mainline suggests a usable
  software hub.
- **Real hub / port-switch silicon on this board: unverified — probe it (commands in
  NOTES-for-lead.md).** Leads to check: the `usb3503` driver is registered (SMSC USB3503 =
  USB2 hub with an OTG link) but *driver presence ≠ chip fitted*; an EC at `i2c@04070000`
  addr `0x76` (`ec@76`); RT5453H TCPC GPIOs. Even if a USB2 hub chip were fitted, it would be
  a **host-side** hub for the R1's own ports — it does not make the R1's *device-mode* socket
  appear as a hub to an external host. A Type-C mux/switch (DP altmode) routes one link, it
  does not create hub ports.

### What to actually build (ranked), and the honest UX statement
1. **Fixed composite per port** (HID keyboard + HID mouse + MSC always present). Delivers
   "multiple simultaneous devices" fully; using them needs no re-enumeration. *Primary.*
2. **Storage "hot-plug" = medium-swap** via `f_mass_storage` runtime `ro`/`file`/`forced_eject`
   (eject/insert in the same LUN), or **`f_tcm`/LIO** if UASP + dynamic LUN mapping is wanted
   (accept the host-rescan caveat + verify Windows UASP). *Secondary.*
3. **Personality switches** that change HID *source/content* or the MSC backing need **no**
   re-enumeration (just change what the daemon writes / which LUN is mapped). Switches that
   change device *structure* (add/remove an interface, VID/PID, LUN count) use a **fast
   configfs re-bind** — the host sees a quick automatic disconnect/reconnect, **cable
   untouched**. Documented honestly as re-enumeration, not hidden.
4. **A real hub is out of scope**: not achievable in software on one UDC, and the board's USB
   sockets expose no per-port switchable downstream ports (verify via the probes). If the
   operator truly needs independently hot-pluggable downstream devices, that is a hardware
   question (external hub / multiple ports), not a software one.

**Bottom line:** the operator's *effect* (several devices on one port, switchable at runtime)
is delivered by Level 1 + Level 2 medium-swap + fast re-bind; a literal USB hub (Level 3) is
not deliverable on this silicon and must not be pretended.

---

## Measured facts (lead, live board) and corrections to this document

Added after the lead measured the board himself (2026-12-22). These supersede the inferences in
§§2–3, 5, 13 wherever they conflict. Inference is marked as inference; nothing here was measured
by me (I have no board access).

### M1 — configfs function availability (live `mkdir` test, errnos captured, cleaned up after)
- **Creatable:** `acm`, `obex`, `ecm`, `eem`, `ncm`, `rndis`, `mass_storage`, `midi`.
- **Not creatable (`ENOENT`):** `hid` (the correct name — genuinely absent), `ff`, `loopback`,
  `uac2_u1`. The lead's first two wrong names `serial`/`subset` are actually **`gser`** and
  **`ecm_subset`** in this tree — do **not** read those as "serial / ECM-subset missing".
  `ff`/`loopback` were not re-tested under verified names → treat as unverified.

### M2 — the kernel config artifact exists
`/usr/src/linux-headers-6.6.10-cix-build-generic/.config` (244887 bytes, Apr 29 2026). Still no
`/proc/config.gz`, still no `/boot/config-*`. Measured values:
```
CONFIG_USB_CDNS3=m            CONFIG_USB_CDNS3_GADGET=y    CONFIG_USB_CDNS3_HOST=y
CONFIG_USB_GADGET=y           CONFIG_USB_LIBCOMPOSITE=y
CONFIG_USB_CONFIGFS=y         CONFIG_USB_CONFIGFS_MASS_STORAGE=y   CONFIG_USB_F_MASS_STORAGE=y
CONFIG_USB_CONFIGFS_F_HID is not set        <-- the only real gap for personalities B and C
CONFIG_USB_CONFIGFS_F_FS=y   CONFIG_USB_F_FS=y             (yet `ff` not creatable — open)
CONFIG_USB_CONFIGFS_F_LB_SS=y CONFIG_USB_F_SS_LB=y         (yet `loopback` not creatable — open)
CONFIG_BLK_DEV_LOOP=y         CONFIG_BLK_DEV_LOOP_MIN_COUNT=16
CONFIG_INPUT_UINPUT=y         CONFIG_HIDRAW=y              CONFIG_HID=y
CONFIG_MODVERSIONS=y          CONFIG_LOCALVERSION="-cix-build"
```
Treat this `.config` as *probably* the running config but **not proven** — the two `=y`-but-not-
creatable cases below keep it from being proven. Note the vendor *fragment*
(`reference/vendor-kernel/arch_arm64_configs_cix.config`) and the shipped `.config` even disagree
on `CONFIG_USB_CONFIGFS_F_HID` (fragment `=y`, shipped not-set): **the shipped `.config` is
authoritative.**

### M3 — out-of-tree modules can use the gadget core (the important one)
The headers' `Module.symvers` is **not** a usable source of truth here (20000 lines, 15278 owned
by `vmlinux`, **zero** `usb_*` symbols). Empirical throwaway-module test instead:
- Built with **strict modpost** against `/lib/modules/$(uname -r)/build`, `insmod` **succeeded**:
  `usb_add_function`, `usb_string_ids_n`, `usb_get_function_instance`, `typec_register_port` all
  resolved to real vmlinux addresses; `rmmod` clean.
- A second test resolved `usb_function_register`, `usb_function_unregister`, `usb_add_config`,
  failing only on `usb_gadget_unregister_driver_owner`. That symbol name is wrong — upstream is
  `usb_gadget_unregister_driver` (returns `void`); the `_owner` suffix belongs to the register
  side. Treat the `_owner` failure as a test artifact, not a missing capability.

### M4 — the function registry is RUNTIME, not a compile-time array (settles the HID route)
Confirmed from upstream v6.6 `drivers/usb/gadget/functions.c` (this board runs a 6.6 fork; the
vendor copy is requested in NOTES §A to confirm no fork drift):
- `static LIST_HEAD(func_list)` + `func_lock` — a runtime registry.
- `int usb_function_register(struct usb_function_driver *newf)` — **EXPORT_SYMBOL_GPL**; adds the
  type to `func_list` (`-EEXIST` if the name is taken).
- `void usb_function_unregister(struct usb_function_driver *fd)` — removes it. *(The upstream
  functions.c as fetched shows no `EXPORT_SYMBOL` on this one; the lead's modpost resolved it, so
  it is exported in this kernel — confirm in the mirrored copy.)*
- `struct usb_function_instance *usb_get_function_instance(const char *name)` —
  **EXPORT_SYMBOL_GPL**; searches `func_list` by name; **on a miss calls
  `request_module("usbfunc:%s", name)` and retries** — so a module carrying
  `MODULE_ALIAS("usbfunc:hid")` is auto-loaded by `mkdir functions/hid.usb0`.
- `include/linux/usb/composite.h`: `DECLARE_USB_FUNCTION_INIT(_name, alloc_inst, alloc_func)`
  defines the registry object (`_name ## usb_func`, e.g. `hidusb_func` / `tcmusb_func`) and
  generates `module_init`→`usb_function_register()` / `module_exit`→`usb_function_unregister()`,
  plus `MODULE_ALIAS("usbfunc:" _name)`. `f_hid.c` ends with exactly
  `DECLARE_USB_FUNCTION_INIT(hid, hidg_alloc_inst, hidg_alloc)`.
- `configfs.c` `function_make()` calls `usb_get_function_instance(func_name)` — configfs.c is
  **generic** and carries **no** per-function `CONFIG_USB_CONFIGFS_F_*` guards. That is why the
  lead's grep for `CONFIG_USB_CONFIGFS_F_HID` in configfs.c found nothing: expected, not
  suspicious. The Kconfig symbol only gates whether `f_hid.o` is built *into* the kernel
  (`function/Makefile`: `obj-$(CONFIG_USB_F_HID) += f_hid.o`).

**Consequence (the HID route decision):** `CONFIG_USB_CONFIGFS_F_HID is not set` only means
`f_hid` is not built into vmlinux. Because registration is runtime and exported, building
`f_hid.c` as an **out-of-tree module** registers the `hid` function type at `insmod`, and
`mkdir …/functions/hid.usb0` then works (or auto-loads via the `usbfunc:hid` alias). No kernel
rebuild, no configfs.c change. → **PLAN.md commits to this (Route 1), with the legacy-composite
Route 2 as fallback.**

### Statements in this document that are now discarded / corrected
- **§2.1 / §13 "mass-storage gadget may be absent from the shipped kernel"** — DISCARDED as a
  live risk. M2 shows `CONFIG_USB_F_MASS_STORAGE=y` + `CONFIG_USB_CONFIGFS_MASS_STORAGE=y`, and
  M1 shows `mass_storage` creatable. **Port A works natively.** (The vendor *fragment* simply
  didn't list them; the shipped `.config` does.)
- **§3 / §12 "uncertain whether the gadget stack / UDC is present"** — RESOLVED: `USB_GADGET=y`,
  `LIBCOMPOSITE=y`, `CONFIGFS=y`, `CDNS3=m` + `CDNS3_GADGET=y` + `CDNS3_HOST=y`. Note `CDNS3=m`
  (a module), and the live UDC driver is the CIX fork `cdnsp-sky1`.
- **The "compile-time function-type array" assumption** — DISCARDED: the registry is a runtime
  `LIST_HEAD` with `usb_function_register/unregister` + `request_module` autoload (M4).
- **§6.3 "no UAS gadget function"** — already corrected in place to "UAS is available via
  `f_tcm`"; remains corrected.
- **Open discrepancy (flagged, not resolved):** `CONFIG_USB_CONFIGFS_F_FS=y`+`CONFIG_USB_F_FS=y`
  yet `ff` not creatable; `CONFIG_USB_CONFIGFS_F_LB_SS=y`+`CONFIG_USB_F_SS_LB=y` yet `loopback`
  not creatable. Either the `.config` is not exactly the running config, or the fork's function
  Makefile/Kconfig or registration differs for those two. Does **not** affect the HID/MSC route
  (whose `.config`↔reality pairs both agree), but it is why M2's `.config` is "probably, not
  proven". Clean re-test of `ff`/`loopback` under verified names is outstanding.

---

## 0. Board ground truth that constrains the design

| Socket | Connector | PD/TCPC | Controller node (vendor DT) | dr_mode (vendor evb DT) | role-switch in DT |
|---|---|---|---|---|---|
| USBC0 | Type-C | RT5453H @ i2c-7 0x30 | `usb@9000000` → `usb-controller@9010000` (`cdns,usbssp`) | `otg` | yes (`usb-role-switch`, endpoint → `usbc0_role_sw`) |
| USBC1 | Type-C | RT5453H @ i2c-7 0x31 | `usb@9070000` → `usb-controller@9080000` | `otg` | yes |
| USBC2 | **DP output — OFF LIMITS** | none | `usb@90e0000` → `usb-controller@90f0000` | `otg` (EVB) | yes (EVB) |
| USBC3 | Type-A | none (`USBC3_PD_EN=0`) | `usb@9150000` → `usb-controller@9160000` (phy `usb-phy@9180000`) | `otg` (EVB) | yes (EVB, via `rts5453@31`) |

Sources: `reference/vendor-kernel/arch_arm64_boot_dts_cix_sky1-evb.dts` lines 1447–1634
(`&usbss_0..3 { dr_mode = "otg"; usb-role-switch; … }`, `&usbss_4/5, &usbhs_0..3 {
dr_mode = "host" }`), lines 1739–1793 (`rts5453@30/31` with `usbc_con2/3` connectors
declaring `data-role="host" power-role="source" try-power-role="source"` and role-switch +
phy-switch endpoints); `LinuxAcpiConfig.h` lines 30–46 (`USBC0/1_PD_EN=1`,
`USBC2_PD_EN=0 … USBC_PHY_MODE_DP`, `USBC3_PD_EN=0 … USBC_PHY_MODE_USB`).

Lead-supplied live-DT facts (this session's briefing, authoritative over the EVB dts):
- Each socket is a two-node stack: glue `cix,sky1-usbssp` + controller `cdns,usbssp` with
  `reg-names = "otg","dev","xhci"`, `interrupt-names = "host","peripheral","otg","wakeup"`,
  `maximum-speed = "super-speed-plus"`, `dr_mode = "host"` **today**, `phys`/`phy-names =
  "cdnsp,usb3-phy"`. The `dev` block + `peripheral` IRQ mean **device mode is real silicon**.
- Alias map `usb0..usb9` → glue nodes at `9000000, 9070000, 90e0000, 9150000, 91c0300,
  91c0304, 9250000, 9280000, 92b0000, 92e0000`.
- **No USB4 / Thunderbolt** anywhere on this board (lead checked all 29 vendor DTBs, SPI
  images, UEFI tree, DSDT). Ports are USB 3.1 Gen2 DRD; RT5453H TCPC on the two Type-C.
- Connectors: 2× Type-C (USBC0/1, CC lines + PD), 1× Type-A (USBC3, no CC → role can only be
  software-forced), USBC2 = live DisplayPort output, **never touch**.

Open discrepancy to confirm against the live DT (see NOTES-for-lead.md): the lead's table
puts USBC3's controller at `92?0000.usb-controller`, but the vendor EVB dts pairs
`usb-phy@9180000` with `usb-controller@9160000` (`usbss_3`). The live DT decides which
controller node the Type-A port actually is, and therefore which `dr_mode`/role-switch/sysfs
paths apply to it.

---

## 1. Architecture: gadget framework, not a "hub with a device behind it"

**Question:** is "a kernel driver that registers as a USB hub with one mass-storage device
plugged into it" the right model, or the Linux gadget/composite framework?

**Answer: the gadget/composite framework.** Reasons, each sourced:

- The Linux USB *device* (peripheral/gadget) side is modeled as: one **UDC** (USB Device
  Controller — the physical peripheral controller) ← one **gadget driver** (the function
  layer, e.g. `libcomposite`) ← one or more **functions** (`f_mass_storage`, `f_hid`, …).
  The host enumerates exactly **one USB device** on that port.
  [kernel USB gadget docs index](https://docs.kernel.org/usb/index.html);
  [configfs gadget doc](https://docs.kernel.org/usb/gadget_configfs.html);
  [UDC core](https://raw.githubusercontent.com/torvalds/linux/v6.6/drivers/usb/gadget/udc/core.c).
- A **hub** is a separate USB *device* of Hub class that the host's hub driver enumerates;
  its downstream ports are only useful if something is physically plugged into them. On a
  single physical port there is exactly one cable to exactly one device (the R1's UDC). You
  cannot make software "plug a second device into" the same port. So a "hub + storage behind
  it" topology on one port is not achievable in software; the host would see a hub with an
  empty downstream port.
- What the operator actually wants — *"host PC can use R1 as a mass storage device"* — is
  precisely what the gadget framework delivers: the R1's UDC presents **one USB device** on
  that port whose single interface is a Mass Storage (SCSI) device; the host loads `usb-storage`
  and mounts it. No hub needed, none desirable.
- If a literal hub-with-downstream-device were required, it needs **external hub silicon**
  (a real USB hub chip between R1 and the host) or a second physical UDC — neither is a
  software topology on one socket. (Stated for completeness; not recommended.)
- **One UDC = one composite device per socket.** Each of the three usable sockets has its own
  controller (`usbss_0/1/3`), so they are independent: USBC0 can stay host (charge a phone)
  while USBC3 is a device (keyboard). You cannot put two gadgets on one UDC.
- **Alternative userspace paths, and why not:**
  - `raw-gadget` (`CONFIG_USB_RAW_GADGET`, `/dev/raw-gadget`): lets userspace implement the
    whole gadget, but the kernel doc calls it *"strictly a debugging feature … should not be
    used in production"* and points to FunctionFS instead.
    [raw-gadget doc](https://docs.kernel.org/usb/raw-gadget.html). It also still binds to a
    physical UDC, so it does not remove the need for the cdnsp/cdns3 UDC driver.
  - `FunctionFS` (`CONFIG_USB_FUNCTIONFS`, `/dev/usbdgN`): userspace implements **one**
    function's protocol. Viable for a custom storage protocol, but for standard MSC the
    in-kernel `f_mass_storage` is simpler and battle-tested. Kept as a fallback if
    `f_mass_storage` is unavailable (see §5/§12).
  - A **custom kernel function driver** implementing MSC from scratch: possible but heavy —
    it must implement the Bulk-Only Transport state machine, the SCSI subset (§6), endpoint
    management, and LUN handling. Only worth it if `f_mass_storage` cannot be enabled.

**What the host enumerates, per approach:**
- Gadget/composite (chosen): one USB device on the port; descriptors come from the configfs
  gadget; if you combine MSC+HID in one config the host loads `usb-storage` **and** `usbhid`
  for the two interfaces (composite). Single-function configs load only the matching driver.
- "Hub + device": host enumerates a Hub-class device; its downstream port shows nothing
  connected (no second UDC exists). Not useful.

---

## 2. The Linux gadget stack on 6.6 (libcomposite / configfs / UDC binding)

All symbol names and behaviors below are from the v6.6 tree.

### 2.1 Layers and Kconfig symbols
- `CONFIG_USB_GADGET` — the gadget framework (menuconfig, `tristate`).
  [drivers/usb/gadget/Kconfig](https://raw.githubusercontent.com/torvalds/linux/v6.6/drivers/usb/gadget/Kconfig)
- `CONFIG_USB_LIBCOMPOSITE` — the composite (multi-function) gadget driver; `select CONFIGFS_FS`.
- `CONFIG_USB_CONFIGFS` — configure the gadget through configfs; `select USB_LIBCOMPOSITE`.
- Function drivers: `CONFIG_USB_F_MASS_STORAGE` (+ `CONFIG_USB_F_HID`, `CONFIG_USB_F_UVC`, …),
  each `tristate`, `select USB_LIBCOMPOSITE`.
- configfs function selectors (note the **asymmetric** naming):
  - `CONFIG_USB_CONFIGFS_MASS_STORAGE` — "Mass storage" — `depends on USB_CONFIGFS && BLOCK`,
    `select USB_F_MASS_STORAGE`. (**No** `_F_` in the name.)
  - `CONFIG_USB_CONFIGFS_F_HID` — "HID function" — `depends on USB_CONFIGFS`,
    `select USB_F_HID`. (**With** `_F_`.)
  - Also `USB_CONFIGFS_F_UVC`, `USB_CONFIGFS_F_PRINTER`, `USB_CONFIGFS_F_UAC1/2`,
    `USB_CONFIGFS_F_MIDI`, `USB_CONFIGFS_F_LB_SS`, `USB_CONFIGFS_TCM`, …
- Legacy precomposed gadgets (alternative to configfs): `CONFIG_USB_MASS_STORAGE`
  (`g_mass_storage`), `CONFIG_USB_G_HID` (`g_hid`), `CONFIG_USB_G_MULTI`, `CONFIG_USB_G_ACM_MS`,
  `CONFIG_USB_GADGETFS`, `CONFIG_USB_FUNCTIONFS`, `CONFIG_USB_RAW_GADGET`.
  [drivers/usb/gadget/legacy/Kconfig](https://raw.githubusercontent.com/torvalds/linux/v6.6/drivers/usb/gadget/legacy/Kconfig)
- UDC driver for this SoC: see §3 (`CONFIG_USB_CDNSP_SKY1` / `CONFIG_USB_CDNSP_GADGET` on the
  vendor tree; upstream equivalent `CONFIG_USB_CDNS3` / `CONFIG_USB_CDNS3_GADGET`).

**Vendor-tree reality check** (`reference/vendor-kernel/arch_arm64_configs_cix.config`,
lines 199–236): the fragment enables `CONFIG_USB_CDNS_SUPPORT/CDNSP/CDNSP_SKY1/CDNSP_GADGET/
CDNSP_HOST`, `CONFIG_TYPEC`, `CONFIG_TYPEC_RTS5453`, `CONFIG_TYPEC_CS32G053`,
`CONFIG_USB_CONFIGFS=y`, `CONFIG_USB_CONFIGFS_F_HID=y`, `CONFIG_INPUT_UINPUT=y`,
`CONFIG_TYPEC_DP_ALTMODE=m`, `CONFIG_TYPEC_TCPM=y`. It does **not** list
`CONFIG_USB_F_MASS_STORAGE`, `CONFIG_USB_CONFIGFS_MASS_STORAGE`, `CONFIG_USB_MASS_STORAGE`,
or `CONFIG_BLK_DEV_LOOP`. The fragment is only ~600 lines (clearly partial) and is **not** the
shipped config. **Resolved by live measurement (see "Measured facts"):** the shipped
`/usr/src/linux-headers-6.6.10-cix-build-generic/.config` has `CONFIG_USB_F_MASS_STORAGE=y` and
`CONFIG_USB_CONFIGFS_MASS_STORAGE=y`, and `mass_storage` is creatable — **Port A works natively,
no fallback needed.** The one real gap is `CONFIG_USB_CONFIGFS_F_HID` (not set), handled by the
out-of-tree `f_hid` module (PLAN §1/§2). Note the fragment and the shipped `.config` disagree on
`CONFIG_USB_CONFIGFS_F_HID` (fragment `=y`, shipped not-set): treat the shipped `.config` as
authoritative.

### 2.2 configfs gadget layout and the attach/detach attributes
From [drivers/usb/gadget/configfs.c](https://raw.githubusercontent.com/torvalds/linux/v6.6/drivers/usb/gadget/configfs.c)
and the [configfs gadget doc](https://docs.kernel.org/usb/gadget_configfs.html):

```
/sys/kernel/config/usb_gadget/
└── <gadget>/                      # mkdir to create
    ├── idVendor, idProduct        # u16 hex, e.g. 0x1d6b
    ├── bcdDevice, bcdUSB, bDeviceClass/…
    ├── UDC                        # RW: write the UDC name to bind (attach)
    ├── max_speed                  # RW (super|high|full)
    ├── strings/<lang>/02…         # manufacturer/product/serial
    ├── os_desc/                   # Microsoft OS descriptors (Win10+ compid etc.)
    ├── configs/<name>/            # mkdir; MaxPower, bmAttributes
    │   └── <name>
    └── functions/<func>.<inst>/   # mkdir "<func>.<inst>"; symlink into a config
```

- **Attach (enable):** `echo <udc-name> > /sys/kernel/config/usb_gadget/<g>/UDC`.
  `gadget_dev_desc_UDC_store()` calls `usb_gadget_register_driver()` → binds the composite
  driver to the UDC, starts it, and pulls up (connect). [configfs.c](https://raw.githubusercontent.com/torvalds/linux/v6.6/drivers/usb/gadget/configfs.c)
- **Detach (disable):** `echo "" > …/UDC` (empty write) → `usb_gadget_unregister_driver()` →
  disconnect + stop. This is the runtime "detachable" primitive.
- **Add a function:** `mkdir functions/mass_storage.usb0` (or `hid.usb0`), set its attributes,
  then `ln -s …/functions/mass_storage.usb0 …/configs/c.1/`. Symlinking is only allowed while
  the gadget is **not** bound to a UDC (`config_usb_cfg_link` returns `-EINVAL` if `udc_name`
  is set); unlinking forces an unbind first (`config_usb_cfg_unlink` calls
  `unregister_gadget()` when bound). So **reconfiguring functions requires unbind →
  re-link → rebind** — i.e. a re-enumeration on the host.
- **Remove a function:** `rmdir functions/<func>.<inst>` (must not be in use / gadget unbound).
- Function instances are reference-counted; `usb_get_function_instance()` auto-loads the
  module via `request_module` (configfs doc, "Function instances" note).

### 2.3 UDC binding, soft_connect, gadget state (UDC-core sysfs)
From [drivers/usb/gadget/udc/core.c](https://raw.githubusercontent.com/torvalds/linux/v6.6/drivers/usb/gadget/udc/core.c):
- UDCs appear under `/sys/class/udc/<udc-name>/`. The name is the controller's parent-device
  name (`dev_set_name(&udc->dev, "%s", kobject_name(&gadget->dev.parent->kobj))`), i.e. the
  platform-device name of the `cdns,usbssp` node (e.g. `9010000.usb-controller`). **Read it
  live:** `ls /sys/class/udc/`.
- `soft_connect` (RW): write `connect` / `disconnect` to pull the D+ / D- line up or down
  **without** unbinding the driver. Requires a gadget driver already bound
  (`gadget->is_registered`), else `-EINVAL`. This is the fine-grained "attach/detach the bus"
  knob; `UDC` bind/unbind is the coarse one.
- `state` (RO): gadget state machine string (`powered`, `default`, `address`, `configured`,
  …). `function` (RO): bound gadget driver's `function` name.
- `current_speed`, `maximum_speed`, `is_otg`, `is_a_peripheral`, `is_selfpowered`, etc. (RO).
- Binding a gadget driver to the UDC auto-starts it and connects (`usb_gadget_register_driver`
  → `usb_udc_connect_control`); unbinding disconnects + stops.

### 2.4 One function per socket vs composite
- Per socket: create one gadget dir per UDC, bind each to its own UDC. Each socket then
  presents exactly its configured function(s).
- Composite: put several function symlinks under one `configs/c.1/` (e.g. MSC + HID) and bind
  that one gadget to one UDC. The host sees one device with multiple interfaces. For this
  project each personality is single-function per port, so composite is only needed if you
  want, say, MSC+HID on the same port simultaneously (not requested; supported by the same
  machinery).

---

## 3. Which UDC driver this SoC uses, and what it supports

### 3.1 Upstream Cadence driver (v6.6)
- `drivers/usb/cdns3/` is the Cadence **USBSS/USBSSP dual-role** driver.
  [Kconfig](https://raw.githubusercontent.com/torvalds/linux/v6.6/drivers/usb/cdns3/Kconfig):
  - `CONFIG_USB_CDNS_SUPPORT` (`select USB_ROLE_SWITCH`, `select USB_XHCI_PLATFORM`),
  - `CONFIG_USB_CDNS3` (the DRD controller; `cdns3.ko`),
  - `CONFIG_USB_CDNS3_GADGET` — *"Cadence USB3 device controller … supports FF, HS and SS
    mode. It doesn't support LS and SSP mode."* `depends on USB_GADGET=y || USB_GADGET=USB_CDNS3`,
  - `CONFIG_USB_CDNS3_HOST` — host side is XHCI-compliant (uses the standard xHCI driver),
  - plus `USB_CDNSP_PCI` / `USB_CDNSP_GADGET` / `USB_CDNSP_HOST` for the PCIe CDNSP variant.
- [core.c](https://raw.githubusercontent.com/torvalds/linux/v6.6/drivers/usb/cdns3/core.c)
  (`cdns_core_init_role`, `cdns_role_set`, `cdns_hw_role_switch`, `cdns_init`):
  - DR mode comes from `usb_get_dr_mode(dev)` (the DT `dr_mode` property; EVB dts uses
    `dr_mode = "otg"`). If unknown, it falls back to Kconfig (`CDNS3_HOST`+`CDNS3_GADGET` →
    OTG, etc.).
  - `dr_mode == USB_DR_MODE_HOST` → only roles NONE/HOST allowed; `PERIPHERAL` → only
    NONE/DEVICE (`cdns_role_set` rejects the rest with `-EINVAL`). **So DT `dr_mode` is a hard
    constraint on what role-switch can do.**
  - If the DT node has `usb-role-switch`, `cdns_init()` registers a `usb_role_switch` with
    **`sw_desc.allow_userspace_control = true`** and `cdns_hw_role_switch()` becomes a no-op
    (the hardware state machine is bypassed; the role is driven entirely through the
    role-switch framework). This is the hook the RT5453H TCPC driver uses, and the hook that
    gives userspace a sysfs knob (§4).
  - Role start/stop: `cdns_role_start(cdns, USB_ROLE_DEVICE)` calls `cdns->gadget_init` (the
    device/peripheral side); `USB_ROLE_HOST` calls `cdns_host_init` (xHCI). The two are
    mutually exclusive per controller — **you cannot run gadget and xHCI on the same
    controller at once** (see §12 risk register).

### 3.2 The CIX fork (`cdnsp-sky1`) — what we know and what we must verify
- Live system binds `cdnsp-sky1` (glue/controller) plus `cdns-usbssp`, `cix-usb3-phy`,
  `cix-usbdp-phy`, `cix,sky1-usb2-phy` (lead's live `/sys/bus/platform/drivers/` listing).
- Vendor DT uses `compatible = "cdns,usbssp"` for the controller node and
  `"cix,sky1-usbssp"` for the glue — **not** upstream's `"cdns,usb3"`. So the upstream
  `cdns3` driver will **not** bind; the CIX fork does.
- Vendor defconfig symbol is `CONFIG_USB_CDNSP_SKY1` (+ `CDNSP_GADGET`/`CDNSP_HOST`), i.e. a
  Sky1-specific platform variant of the CDNSP driver — upstream v6.6 only has `USB_CDNSP_PCI`
  for the PCIe variant, no `SKY1`.
- The DT `reg-names = "otg","dev","xhci"` and `interrupt-names = "host","peripheral","otg",
  "wakeup"` match the DRD shape (otg + device + xhci register blocks; host/peripheral/otg
  IRQs), so the silicon is the same Cadence USBSS DRD family upstream `cdns3` targets.

**What the fork likely changed / could be missing (risk to flag, not asserted):**
- Renamed compatibles (`cdns,usbssp` vs `cdns,usb3`) and reg-name spelling (`dev` vs
  upstream's gadget reg-name) — so any upstream-based tooling/assumptions about node names
  may not line up.
- The fork may predate or diverge from upstream fixes in `gadget.c`/`core.c` (e.g. endpoint
  handling, role-switch semantics, `allow_userspace_control`). **Unverified** until the vendor
  source is mirrored.
- Whether the fork keeps `usb_add_gadget_udc()` registration, the `usb-role-switch` handling,
  and `allow_userspace_control = true` — **this determines whether §4's userspace role knob
  exists at all.** Must be confirmed from source / on the board.

**Vendor files to mirror (ask in NOTES-for-lead.md, by path under
`/root/src/linux-cix-6.6/`):**
`drivers/usb/cdns3/` (whole dir: `Kconfig`, `Makefile`, `core.c`, `core.h`, `gadget.c`,
`gadget.h`, `host.c`, `drd.c`, `core-regs.h`, `cdns3.h`), the glue driver for
`cix,sky1-usbssp` (likely `drivers/usb/cdns3/` or a CIX-specific dir — ask), and
`Documentation/devicetree/bindings/usb/cdns3*` if present. With those I can diff against
upstream v6.6 and answer "what did the fork remove" concretely.

---

## 4. Role switching to device mode, per port type

### 4.1 The role-switch framework
- `struct usb_role_switch` + `usb_role_switch_set_role()/get_role()` —
  [include/linux/usb/role.h](https://raw.githubusercontent.com/torvalds/linux/v6.6/include/linux/usb/role.h).
  Roles: `USB_ROLE_NONE/HOST/DEVICE`. The descriptor has `allow_userspace_control`
  (*"If true userspace may change the role through sysfs"*).
- Implementation: [drivers/usb/roles/class.c](https://raw.githubusercontent.com/torvalds/linux/v6.6/drivers/usb/roles/class.c).
  Registers a class named **`usb_role`**; each switch is a device named
  `"%s-role-switch"` (or `desc->name`). The **`role`** sysfs attribute is created **only if
  `allow_userspace_control` is true** (`usb_role_switch_is_visible()`), and accepts
  `none`/`host`/`device` (plus `0`/false → none). Writing it calls
  `usb_role_switch_set_role()` → the controller's `set` callback (for cdns3: `cdns_role_set`).
- **Userspace path (if the fork keeps `allow_userspace_control`):**
  `echo device > /sys/class/usb_role/<ctrl>-role-switch/role`. Discover the exact name with
  `ls /sys/class/usb_role/`. This is the cleanest runtime host↔device flip **provided**
  DT `dr_mode` permits it (see §3.1: `dr_mode=host` rejects `device`).

### 4.2 Type-C connector class (the two Type-C sockets)
- The RT5453H TCPC driver (`reference/vendor-kernel/drivers_usb_typec_rts5453.c`) is a
  `typec` port driver: it reads `power-role`/`data-role`/`try-power-role` from DT, calls
  `usb_role_switch_set_role()` and `typec_set_pwr_role()/typec_set_data_role()` in response
  to PD events, and registers the connector's role-switch + phy-switch endpoints.
- **It registers no `typec_port_ops`** (grep of the mirrored source finds no
  `typec_port_ops`, `.set_data_role`, `.set_power_role`, or `pr_ops`). The Type-C ABI
  documents `data_role`/`power_role`/`port_type`/`preferred_role` as **writable**
  ([sysfs-class-typec ABI](https://raw.githubusercontent.com/torvalds/linux/v6.6/Documentation/ABI/testing/sysfs-class-typec)),
  but a write only works if the port driver implements the corresponding op. With no port
  ops in this driver, **`/sys/class/typec/portX/data_role` and `power_role` are expected to
  be read-only / not-swappable on this board.** Confirm live (`cat`, then attempt a write and
  read back).
- Consequence: on the Type-C sockets, role changes are driven by the **PD controller +
  rts5453 driver**, not by a userspace typec write. The userspace lever that *does* exist is
  the cdns3/cdnsp `usb_role_switch` sysfs (§4.1) — but writing it fights the PD driver and
  bypasses power-role negotiation (see §12, the VBUS/power-role problem).

### 4.3 Forcing peripheral mode on the Type-A port (no CC lines)
- USBC3 has no CC lines → no role detection, no PD. Device mode must be **software-forced**.
- The mechanism is the controller's **`dr_mode`**: set the controller node's `dr_mode =
  "peripheral"` in the device tree (the EVB dts currently uses `"otg"`/`"host"`; the lead's
  live DT shows `"host"`). With `dr_mode = "peripheral"`, `cdns_core_init_role()` starts the
  controller directly in `USB_ROLE_DEVICE` and `cdns_role_set()` will only accept NONE/DEVICE.
- There is **no module param / sysfs / debugfs** in upstream cdns3 to change `dr_mode` at
  runtime; it is read once at probe (`usb_get_dr_mode`). So forcing peripheral on USBC3
  realistically means a **DT change + reboot** (or a small kernel patch / a role-switch
  registration if the fork exposes one). This is a board-side change the lead must own.
- Because a Type-A cable cannot signal a role swap, once USBC3 is in peripheral mode it is
  *always* a device on that port; "personality changes" there are gadget-level (which
  function), not role-level.
- **Electrical caveat (verify before enabling):** a standard Type-A *host* port sources VBUS.
  If USBC3's receptacle is wired as a host port and you connect it to a PC with a A-to-A
  cable, you tie two VBUS sources together. Confirm the port's VBUS direction (meter /
  schematic) and that the board can sink VBUS (or that its VBUS FET is disabled) before
  forcing device mode. Flagged in §12.

### 4.4 What happens to xHCI when the role flips
- The controller is DRD: host side = xHCI (shows as a root hub, e.g. `usb10` for USBC0
  today), device side = the UDC/gadget. Flipping to device **stops the xHCI** (`cdns_role_stop`
  → host stop) and **starts the gadget** (`cdns_role_start(DEVICE)` → `gadget_init`). The
  root hub disappears; `/sys/class/udc/<name>` becomes the active interface. Flipping back
  restores xHCI. They are mutually exclusive (§3.1, §12).

---

## 5. Mass storage backed by a folder

### 5.1 What `f_mass_storage` accepts
- It takes a **block device or a regular file** per LUN — **not a directory**.
  [f_mass_storage.c](https://raw.githubusercontent.com/torvalds/linux/v6.6/drivers/usb/gadget/function/f_mass_storage.c)
  (`fsg_lun_open`, `file` param) and the
  [mass-storage doc](https://docs.kernel.org/usb/mass-storage.html).
- configfs LUN attributes (from f_mass_storage.c): `file`, `ro`, `removable`, `cdrom`,
  `nofua`, `inquiry_string` (RW, `"vendor product release"`), plus a write-only
  `forced_eject`; function-level `stall` (RW) and `num_buffers` (only with
  `CONFIG_USB_GADGET_DEBUG_FILES`). LUNs are subdirectories `lun.0 … lun.N`
  (`fsg_lun_make`, `FSG_MAX_LUNS`).
- **`FSG_MAX_LUNS = 16`** and **`FSG_BUFLEN = 16384` (16 KiB)** per
  [storage_common.h](https://raw.githubusercontent.com/torvalds/linux/v6.6/drivers/usb/gadget/function/storage_common.h).
  (Note: the mass-storage.rst page still says "at most FSG_MAX_LUNS (8)"; the v6.6 header
  says 16 — trust the header.)
- Legacy `g_mass_storage` module params (`file`, `ro`, `removable`, `cdrom`, `nofua`, `luns`,
  `stall`, `noflush`? — actually `nofua`) mirror these; sysfs under
  `/sys/module/g_mass_storage/parameters/`. [mass-storage doc](https://docs.kernel.org/usb/mass-storage.html)

### 5.2 Folder → block device (the design)
`/srv/usbstorage/` is a directory; the host must see a block device. Bridge it with a
**loop-backed image file**:
1. Create/own an image file, e.g. `/srv/usbstorage.img` (fixed size, e.g. 8–32 GiB, sparse).
2. `losetup -f --show /srv/usbstorage.img` → `/dev/loopN` (needs `CONFIG_BLK_DEV_LOOP`).
3. Format `/dev/loopN` once with a host-compatible FS (see §5.3).
4. Point `f_mass_storage` at `/dev/loopN` (`echo /dev/loopN > …/functions/mass_storage.usb0/lun.0/file`).
5. Mount `/dev/loopN` at `/srv/usbstorage` **on the R1 side** so the folder and the image are
   the same storage; the host writes land in the folder and vice-versa.
- **Fixed vs auto-growing:** use a **fixed-size sparse image** (predictable capacity for
  `READ CAPACITY`, no surprise ENOSPC mid-write). Auto-growing (losetup on a growing file)
  is fragile because the host caches capacity at enumeration.
- **Read-only vs writable:** default writable; `ro 1` for a "sticky" export. CD-ROM mode
  (`cdrom 1`) forces read-only and presents a CD drive (useful for an ISO, not for a folder).
- **Sector size:** use 512-byte sectors (`blkbits=9`) for maximum host compatibility;
  `f_mass_storage` derives `blkbits`/`blksize` from the bound block device
  (storage_common.h `fsg_lun.blkbits/blksize`). 4k-native loops work but some hosts/OSes
  grumble; 512 is the safe default.
- **LUN count:** one LUN (`lun.0`) is what "a folder" means; multi-LUN is supported up to 16
  but not needed here.

### 5.3 Filesystem choice for host compatibility
- **Windows** reads/writes FAT32 and exFAT natively; **ext4 is invisible to Windows** (and
  to macOS without third-party drivers). For "host PC can use R1 as a mass storage device"
  the image must be **FAT32** (≤4 GiB files, universal) or **exFAT** (large files, Win+mac
  native, Linux via `exfat` module). Recommend **exFAT** for a general-purpose folder,
  FAT32 if maximum legacy compatibility matters. (Design choice; the FS lives inside the
  image, the host never sees the loop/ext4 layer.)
- The R1-side mount of the image can be the same FS (exFAT/FAT32) so both sides agree.

### 5.4 Consistency, cache, and the folder-change hazard
- The host caches; the R1 also caches. If the R1 modifies `/srv/usbstorage` **while the host
  has it mounted**, you get divergence/corruption. Rules:
  - Treat the export as **host-owned while attached**: the R1 side should not write while the
    gadget is connected (or only when the host has unmounted/ejected).
  - Honor **`SYNCHRONIZE CACHE`** (f_mass_storage implements it) and host-initiated eject;
    on detach, flush.
  - `nofua` (ignore FUA on WRITE10/12) is a compatibility toggle; leave default (FUA honored)
    unless a host misbehaves.
  - There is no `noflush` in v6.6 `f_mass_storage` (the old `g_mass_storage`/FSG had
    `noflush`? — not in the v6.6 param set above); cache control is via SBC
    `SYNCHRONIZE CACHE` + `START STOP`/eject. Do not promise a `noflush` knob.
- **Fallback if `f_mass_storage` is not in the kernel (§2.1):** in rough order of preference
  (a) rebuild/extend the kernel with `CONFIG_USB_F_MASS_STORAGE`+`CONFIG_USB_CONFIGFS_MASS_STORAGE`
  (out-of-tree module is *not* possible for a function the core doesn't export — it must be
  in-tree or the symbol available); (b) `FunctionFS` + a userspace MSC daemon (needs
  `CONFIG_USB_FUNCTIONFS`, also not in the fragment); (c) a custom out-of-tree kernel function
  driver implementing MSC (heavy, last resort). All three need a board-side decision — flag
  to lead, do not assume.

### 5.5 Custom "expose a directory tree directly" driver — is it sane?
Only as a last resort. To present a *directory* (not a block image) as MSC you must still
speak **SCSI block semantics** to the host: the host issues READ/WRITE with LBA+length, so
you must implement a full SBC/SPC command set (§6) plus the BBB transport, and map LBA→file
offsets yourself (which is exactly what a filesystem does). In other words you'd be
re-implementing a filesystem *and* a storage target. The loop+image approach gets you the
same effect with none of that risk. **Not recommended.**

---

## 6. USB Mass Storage protocol details (what a minimal device must answer)

Primary evidence: the v6.6 `f_mass_storage` implementation (opened above) — it is the
reference MSC target Linux ships.

### 6.1 Transport: Bulk-Only Transport (BOT/BBB)
- MSC over bulk pipes uses **Bulk-Only Transport**: a 31-byte **Command Block Wrapper (CBW)**
  from host→device, data phase, then a 13-byte **Command Status Wrapper (CSW)** device→host.
- `f_mass_storage` handles the BBB class requests: **`US_BULK_RESET_REQUEST`** (reset the
  pipe) and **`US_BULK_GET_MAX_LUN`** (report max LUN) — see the `fsg_..._setup`/control
  handling in f_mass_storage.c. The USB-IF publishes the MSC specs (incl. the BOT/UFI
  documents) in its [document library](https://www.usb.org/documents); the kernel source
  itself cites the UFI spec (`usbmass-ufi10.pdf`) for `READ FORMAT CAPACITIES`.
- `f_mass_storage` "always uses SCSI protocol with bulk only transport mode and 16 KiB
  buffers" ([mass-storage doc](https://docs.kernel.org/usb/mass-storage.html)).

### 6.2 SCSI subset a minimal MSC device must answer
From the `f_mass_storage` command dispatch (the `switch` over opcodes) — the set Linux
implements, which is the de-facto minimum for a working device:
- **Always:** `INQUIRY`, `TEST UNIT READY`, `REQUEST SENSE`, `MODE SENSE(6)`,
  `READ CAPACITY(10)`, `READ(10)`, `WRITE(10)`, `SYNCHRONIZE CACHE`, `START STOP UNIT`,
  `PREVENT ALLOW MEDIUM REMOVAL`.
- **Also implemented by f_mass_storage:** `MODE SELECT(6/10)`, `READ(6/12/16)`,
  `WRITE(6/12/16)`, `READ HEADER`, `READ TOC`, `READ FORMAT CAPACITIES`, `VERIFY`,
  `FORMAT UNIT`, `SEND DIAGNOSTIC`.
- Sense data: fixed-format sense keys/ASC/ASCQ defined in
  [storage_common.h](https://raw.githubusercontent.com/torvalds/linux/v6.6/drivers/usb/gadget/function/storage_common.h)
  (`SS_NO_SENSE`, `SS_INVALID_COMMAND`, `SS_MEDIUM_NOT_PRESENT`, `SS_WRITE_PROTECTED`, …).
- A real host (Windows/Linux) primarily exercises: INQUIRY → TEST UNIT READY → REQUEST SENSE
  (on error) → MODE SENSE(6) → READ CAPACITY(10) → READ(10)/WRITE(10) → SYNCHRONIZE CACHE →
  START STOP/eject. Implementing that subset + REQUEST SENSE is enough to mount.

### 6.3 UAS / UASP — which transport, and when
- **`f_mass_storage` is BOT/BBB only** — no UAS. It is the simple, battle-tested choice and
  the right default for "a folder as a disk".
- **UAS *is* available on the gadget side via `f_tcm`** (`CONFIG_USB_F_TCM` /
  `CONFIG_USB_CONFIGFS_F_TCM`): `f_tcm.c` implements **both** BOT (interface alt 0) and UAS
  (alt 1), backed by the LIO `target_core_mod` fabric (`usb_gadget`). So a UASP mass-storage
  gadget is possible — but it drags in the whole LIO target stack (backstores, portal groups,
  `targetcli`-style configfs under `/sys/kernel/config/target/`), which is far heavier than
  `f_mass_storage` and is almost certainly **not** in the vendor kernel fragment either
  (see §2.1 / §13). [f_tcm.c](https://raw.githubusercontent.com/torvalds/linux/v6.6/drivers/usb/gadget/function/f_tcm.c);
  [gadget Kconfig](https://raw.githubusercontent.com/torvalds/linux/v6.6/drivers/usb/gadget/Kconfig)
  (`USB_CONFIGFS_F_TCM`: "Two USB protocols … BBB or BOT … and UAS … BOT is advertised on
  alternative interface 0 … UAS is on alternative interface 1").
- **Recommendation:** default to `f_mass_storage` (BOT/BBB). Offer `f_tcm`/UASP only if the
  operator specifically wants UASP performance or runtime LUN remapping, after confirming
  (a) the kernel has `CONFIG_USB_F_TCM`+`CONFIG_TARGET_CORE` and (b) the target hosts' UASP
  drivers behave (Linux `uas`; Windows `uaspstor.sys` — verify, historically finicky).
  There is no standalone `f_uas`; UAS lives inside `f_tcm`.

---

## 7. HID gadget (`f_hid`)

Source: [f_hid.c](https://raw.githubusercontent.com/torvalds/linux/v6.6/drivers/usb/gadget/function/f_hid.c),
[HID gadget doc](https://docs.kernel.org/usb/gadget_hid.html),
[include/linux/hid.h](https://raw.githubusercontent.com/torvalds/linux/v6.6/include/linux/hid.h).

### 7.1 configfs attributes and the char device
- Function dir: `functions/hid.<inst>` (registered name `hid`).
- Attributes: **`subclass`** (bInterfaceSubClass), **`protocol`** (bInterfaceProtocol),
  **`no_out_endpoint`** (0/1), **`report_length`**, **`report_desc`** (binary descriptor,
  up to `PAGE_SIZE`), **`dev`** (RO, `"major:minor"`).
- Char device **`/dev/hidgN`**: `write()` sends an **IN report** (gadget→host); `read()`
  receives an **OUT report** (host→gadget). OUT reports arrive either on the **interrupt OUT
  endpoint** (when `no_out_endpoint=0`) or via **SET_REPORT control transfers**
  (when `no_out_endpoint=1`) — see `use_out_ep` / `hidg_setup`/`hidg_setup_complete` in
  f_hid.c.
- `protocol` defaults to **`HID_REPORT_PROTOCOL` (=1)**; **`HID_BOOT_PROTOCOL` = 0**
  (hid.h). `SET_PROTOCOL` (boot↔report switch) is only accepted when
  `bInterfaceSubClass == USB_INTERFACE_SUBCLASS_BOOT` (f_hid.c `hidg_setup`).
- `idle` defaults to 1; `report_length` must match the descriptor's report size.

### 7.2 Report descriptors to use
**(a) Standard 102-key boot keyboard** — boot-protocol report is 8 bytes:
`[modifier byte][0x00 reserved][6 × keycodes]`. Modifier byte bits: Lctrl/Rctrl/Lshift/
Rshift/Lalt/Ralt/Lgui/Rgui (bits 0–7). Keycodes are HID Keyboard usage IDs (page 0x07).
Descriptor: Usage Page (Generic Desktop 0x01) → Keyboard (0x06); report ID optional;
8-bit modifier bitmap (Usage Page 0x07, Usage Minimum 0xE0 "LeftControl" … Maximum 0xE7
"RightGUI"); a 6-element array of 8-bit keycodes (Usage Page 0x07, Usage Min 0x00, Max
0xFF); plus an **Output** register for LEDs (Usage Page 0x08 LED, 5 bits: NumLock,
CapsLock, ScrollLock, Compose, Kana) and optional Feature reports for consumer controls.
Set `subclass=1` (boot), `protocol=1` (keyboard) so the host treats it as a boot keyboard
and the LED output report works.
**(b) Relative mouse** — report: `[buttons byte][X int8][Y int8][wheel int8]`, X/Y/wheel in
±127. Descriptor: Generic Desktop → Mouse (0x02); buttons (3+ bits), X/Y relative 8-bit
(logical −127..127), wheel. `subclass=1` (boot) or `0`, `protocol=2` (mouse). An **absolute
pointer** variant uses Usage (Generic Desktop) → Pointer with absolute X/Y (logical
0..32767) instead of relative — useful for touchscreen-style demos; offered as an option.
**(c) "Registers but idle"** — attach the function, enumerate, and **send nothing**: do not
write any report to `/dev/hidgN`. The host sees a keyboard/mouse and loads `usbhid`; with no
IN reports it is inert. **No phantom input** as long as you never write a report and, on
stop/detach, you ensure no key is left down (§10). The `idle` rate and `protocol` only
affect behavior *if* reports are sent.

### 7.3 Keyboard LED output report (round-trip)
The host sends a 1-byte LED output report (bit0 NumLock, bit1 CapsLock, bit2 ScrollLock,
bit3 Compose, bit4 Kana) via SET_REPORT or the OUT endpoint. `f_hid` surfaces it on
`read(/dev/hidgN)` (when `no_out_endpoint=0`) or via the SET_REPORT path. The HID gadget
test in the kernel doc demonstrates receiving it ("recv report:2" = CapsLock). For the
mirror feature this is the input that drives §9's LED round-trip.

---

## 8. HID usages for a 102-key layout

- **Usage pages** (from [hid.h](https://raw.githubusercontent.com/torvalds/linux/v6.6/include/linux/hid.h)):
  - **0x07 Keyboard** (`HID_UP_KEYBOARD 0x00070000`) — the alphanumeric/keypad keys. The
    102-key "AT" layout maps to Keyboard-page usages 0x04–0xE7 (ErrorRollOver…Reserved) plus
    0xE0–0xE7 modifiers. Standard scancode→HID-usage maps are well established (USB HID
    Usage Tables, keyboard page).
  - **0x0C Consumer** (`HID_UP_CONSUMER 0x000c0000`) — media/system keys on modern keyboards:
    e.g. **Volume Up 0x00E9**, **Volume Down 0x00EA** (`HID_CP_VOLUMEUP/VOLUMEDOWN`),
    Play/Pause, Stop, Next, Prev, Mute, brightness, launch buttons
    (`HID_CP_APPLICATIONLAUNCHBUTTONS 0x000c0180`). A "102-key" keyboard's extra media keys
    live on this page, in a **separate Collection** from the keyboard page.
  - **0x01 Generic Desktop** (`HID_UP_GENDESK`) — Pointer/Mouse/Keyboard application
    collections (`HID_GD_KEYBOARD 0x00010006`, `HID_GD_MOUSE 0x00010002`).
- **Boot-protocol constraint:** the *boot* keyboard report carries **only** the 8-byte
  modifier+6-keycode report (page 0x07 usages). Consumer/media keys are **report-protocol
  only** — they require the full report descriptor and report protocol, not boot protocol.
  So a 102-key keyboard with media keys must be described with a proper report descriptor
  (which `f_hid`'s `report_desc` provides) and will use report protocol for the media keys;
  the base typing still works under boot protocol if the host falls back.
- Canonical usage tables: USB-IF **HID Usage Tables** (the document library lists e.g.
  "HID Usage Tables 1.7", `hut1_7.pdf` — [usb.org/documents](https://www.usb.org/documents));
  the HID class spec and usage tables are linked from the
  [HID developer page](https://www.usb.org/developers/hidpage/) referenced by the kernel
  HID-gadget doc.

---

## 9. Mirroring R1's own input devices

### 9.1 Reading the source devices (evdev)
- Each input device is `/dev/input/eventN`; enumerate via **`/proc/bus/input/devices`**
  (name, phys, uniq, handlers) or by iterating `/dev/input/event*` and querying
  **`EVIOCGNAME`/`EVIOCGID`** ioctls. Capabilities are also in sysfs:
  `/sys/class/input/eventN/device/capabilities/{key,rel,abs,led,…}` and `properties`.
  [event-codes doc](https://docs.kernel.org/input/event-codes.html),
  [include/uapi/linux/input.h](https://raw.githubusercontent.com/torvalds/linux/v6.6/include/uapi/linux/input.h).
- Read `struct input_event { timeval; __u16 type; __u16 code; __s32 value; }` and translate:
  `EV_KEY` (key press/release), `EV_REL` (REL_X/REL_Y wheel), `EV_MSC` (MSC_SCAN),
  `EV_LED` (LED state), `EV_SYN` (frame). Map Linux keycodes → HID keyboard usages for the
  gadget (the reverse of what `hid-input` does on the host side).
- **Selecting devices:** match by name/phys/uniq (from `/proc/bus/input/devices` or
  `EVIOCGNAME`/`EVIOCGUNIQ`); let `/srv/usbdevice.json` pin a source by these identifiers.
  Use `EVIOCGRAB` if you need exclusive access to a source while mirroring.

### 9.2 LED state round-trip
- **Reading** current LED state of a source: **`EVIOCGLED`** exists (input.h) — but note
  there is **no `EVIOCSLED`** (you cannot *set* a physical device's LEDs via evdev).
- **Setting** LEDs on a physical source keyboard: use **hidraw** —
  [hidraw doc](https://docs.kernel.org/hid/hidraw.html): `HIDIOCSOUTPUT` / `HIDIOCGOUTPUT`
  ioctls and `write()` (which sends on the interrupt OUT endpoint if present, else a
  SET_REPORT). Send the 1-byte LED report to the source's `/dev/hidrawN`.
- Round-trip design: host → virtual keyboard LED report (read from `/dev/hidgN`) → translate
  → `HIDIOCSOUTPUT`/write to the physical source's hidraw. Reverse direction (physical
  keyboard's own LED state) can be read via `EVIOCGLED` on the source if needed.
- If the source is a **uinput virtual** device, LED state is set by writing `EV_LED` events
  to it (uinput supports `UI_SET_LEDBIT`); there's no hidraw there, so round-trip is
  evdev-event based.

### 9.3 uinput (for injecting into R1's input stack, if needed)
- [uinput doc](https://docs.kernel.org/input/uinput.html) +
  [uinput.h](https://raw.githubusercontent.com/torvalds/linux/v6.6/include/uapi/linux/uinput.h):
  open `/dev/uinput`, `UI_SET_EVBIT/UI_SET_KEYBIT/UI_SET_RELBIT/UI_SET_LEDBIT/…`,
  `UI_DEV_SETUP`/`UI_DEV_CREATE`, then write `input_event`s; `UI_DEV_DESTROY` to remove.
  Useful if a personality must appear as a *local* input device on R1 (not required for the
  USB-gadget personalities, but the natural tool for "mirror into R1's own stack").

### 9.4 Event rate, aggregation, disappearance
- **Rate/limiting:** coalesce bursts; the gadget's interrupt IN endpoint paces reports. For
  mirroring, throttle to the source's natural rate and drop redundant repeats; never queue
  unbounded (a stuck key would latch).
- **Multi-device aggregation:** several sources → one virtual keyboard/mouse; merge by
  keeping per-source state and emitting combined reports (e.g. OR the modifier/key bitmap).
- **Source disappearance:** watch `/dev/input` (inotify) or poll `EVIOCGNAME`; on removal,
  stop mirroring that source, **release all keys/buttons it held** (send the all-zero report),
  and log. Never leave a latched key.

---

## 10. Scripting / pre-recorded events

### 10.1 Format (design)
A small JSON document per "script": `{ "name", "loop": bool, "events": [ { "t_ms", "type",
… } ] }` where `type` ∈ `key_down|key_up|mouse_move|mouse_button|mouse_wheel|delay`.
Timestamps are **relative ms** from script start (deterministic playback); dwell = time
between `key_down` and the matching `key_up`. Keep it flat and schema-validated (see
§11). Pre-recorded = captured from a real source (§9) into this format; scripted = hand- or
tool-generated. Playback is a state machine that emits HID reports at the right times.

### 10.2 Slow-circle mouse math (±127 relative reports)
- A relative mouse report carries signed 8-bit X/Y (±127). To trace a circle of radius *R*
  pixels at *N* steps: precompute points `P(i) = (cx + R·cos θi, cy + R·sin θi)`,
  `θi = 2πi/N`; each report's delta = `P(i+1) − P(i)`, **clamped to ±127** (if a single step
  exceeds 127, subdivide into multiple reports). Emit one report per step at a fixed rate
  (e.g. 100 Hz) so the circle is slow and smooth.
- **Host acceleration caveat:** Windows "Enhance pointer precision" and similar apply
  *acceleration* to raw mouse deltas, so on-screen motion is non-linear in the deltas you
  send; a geometric circle on screen requires either disabling acceleration on the target
  host or calibrating the delta→pixel map empirically. (Design note; verify per target OS —
  not a kernel fact.)
- Provide both a **relative** circle (default demo) and an **absolute** pointer option
  (§7.2c) for hosts where relative+acceleration is undesirable.

### 10.3 Guaranteeing "no phantom keystrokes"
- On **stop / script end / detach / source loss**: emit an **all-released** report —
  modifier byte `0x00`, all six keycode slots `0x00` — and for mouse, buttons `0x00`,
  X/Y/wheel `0`. Do this explicitly, not just by closing the fd.
- On gadget **unbind** (`echo "" > UDC`) the host sees a disconnect; any keys the host
  thought were down are cleared by the host on device removal, but still send the
  all-released report *before* unbinding so a fast re-plug doesn't inherit a stuck key.
- Never write a `key_down` without a matching `key_up` in the same script state machine;
  track a "currently down" set and flush it on every stop path.

---

## 11. Runtime config + service design

### 11.1 `/srv/usbdevice.json` schema (proposal)
```jsonc
{
  "version": 1,
  "ports": {
    "USBC0": { "personality": "mass_storage", "enabled": true,
               "mass_storage": { "backing": "/srv/usbstorage.img", "ro": false,
                                 "removable": true, "cdrom": false, "lun": 0 } },
    "USBC1": { "personality": "hid_mouse", "enabled": true,
               "hid_mouse": { "mode": "circle", "radius_px": 200, "rate_hz": 100,
                              "source": "simulated" } },
    "USBC3": { "personality": "hid_keyboard", "enabled": true,
               "hid_keyboard": { "source": "idle" } }
  },
  "forbidden_ports": ["USBC2"]
}
```
- Per-port `personality` ∈ `mass_storage | hid_mouse | hid_keyboard | disabled`;
  per-function option blocks; `source` ∈ `simulated | recorded | mirror` for mouse/keyboard;
  `forbidden_ports` is a hard interlock (§11.4).
- Defaults exactly the operator's three (A=MSC, B=mouse-circle, C=keyboard-idle).

### 11.2 Validation, hot-reload, failure behaviour
- **Validate** the whole JSON (schema + semantic: known ports, allowed personalities,
  backing file exists/writable, source device present) **before** applying anything.
- **Hot-reload:** watch `/srv/usbdevice.json` with **inotify** (and/or accept `SIGUSR1`);
  on change, re-validate, then apply.
- **Never half-configured:** apply atomically per port — for a change, `echo "" > UDC`
  (unbind), re-link functions, `echo <udc> > UDC` (rebind). If any step fails, roll back to
  the last-known-good config and log; never leave a port with a partially-built gadget.
- **Failure behaviour:** a bad config must not take down a working port; keep the previous
  good state active and report the error.

### 11.3 Service + logging
- One **systemd** unit (e.g. `usb-gadget.service`) running a small daemon (Python or C)
  that owns configfs, the UDC binds, the event sources, and the reload loop. `After=`,
  `RequiresMountsFor=/srv`, `WantedBy=multi-user.target`.
- Log to **journald** (stderr), not ad-hoc files; one line per state change (port, action,
  result, errno).

### 11.4 Safety interlocks
- **Refuse to touch USBC2** (the DP display port) — hard-coded `forbidden_ports`; also
  refuse any personality that would reconfigure `usbc_phy2`/DP alt-mode.
- **Refuse conflicting personalities** on one port (one personality per port; one gadget per
  UDC).
- **Refuse** a mass-storage backing path that is not a regular file/block device, or a
  mirror source that doesn't exist.
- Never auto-apply a config that would change **role** (host↔device) beyond what the
  operator explicitly set; role changes are a separate, gated action (§4, §12).

---

## 12. Risk register

| # | Risk | Why it matters | Detect | Back out |
|---|------|----------------|--------|----------|
| R1 | **PD controller confused / broken** (lead is fixing rts5453 area) | The two Type-C sockets' role + power negotiation depends on RT5453H; a broken PD driver means role swaps fail or hang | `dmesg \| grep -i rts5453`, `ls /sys/class/typec/`, `cat …/data_role power_role` | Keep ports in their current role; don't force role swaps on Type-C until PD is fixed; Type-A path (§4.3) is independent of PD |
| R2 | **Power role / VBUS**: R1's Type-C ports are `power_role=source` today (DT + UEFI); a *device* personality wants to be a **sink** | Two sources on a Type-C link won't attach (no VBUS contract); forcing device mode without a power-role swap can leave VBUS in the wrong direction or never enumerate | `cat /sys/class/typec/port*/power_role`, measure VBUS | Require an explicit power-role swap (or PD renegotiation) before device mode on Type-C; until then prefer the Type-A port for device demos. **This is the genuinely important detail** — a desktop's Type-C ports supply power; R1 becoming a peripheral means it must accept power from the PC |
| R3 | **DP alt-mode mux / USBC2** | USBC2 feeds the live monitor (DPTX `dp@141b0000`); reconfiguring its PHY/mux could kill the display | `ls /sys/class/drm/`, confirm the monitor stays up | Hard interlock: never configure USBC2 (`forbidden_ports`); don't touch `usbc_phy2` |
| R4 | **gadget + xHCI on the same controller** | DRD controller runs *either* host (xHCI root hub) *or* device (UDC), not both; flipping removes the root hub (e.g. `usb10`) and its devices | `ls /sys/class/udc/` vs `lsusb`/`ls /sys/bus/usb/devices/` | Flip back (`echo host > …/role` or DT); accept that a device-mode port can't host simultaneously |
| R5 | **Windows composite/driver binding** | MSC+HID composite may bind `usbstor`+`usbhid`; some hosts need specific VID/PID or OS descriptors to pick the right drivers | Test on a Windows host; check Device Manager | Use single-function configs per port (avoids composite binding quirks); add MS OS 2.0 descriptors if needed |
| R6 | **Vendor `cdnsp-sky1` fork diverges from upstream cdns3** | Role-switch/`allow_userspace_control`/gadget path may differ or be broken; DT compatibles differ (`cdns,usbssp`) | Mirror vendor source (§3.2); test role flip on the board | If the fork lacks the userspace role knob, fall back to DT `dr_mode` + reboot, or patch the driver |
| R7 | **`f_mass_storage` absent from the shipped kernel** | Port A (the default personality!) may not work at all | §13 config checks | Kernel rebuild with the symbol, or FunctionFS/custom function (§5.4) — board-side decision |
| R8 | **Type-A VBUS direction** | If USBC3's receptacle sources VBUS, a A-to-A cable to a PC ties two sources together | Meter the port; check schematic/board config | Don't enable device mode on USBC3 until VBUS direction is confirmed safe; disable the port's VBUS FET if possible |
| R9 | **Board unbootable / USB dead from a bad DT or driver change** | `dr_mode`/role changes are boot-time; a wrong DT could leave no USB | Keep a known-good DTB + recovery path (lead owns board access) | Revert DTB; the lead recovers the board (it is mid-recovery now) |
| R10 | **Stuck key / latched mouse button** | A phantom input is the exact failure the operator wants to avoid | Watch `/dev/hidgN` state; test detach/attach cycles | Always send all-released on stop/detach (§10.3); flush the "currently down" set |

---

## 13. How to determine the kernel config on this board (no `/proc/config.gz`, no `/boot/config-*`)

The lead confirmed `zcat /proc/config.gz` and `/boot/config-*` are absent. Use these
instead (run on the board; the lead will execute and paste back):

1. **Is the gadget core + a UDC present?**
   `ls /sys/class/udc/` — non-empty means `CONFIG_USB_GADGET` is on **and** a UDC driver
   (cdnsp/cdns3) registered. Empty/missing → gadget core off or no UDC bound.
2. **Is configfs gadget available?**
   `mount | grep configfs` (mount if needed: `mount -t configfs none /sys/kernel/config`),
   then `ls /sys/kernel/config/usb_gadget/` — present means `CONFIG_USB_CONFIGFS` (+
   `CONFIGFS_FS`) is on and the subsystem registered.
3. **Which function/UDC/input/storage modules exist as loadable objects?**
   `find /lib/modules/$(uname -r) -name '*.ko*' | grep -iE 'mass|hid|composite|configfs|cdns|udc|gadget|loop|uinput|hidraw'`
4. **Which are built into the kernel?**
   `grep -iE 'mass_storage|f_hid|libcomposite|configfs|cdns|udc|loop|uinput|hidraw' /lib/modules/$(uname -r)/modules.builtin`
   and the same against `modules.builtin.modinfo`. (Built-in code has no `.ko`; it shows here.)
5. **What's loaded right now?** `lsmod | grep -iE '…'`; loaded modules also appear under
   `/sys/module/`.
6. **Specific symbols** (map to what's actually on this board):
   - Gadget core / composite / configfs: `CONFIG_USB_GADGET`, `CONFIG_USB_LIBCOMPOSITE`,
     `CONFIG_USB_CONFIGFS`.
   - UDC: on this board the vendor symbols are **`CONFIG_USB_CDNSP_SKY1` /
     `CONFIG_USB_CDNSP_GADGET`** (upstream equivalents `CONFIG_USB_CDNS3` /
     `CONFIG_USB_CDNS3_GADGET`). Check via `ls /sys/bus/platform/drivers/ | grep -i cdns`,
     `ls /sys/class/udc/`, `dmesg | grep -i cdns`.
   - Mass storage function: **`CONFIG_USB_F_MASS_STORAGE`** and the configfs selector
     **`CONFIG_USB_CONFIGFS_MASS_STORAGE`** (note: *no* `_F_`), legacy
     **`CONFIG_USB_MASS_STORAGE`** (`g_mass_storage`).
   - HID function: **`CONFIG_USB_F_HID`** / **`CONFIG_USB_CONFIGFS_F_HID`** (vendor fragment
     already shows `CONFIG_USB_CONFIGFS_F_HID=y`), legacy `CONFIG_USB_G_HID`.
   - Input: **`CONFIG_INPUT_UINPUT`** (vendor `=y`), `CONFIG_INPUT_EVDEV`, `CONFIG_HID`,
     `CONFIG_HIDRAW`.
   - Loop backing: **`CONFIG_BLK_DEV_LOOP`** (not in the vendor fragment — verify; `losetup -f`
     working implies it).
   - Type-C/PD: `CONFIG_TYPEC`, `CONFIG_TYPEC_RTS5453`, `CONFIG_TYPEC_TCPM`,
     `CONFIG_TYPEC_DP_ALTMODE`.
7. **`modprobe --showconfig` does not exist.** `modprobe` manages module loading and reads
   *modprobe's own* config (`-c/--config`); it does **not** print the kernel's `CONFIG_*`
   build settings. There is no modprobe flag that dumps the kernel config. Use items 1–6.
8. **The headers package DOES ship the config on this board (confirmed):**
   `/usr/src/linux-headers-6.6.10-cix-build-generic/.config` (244887 bytes). Read it directly:
   `grep -E 'CDNS|CONFIGFS|F_MASS|F_HID|UINPUT|LOOP|EXFAT|FAT' /usr/src/linux-headers-$(uname -r)/.config`.
   Treat as *probably* the running config — see the open `ff`/`loopback` discrepancy in the
   measured-facts section.
9. **Read the live device tree** (for `dr_mode`, `usb-role-switch`, compatibles):
   `dtc -I fs -O dts /sys/firmware/devicetree/base > /tmp/live.dts` (if `dtc` is present),
   else inspect `/sys/firmware/devicetree/base/...` nodes directly. This resolves the
   USBC3 controller-node question (§0) and shows each socket's `dr_mode`.
10. **Role-switch / typec live state:** `ls /sys/class/usb_role/`,
    `ls /sys/class/typec/`, `cat /sys/class/typec/port*/{data_role,power_role,port_type}`.

---

## Citation index (all opened this session)

Kernel docs: [usb index](https://docs.kernel.org/usb/index.html) ·
[configfs gadget](https://docs.kernel.org/usb/gadget_configfs.html) ·
[HID gadget](https://docs.kernel.org/usb/gadget_hid.html) ·
[mass storage](https://docs.kernel.org/usb/mass-storage.html) ·
[raw-gadget](https://docs.kernel.org/usb/raw-gadget.html) ·
[event codes](https://docs.kernel.org/input/event-codes.html) ·
[uinput](https://docs.kernel.org/input/uinput.html) ·
[hidraw](https://docs.kernel.org/hid/hidraw.html)

v6.6 source (raw.githubusercontent.com/torvalds/linux/v6.6/):
`drivers/usb/gadget/configfs.c` · `drivers/usb/gadget/Kconfig` ·
`drivers/usb/gadget/legacy/Kconfig` · `drivers/usb/gadget/udc/core.c` ·
`drivers/usb/gadget/function/f_mass_storage.c` · `…/f_mass_storage.h` · `…/storage_common.h` ·
`…/f_hid.c` · `include/linux/usb/role.h` · `drivers/usb/roles/class.c` ·
`drivers/usb/cdns3/Kconfig` · `drivers/usb/cdns3/core.c` ·
`Documentation/ABI/testing/sysfs-class-typec` · `include/uapi/linux/input.h` ·
`include/uapi/linux/uinput.h` · `include/linux/hid.h` · `include/linux/usb/g_hid.h` ·
`include/uapi/linux/usb/ch9.h` · `include/linux/usb.h` ·
function-dir listing via `api.github.com/repos/torvalds/linux/contents/drivers/usb/gadget/function?ref=v6.6`

USB-IF: [document library](https://www.usb.org/documents) (HID Usage Tables, MSC specs).
Vendor CIX tree: [github.com/cixtech/cix-linux-main](https://github.com/cixtech/cix-linux-main)
(patch repo; full source lives on the board at `/root/src/linux-cix-6.6`).

Repo-local: the `reference/vendor-kernel/*` and `reference/q3-research/…/LinuxAcpiConfig.h`
paths listed at the top.
