# CIX (Sky1) USB capability — reverse-engineering notes

Cycle-9 deliverable (TASK A + TASK B). Repo-only analysis; **no board access this
cycle** (R1 powered off for the V100 lane swap), so there are **no new `[MEASURED]`
items** — everything below is `[SOURCE]` (a file in this repo, cited) or
`[UNVERIFIED]` (inference). Evidence classes: `[MEASURED]` observed on hardware,
`[SOURCE]` file:line in repo, `[AGENT-CLAIM]` an agent assertion not checked here,
`[UNVERIFIED]` inference not confirmed against source/hardware.

Primary sources:
- `dtb/sky1-msr1.dts` (master) and `dtb/factory/sky1-evb.dts` (factory) — parsed with
  `tools/dtb-delta.py` + `tools/fdt-read.py`.
- `reference/kernel-config-6.6.10-cix-build-generic` (8879-line resolved .config).
- `reference/vendor-kernel/arch_arm64_configs_cix.config` (496-line vendor fragment).
- `reference/armbian-cix/*.patch` (CIX USB/PHY/Type-C patches for 6.18 and 7.3).
- `ref/dtbs/all_dtbs_dump.txt` (decompiled text of all 26 vendor `ref/dtbs/*.DTB`).

`reference/`, `ref/`, `docs/` are gitignored, so the `grep`/`glob` tools give false
negatives there; everything below was found with explicit-path `Select-String`/read.

---

## TASK A — USB controller inventory

### A.1 Topology

Both `dtb/sky1-msr1.dts` and `dtb/factory/sky1-evb.dts` carry an **identical** USB
controller set: **10 `usb-controller@…` nodes**, all children of `/soc@0`, which is
`compatible = "simple-bus"` `[SOURCE dtb/sky1-msr1.dts:20]`. They are therefore
**SoC platform devices**, not PCIe endpoints (see B.4). Each of the 6 USB3
controllers sits inside a `cix,sky1-usbssp` wrapper (`usb@NNNNNNN`); the 4 USB2
controllers are bare `usb-controller@…`.

### A.2 Controller table

| node | reg base | `maximum-speed` | `dr_mode` | `usb-role-switch` | USB3 phy (`phy-names`) |
|---|---|---|---|---|---|
| `usb-controller@9010000` | `0x09010000` | `super-speed-plus` | `otg` | yes | `cdnsp,usb3-phy` → `usb-phy@9030000/usb-port` |
| `usb-controller@9080000` | `0x09080000` | `super-speed-plus` | `otg` | yes | `cdnsp,usb3-phy` → `usb-phy@90a0000/usb-port` |
| `usb-controller@90f0000` | `0x090f0000` | `super-speed-plus` | `otg` | yes | `cdnsp,usb3-phy` → `usb-phy@9110000/usb-port` |
| `usb-controller@9160000` | `0x09160000` | `super-speed-plus` | `otg` | yes | `cdnsp,usb3-phy` → `usb-phy@9180000/usb-port` |
| `usb-controller@91d0000` | `0x091d0000` | `super-speed-plus` | `host` | no | `cdnsp,usb3-phy` → `usb-phy@9210000/usb-port@0` |
| `usb-controller@91e0000` | `0x091e0000` | `super-speed-plus` | `host` | no | `cdnsp,usb3-phy` → `usb-phy@9210000/usb-port@1` |
| `usb-controller@9260000` | `0x09260000` | `high-speed` | `host` | no | — (USB2 only, no `phys`) |
| `usb-controller@9290000` | `0x09290000` | `high-speed` | `host` | no | — |
| `usb-controller@92c0000` | `0x092c0000` | `high-speed` | `host` | no | — |
| `usb-controller@92f0000` | `0x092f0000` | `high-speed` | `host` | no | — |

All 10 are `compatible = "cdns,usbssp"` (Cadence). `[SOURCE dtb/sky1-msr1.dts` and
`dtb/factory/sky1-evb.dts`; confirmed at binary level by `tools/fdt-read.py` on
`ref/dtbs/SKY1-EVB.DTB`, which also shows `reg-names = otg dev xhci`,
`interrupt-names = host peripheral otg wakeup`, `usb-role-switch = <boolean>` on the
otg nodes.]

`usb-role-switch` is a **boolean** property (no `=`). Note: `tools/dtb-delta.py`'s
`parse()` only records `name = value` pairs, so it renders booleans as `-`; trust the
raw DT / `fdt-read.py`, not `dtb-delta.py`, for boolean props. `[SOURCE
tools/dtb-delta.py parse(); fdt-read.py]`

### A.3 Advertised speed per controller

- **6 × `super-speed-plus`** = USB 3.1 Gen 2 = **10 Gbit/s** `[SOURCE maximum-speed
  value; USB-IF naming]`. These are the 4 otg + 2 host controllers above.
- **4 × `high-speed`** = USB 2.0 = **480 Mbit/s**. The 4 bare controllers above.
- **0 × plain `super-speed`** (5 Gbit/s) anywhere.

Cross-check across all 26 vendor DTBs (`ref/dtbs/all_dtbs_dump.txt`): **156 ×
`super-speed-plus`, 104 × `high-speed`, 0 × `super-speed`** = 26 × (6 + 4). `[SOURCE]`

### A.4 Gadget vs host capability

The driver supports **both** directions, and role-switching is enabled:
- `CONFIG_USB_CDNSP_GADGET=y`, `CONFIG_USB_CDNSP_HOST=y`, `CONFIG_USB_ROLE_SWITCH=y`
  `[SOURCE reference/vendor-kernel/arch_arm64_configs_cix.config:203,204;
  reference/kernel-config-6.6.10-cix-build-generic:6332,6333,6610]`.
- Per-controller direction is set by DT `dr_mode`: the **4 `otg`** controllers are
  host **and** device (role-switchable); the **6 `host`** controllers are host-only.

So: 4 ports can act as a USB device (gadget/UDC) *or* host; 6 ports are host-only.

### A.5 Physical socket mapping — UNKNOWN from the repo

The DT does **not** map any `usb-controller@…` to a physical socket/connector. There
are 4 Type-C connector nodes (`usbc_con0..3`) behind two **TMC RTS5453** USB-C/DP
alt-mode chips on `i2c@04020000`/`i2c@04080000` (`rts5453@30`, `rts5453@31`)
`[SOURCE dtb/sky1-msr1.dts]`, but they are **not graph-linked** (`port/endpoint`
`remote-endpoint`) to specific `usb-controller` nodes. Which controller feeds which
physical socket is a **board/schematic fact not present in the device tree** →
`[UNVERIFIED]`; do not guess a mapping.

---

## TASK B — "10 Gbps USB4?" — what the source actually says

### B.1 Is there a USB4 / Thunderbolt driver? — **No.**

- **Resolved kernel config** `reference/kernel-config-6.6.10-cix-build-generic`:
  `# CONFIG_USB4 is not set` (line **8156**); **no** `CONFIG_THUNDERBOLT*` / `TB_*`
  symbol anywhere. `[SOURCE]`
- **Vendor fragment** `reference/vendor-kernel/arch_arm64_configs_cix.config`: no
  `USB4`, no `THUNDERBOLT`. `[SOURCE]`
- **Kernel mirror** `reference/vendor-kernel/` is a curated **18-file subset** (not a
  full tree): it contains `drivers/usb/typec/rts5453.c`,
  `drivers/phy/cix/phy-cix-usbdp.c/.h` — **no** `drivers/usb/` tree, no thunderbolt,
  no usb4. `[SOURCE]` Mirror-completeness caveat: because this is a subset, absence
  *here* alone is weak — but the resolved 6.6.10 .config is authoritative for what is
  **built**, and it has no USB4/TB.
- **Armbian patches** `reference/armbian-cix/cix-{6.18,7.3}-00{24,25}-*`: add the CIX
  **phy** (`phy-cix-{pcie,usb2,usb3,usbdp}`) and the **usb-cdns3 (cdnsp)** driver —
  i.e. USB3, not USB4. `[SOURCE]`
- **Device trees**: **no** usb4/thunderbolt/tcpm/usb-c-connector/displayport-altmode
  *device node* in any of the 26 DTBs or either repo `.dts`. The only "usb4" strings
  are the alias `usb4 = "/soc@0/usb@91c0300"` and `pinctrl_usb4_grp` (a pin group for
  the `usb@91c0300` controller, which is a `cdns,usbssp` node, not a USB4 host).
  `[SOURCE ref/dtbs/all_dtbs_dump.txt; tools/fdt-read.py]`

**What the USB stack actually is** (per configs + patches): Cadence **CDNS3/CDNSP**
(gadget + host, Sky1 variant), **xHCI** (`CONFIG_USB_XHCI_HCD=y`/`_PCI=m`/`_PLATFORM=y`),
Type-C framework + **RTS5453** / CS32G053 + DP alt-mode (fragment `=m`), USB gadget
configfs functions, UAS, serial, net. **No USB4, no Thunderbolt, no DWC3-on-this-board**
(see B.2 for the DWC3 nuance).

> "Minisforum supposedly has a USB4 driver for it": **not reflected anywhere** in this
> vendor kernel, config, DT, or patch set. Nothing in the repo supports a USB4 driver.
> `[SOURCE negative]`

### B.2 Cadence Kconfig gating — gadget and/or host?

| symbol | 6.6.10 resolved config | vendor fragment |
|---|---|---|
| `USB_CDNS_SUPPORT` | `=y` (6325) | `=y` (200) |
| `USB_CDNS_HOST` | `=y` (6326) | — |
| `USB_CDNS3` | `=m` (6327) | — |
| `USB_CDNSP` | `=y` (6328) | `=y` (201) |
| `USB_CDNS3_GADGET` | `=y` (6329) | — |
| `USB_CDNS3_HOST` | `=y` (6330) | — |
| `USB_CDNSP_GADGET` | `=y` (6332) | `=y` (203) |
| `USB_CDNSP_HOST` | `=y` (6333) | `=y` (204) |
| `USB_CDNSP_SKY1` | `=y` (6335) | `=y` (202) |
| `USB_ROLE_SWITCH` | `=y` (6610) | — |

**Both gadget and host are enabled** for Cadence, plus role-switch. The board-specific
driver is **CDNSP** (`USB_CDNSP_SKY1=y`); Armbian packages it as
`usb-cdns3-driver-for-cix-soc` (`cix-6.18-0025`, `cix-7.3-0025`).

**DWC nuance (corrects a prior assumption):** the 6.6.10 config also enables
`CONFIG_USB_DWC3=y` (6349), `USB_DWC3_DUAL_ROLE=y` (6353), `USB_DWC3_PCI=y` (6358),
`USB_DWC3_OF_SIMPLE=y` (6360), `USB_DWC2=y` (6361), `USB_DWC2_DUAL_ROLE=y` (6368) —
with `USB_DWC3_HOST`/`USB_DWC3_GADGET` **not** set. So the kernel *builds* Synopsys
DWC3/DWC2 dual-role drivers, **but the SKY1 device tree binds Cadence `cdns,usbssp`**
(not `snps,dwc3`), so the board's USB is Cadence. "Not DWC3" is correct **about the
board's DT**, not about the config file. `[SOURCE 6.6.10 config 6349-6368; DT
compatible=cdns,usbssp]`

### B.3 `maximum-speed` counts

Per tree (identical in `sky1-msr1.dts` and `factory/sky1-evb.dts`): **6 ×
`super-speed-plus` (10 G), 4 × `high-speed` (480 M), 0 × `super-speed` (5 G)**.
Across all 26 DTBs: **156 / 104 / 0**. `[SOURCE]` See A.3.

### B.4 PCIe vs platform ("wired straight to cpu")

The USB controllers are `usb@NNNNNNN` nodes that are **direct children of `/soc@0`
(`simple-bus`)** `[SOURCE dtb/sky1-msr1.dts:20]` — SoC **platform** devices with
**integrated USB PHYs** (`usb-phy@…` usbdp/usb2/usb3), **not** behind a PCIe bridge.
The PCIe root complexes (`pcie@0a010000` … `pcie@0a0d0000`, `compatible =
"cix,sky1-pcie-host"`) are separate nodes; USB is not on them. Nothing in the tree
expresses a PCIe generation/lane-width for USB (USB is not PCIe).

So "wired straight to cpu" is **accurate in the sense that matters**: the ports are
SoC-integrated controllers + PHYs on the simple bus, not routed through a discrete
PCIe/USB chip. The *physical* trace routing is a board fact not visible in the tree
`[UNVERIFIED]`. **A speed ceiling would not be explained by PCIe lane width** (USB is
not PCIe); if one exists it is in the USB PHY/controller/board.

---

## Verification of the lead's recorded facts

| lead's claim | verdict | evidence |
|---|---|---|
| `usb-controller@9080000` = `cdns,usbssp`, `dr_mode=otg`, `usb-role-switch` | **CONFIRMED** | DT + DTB |
| `@91e0000` = `dr_mode=host` | **CONFIRMED** | DT |
| role-switch at `9010000 9080000 90f0000 9160000` | **CONFIRMED** (those 4 are the otg controllers) | DT |
| UDC = Cadence (`CDNS3_GADGET=y`, `CDNSP_GADGET=y`), not DWC3 | **CONFIRMED for the board's DT** (cdns,usbssp); *caveat*: 6.6.10 config also builds DWC3/DWC2 dual-role (not bound by this DT) | 6.6.10 config 6329/6332 vs 6349-6368 |
| `# CONFIG_USB_CONFIGFS_F_HID is not set` | **CONFIRMED for 6.6.10** (line 6549); **BUT** the vendor fragment `arch_arm64_configs_cix.config:234` has `CONFIG_USB_CONFIGFS_F_HID=y` | version drift, see below |

**Version drift note:** the 6.6.10 resolved config and the newer vendor fragment differ
on some symbols — fragment adds `USB_CONFIGFS_F_HID=y` (234) and `TYPEC_DP_ALTMODE=m`
(568) where 6.6.10 has neither. Cite which file when quoting a symbol.

## Operator claims assessment

- **"10 G ports wired straight to cpu"** — 10 G (`super-speed-plus`) **is advertised**
  on 6 controllers `[SOURCE]`; they are SoC simple-bus devices with integrated PHYs,
  not PCIe `[SOURCE]`; physical trace routing is a board fact `[UNVERIFIED]`.
  → **Supported** on the "10 G advertised" + "not PCIe" parts.
- **"no capabilities for USB4"** — **CORRECT**: no USB4/TB in DT, config, kernel mirror,
  or patches `[SOURCE negative]`.
- **"Minisforum has a USB4 driver"** — **NOT supported** by anything in the repo
  `[SOURCE negative]`.
- (Earlier "2.5 G" claim — **does not match** the DT: values are 10 G `super-speed-plus`
  + 480 M `high-speed`, no 2.5 G.)