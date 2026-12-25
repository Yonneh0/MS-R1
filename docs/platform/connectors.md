# CONNECTOR MAP — every socket on MS-R1, what sticks in it, and what silicon it reaches

Vendor source of record, now on disk: `C:\Projects\minisforum-docs\MS-R1-Docs` (upstream
`minisforum-docs/MS-R1-Docs`, MIT). I/O tables: `PlayBook/MS-R1-BaseGuide.md:41-87`. Board block
diagram + 40-pin pinout: `Datasheet/MS-R1-P1WSB-Block.png`, `Datasheet/MS-R1-P1WSB-GPIO-Datasheet.md`
— both mirrored into this repo at `evidence/minisforum/`.

Labels (standing rule): **[VENDOR]** = Minisforum doc text; **[MEASURED]** = observed on this board and
recorded in repo evidence; **[SOURCE-INF]** = derived from the held DSDT/EDK2/ACPI source;
**[UNSETTLED]** = the sources we hold do not settle it.

## 1. External

| Count | Socket | Shape / standard | Vendor rating | Reaches | Ev. |
|---|---|---|---|---|---|
| 2 | RJ45 | 8P8C modular | **2.5 GbE measured** — RTL8127, vendor text says 10 Gbps but `ethtool` reports `Speed: 2500Mb/s` on a live 2026-12-22 link | one PCIe Gen4 **x1** each = **PRC3 / PRC4** (`pcie-topology.md:12-13`; setup names deliberately swapped, `q3-playbook.md:53`). Both jacks work under DT boot since 2026-12-22 — see [ec-supply-chain.md](ec-supply-chain.md) for why PRC4's controller was invisible. SoC's own GMAC0/GMAC1 are present on the die but **not** wired to these jacks (block diagram) | [VENDOR][MEASURED] |
| 2 | USB-C | USB Type-C receptacle | "full-function": USB up to 10 Gbps + **DP 1.4**, explicitly **not USB4** | per socket: RT5453H PD controller (i2c adapter **7**, `rts5453h@0x30`/`@0x31`) + combo lane PHY `usbc_phy0`@`9030000` / `usbc_phy1`@`90A0000` (`cix,sky1-usbdp-phy`) + one xHCI. DP side: `usbc0_dp_phy` → DPTX `dp0`/`14064000` → DRM **DP-1**; `usbc1_dp_phy` → `dp1`/`140d4000` → **DP-2**. **Alt-mode works unassisted at boot** (`Alt Mode:DP` → `mux_set mode: 6` → `link training done`), both sockets scan out — [video-stack.md](video-stack.md) §2 | [VENDOR][MEASURED] |
| 1 | HDMI | HDMI Type-A | **HDMI 2.0** | on-SoC **"DP to HDMI"** converter whose input is the SoC's `usbc2` lanes, i.e. DPTX `dp3`/`141b0000` on `usbc2_dp_phy`@`9110000` → DRM **DP-3** on card3. Measured live: `connected`, EDID 256 B, 35 modes, `2560x1440`, trained `rate:540000 lanes:2`, `DP-3 → crtc-0`. A fixed bridge on a DP transmitter — **not** a Mali display-engine output and **not** a separate controller | [VENDOR][MEASURED] |
| 3 | USB-A | USB 3.2 Type-A | **USB 3.2 Gen 2, 10 Gbps** (1 front + 2 rear) | platform xHCI. The block diagram's four combo blocks are `USB-C0 DRD/USB3.2-0-DPDP1`, `USB-C1/USB3.2-1-DPDP2`, `USB-C2/USB3.2-2-DP`, `USB-C3/USB3.2-3-DP` — and the socket drawn on `USB-C3` is this **Type-A** shape, so one USB 3.2 Type-A receptacle also carries a **DP output**: DPTX `dp4`/`14224000` on `usbc3_dp_phy`@`9180000` → DRM **DP-4** (card4). Output, not input — see the note under §2 of [video-stack.md](video-stack.md): the SoC has no DP receiver | [VENDOR][MEASURED] |
| 4 | USB-A | USB 2.0 Type-A | 480 Mbps (2 front + 2 rear) | platform xHCI; block diagram labels `USB2.0-6/7/8/9` | [VENDOR] |
| 1 | 3.5 mm combo jack | 4-pin CTIA (headset) | — | 1× HDA → external HDA codec (block diagram) | [VENDOR] |
| 1 | DC in | **barrel 5.5 × 2.5 mm** | **19 V** | to PMIC1/PMIC2 (block diagram); EC holds the sequencing (`R1.md:46`) | [VENDOR] |
| 1 | Power button | front, 5 s = force-off | — | EC; after AC loss the EC will not restart the SoC without it or the auto-power-on switch (`R1.md:135-138`) | [VENDOR][MEASURED] |

USB-A total = **7** (3 × 10 Gbps + 4 × USB 2.0). USB-C total = **2**. No full-size DP receptacle is
listed in the vendor I/O tables (the DP carried on the Type-A above is not called out there), and there
is no Thunderbolt, no SFP and no mPCIe in the tables or the block diagram.

## 2. Internal

| Count | Header / socket | Shape | Vendor rating | Reaches | Ev. |
|---|---|---|---|---|---|
| 1 | "PCIe port" (CPU side) | board-mount PCIe slot; physical length not stated by vendor | **PCIe 4.0 x8, "does not support bifurcation"** | **PRC0** — ctrl-id 0, `pcie@0a010000`, HID `CIXH2020`, `_BBN 0xC0`, buses C0–FF, ECAM 0x2C000000, 64-bit window 0x18_0000_0000-0x1B_FFFF_FFFF, own PHY `PX8P@0a020000`, PERST GPIO, `PCIE_X8_VCC_REGULATOR` (`pcie-topology.md:9-28`, `firmware-menu-diff.md:165`). The V100 enumerates here at `c1:00.0` | [VENDOR][MEASURED] |
| 1 | U.2 power (back side) | named "U.2 power" by vendor; exact plug not stated | **12 V** | the board's only documented spare 12 V rail for an attached external device — see §5 | [VENDOR] |
| 1 | M.2 **M-key** (back side) | M-key 22xx | **PCIe 4.0 x4** | **PRC1** (`PX4P@0a080000`, buses 90–BF, ECAM 0x29000000); boot NVMe Kingston at `91:00.0`, trains 16 GT/s x4 | [VENDOR][MEASURED] |
| 1 | M.2 **E-key** (back side) | E-key | **PCIe 4.0 x2 with USB** | **PRC2** (buses 60–8F, ECAM 0x26000000); Wi-Fi/BT MT7922, endpoint-limited to Gen3 x1 | [VENDOR][MEASURED] |
| 1 | 40-pin GPIO (back side) | 2.54 mm header, 2×20, Raspberry-Pi-style numbering | 3.3 V logic; 3.3 V + 5 V rails | full pinout §3 | [VENDOR] |
| 1 | UART1 pads (back side) | through-hole pads beside the **BIOS flash pin** header | 115200 8N1 | post-codes + kernel `earlycon` — the witness for any pre-OS failure (`R1.md:45,122-123`) | [VENDOR][MEASURED] |
| 1 | UART2 pads (CPU side) | pads printed on board | — | same 16550-family console path | [VENDOR] |
| 1 | Auto-power-on switch | slide, back side | ON = power on when AC applied | EC | [VENDOR] |
| 1 | TPM pin (back side) | vendor: "Reserved" | — | unrouted in our sources | [VENDOR][UNSETTLED] |
| 1 | 5 V fan (SSD) | 5 V fan header | 5 V | block diagram `FAN1/2/3` group (3 fan headers total) | [VENDOR] |
| 1 | RTC connector | battery header | — | RTC on I2C (block diagram) | [VENDOR] |
| — | BIOS flash pin | header at the QSPI NOR | **1.8 V** — a 3.3 V CH341A clip kills the part (`R1.md:149-152`) | SPI ROM = the firmware, `SPI0/1/2`→QSPI in block diagram | [VENDOR] |
| 1 | JTAG | 10-pin (block diagram) | — | not used | [VENDOR] |

Not brought out to any socket (die/SoC-side only, block diagram): MIPI camera 4×2-lane, I2S 4×,
General I2C0–I2C5 + DDC/SDIO3, SDIO, GMAC0/GMAC1, eDP/PS 1.4 panel port (vendor block diagram lists an
`eDP Panel` input; third-party teardown copy places the physical eDP + I2C-touch header under the CPU
fan shroud and says the pinout is unpublished — press report, **[UNSETTLED]**, and `video-stack.md`
§9.1 shows the board exposes DRM **eDP-1** on `CIXH502F:02`/`CIXH5040` with no panel fitted).

## 3. 40-pin GPIO header (vendor pinout; `Datasheet/MS-R1-P1WSB-GPIO-Datasheet.md`, mirrored at `evidence/minisforum/`)

## 2b. Boot path caveat that invalidates a class of older claims in this file

The live board boots a **device tree** (`SKY1-MSR1-PROD.DTB` on the ESP, entry `0 NORMAL`) with
`acpi=off` on the kernel command line. Anything derived from `ref/acpi/dsdt.dsl` — `_STA` gates,
`enabled_by_gop`, ACPI `_UID`s — describes the *ACPI boot path* (entry `4 ACPI`, operator-proven),
so it can only ever be a hypothesis about the running DT system, never a statement about it. Read
back with `cat /proc/cmdline` and `ls /sys/firmware/devicetree/base`. The DTB-derived rows below
are kept because the same firmware builds both, but each is labelled by which source it came from.

| Function group | Pins |
|---|---|
| Power | 1, 17 = 3.3 V; 2, 4 = 5 V; 6, 9, 14, 20, 25, 30, 34, 39 = GND |
| I2C | 3 = SDA0, 5 = SCL0; 27 = SDA2, 28 = SCL2 |
| UART | 8 = UART3_TXD, 10 = UART3_RXD; 15 = UART5_TXD, 16 = UART5_RXD |
| SPI2 | 19 = MOSI, 21 = MISO, 23 = CLK, 24 = CS0, 26 = CS1 |
| I2S4 | 12 = SCK, 35 = TWS, 36 = MCLK, 38 = DATA_IN, 40 = DATA_OUT |
| PWM | 11 = PWM0, 13 = PWM1 (`pwmchip0`, FCH `CIXH2011` — this header, **not** the CPU fan, `R1.md:48`) |
| Free GPIO | 7 = GPIO71, 18 = GPIO44, 22 = GPIO45, 29 = GPIO76, 31 = GPIO78, 32 = GPIO46, 33 = GPIO79, 37 = GPIO80 |

Net → controller, from the CIX firmware pinmux pads (method + full evidence:
[`dtb/C6-BUS-MAPPING.md`](../../dtb/C6-BUS-MAPPING.md) §SPI): **SPI2 = `spi@040a0000`**
(pinctrl `fch_spi1_grp`; userspace `/dev/spidev1.0`), **I2C0/I2C2 = `i2c@04010000`/`i2c@04030000`**
(adapters 0/2). The datasheet's bus numbers are the *vendor* labels — EDK2 and the block diagram
number the same SPI hosts differently; trust the pads, not the names.

UART3 (pins 8/10, 115200 8N1) is a usable Linux console without opening the case; **UART1 pads beside
the BIOS-flash header are the pre-OS witness** (`R1.md:45`).

## 4. PCIe lane budget — sockets ↔ root complexes

Vendor block diagram: `PCIEx16 → PCIe Gen4 x8`, `M.2 NVMe → Gen4 x4`, `M.2 Wifi/BT → Gen4 x2`,
`RJ45 ×2 → Gen4 x1 ×2` — i.e. 8 + 4 + 2 + 1 + 1 = **16 lanes, fully committed as disjoint sets, each
RC on its own PHY macro** (`pcie/bifurcation.md:157`, `firmware-menu-diff.md:157`). No RC shares lanes
with another: the dock slot and the M.2 are independent PHYs, resets and VCC regulators
(`firmware-menu-diff.md:143-169`).

Vendor "does not support bifurcation" on the x8 port **[VENDOR]** is the same fact our EDK2 read
produced — no x8→x4x4 anywhere on Sky1 (`firmware-menu-diff.md:165`). Therefore the **x8 → 2× x4 split
in our rig lives in the splitter cable, not in the board** (`bifurcation.md:169-170`, unrecorded
topology), and Gen3 x4 at `c0:00.0` is correct here, not a defect (`arm64-nvidia-bringup.md:21`).

## 4b. eDP panel header — what firmware declares, and what no source we hold answers

The vendor block diagram has an `eDP Panel` input and an `eDP/PS 1.4` port, and the press copy that
circulates about it places the physical header **under the CPU fan shroud** paired with an I²C touch
header **[UNSETTLED — teardown report, not a Minisforum document]**. Minisforum's own I/O tables
(`MS-R1-BaseGuide.md:69-87`) **do not list an eDP connector at all** — no pitch, no pin count, no pinout,
no backlight rail. The GPIO datasheet in `Datasheet/` covers only the 40-pin header. So **the mechanical
format of this connector is not published anywhere we hold**, and no ACPI table ever describes a
connector mechanically.

What the firmware *does* declare, verbatim from the held DSDT (`ref/acpi/dsdt.dsl`) — and these values
are **byte-identical to the CIX EVB reference DTBs** we hold (`ref/dtbs/all_dtbs_dump.txt`, nodes
`panel_edp0` + `dp2_backlight`, e.g. lines 7173-7196), so they describe CIX's demo panel, not a panel
Minisforum fitted **[SOURCE-INF]**:

| Property | Value | Source |
|---|---|---|
| Panel node | `EDP0` = `CIXH5040`, `_UID 0`, `_STA 0x0B` (present) | `dsdt.dsl:11909-11913` |
| Declared panel active area | **129 mm × 171 mm** (`width-mm 0x81`, `height-mm 0xAB`) ≈ 8.4" 3:4 | `dsdt.dsl:11955-11965` |
| Panel enable | GPIO `\_SB.GPI3` pin **0x10** (16), output-only | `dsdt.dsl:11919-11924, 11967-11977` |
| Backlight | `DPBL` = **`CIXH5041`**, enable GPIO `\_SB.GPI3` pin **0x0F** (15) | `dsdt.dsl:11585-11615` |
| Backlight dimming | `pwms` = `PWM0` **channel 0**, period **100 000 ns = 100 kHz**; EVB levels 0…200, default 200 | `dsdt.dsl:11617-11626`; `all_dtbs_dump.txt:7173-7180` |
| Power sequencing | prepare 120 ms, enable 120 ms, disable 120 ms, **unprepare 500 ms** | `dsdt.dsl:11931-11953` |
| Pin group | `pinctrl_edp0` = 2 pins (`0x12`,`0x13`) via `\_SB.MUX0` — control pins only; the 4 lanes are inside the DPTX serdes, not muxed here | `ssdt1.dsl:774-782` |
| Panel supply | **absent** — no `power-supply`/regulator and no backlight voltage anywhere in the ACPI or the EVB DTB | both sources |
| DPTX pairing | `"edp-panel" = EDP0` on DPTX `CIXH502F:02` (= card2 / DRM **eDP-1**, `dp2`/`14144000`, `video-stack.md` §1) | `dsdt.dsl:8926-8930` |
| Firmware gate | `CIXH502F:02` and `CIXH5010:02` `_STA` = `GETV(0x25)`; the whole DPTX/KMS pair can be **absent** depending on the NVRAM variable | `dsdt.dsl:8883-8893, 10283` |

All five DPTX/KMS pairs are individually NVRAM-gated, and **all ten carry `"enabled_by_gop" = Zero`**
(`dsdt.dsl:8528, 8731, 8934, 9162, 9365` + `9554, 9936, 10318, 10707, 11089`):

| `_UID` | DPTX `CIXH502F` gate | KMS `CIXH5010` gate | role (`video-stack.md` §9.1) |
|---|---|---|---|
| 0 | `GETV(0x23)` | `GETV(0x23)` | card0 / **DP-1** = front Type-C |
| 1 | `GETV(0x24)` | `GETV(0x24)` | card1 / **DP-2** = rear Type-C |
| 2 | `GETV(0x25)` | `GETV(0x25)` | card2 / **eDP-1** (panel path, `EDP0`) |
| 3 | `GETV(0x26)` | `GETV(0x26)` | card3 / **DP-3** = **HDMI** socket (`usbc2_dp_phy`) |
| 4 | `GETV(0x27)` | `GETV(0x27)` | card4 / **DP-4** = `USB 3.2` **Type-A** socket (`usbc3_dp_phy`) |

Live reads (commands, not answers): `acpidump -b && iasl -d dsdt.dat` then grep `GETV`, or on the running
board `ls /sys/bus/acpi/devices/ | grep -E 'CIXH502|CIXH504'` (which instances exist tells you the gate
bytes), and `cat /sys/class/drm/card*/status`.

**Answer to "which displays would work": cannot be settled from the documents we hold.** A raw eDP panel
needs (a) the mechanical part — connector family/pitch/pin-1, unpublished for MS-R1; (b) the panel VDD
and backlight rail voltages — declared nowhere in firmware; and (c) the link config, which the DPTX
negotiates over AUX once (a) and (b) are right. The circulating "IPEX 40-pin 0.5 mm CABLINE-VS, 12 V
backlight up to 2 A, 4-lane 4K@60" figures come from the **Radxa Orion O6** — same CIX P1 SoC, different
board. Usable as a hypothesis about the reference-design convention only; the two variables that differ
board-to-board (pin-1 orientation and backlight rail) are exactly the two that destroy a panel T-CON.

And the payoff caveat, stated once: today the eDP path drives nothing — `eDP-1` reports disconnected with
no panel fitted and `linlon_dp` ships `enable_fb=N`. Never `rmmod linlon_dp` (pstore-proven oops,
`video-stack.md` §5); re-probe a port with platform `unbind`/`bind` instead. The console is no longer a
firmware-only question: the rear Type-C and the HDMI socket both carry a GNOME desktop under Wayland.

## 5. What this source changes in this repo

- **NIC speed.** Vendor: 2× RJ45 **10 Gbps, RTL8127** — matching `README.md:8`. The block diagram's
  generic "GBE" label and the **2.5 Gbps we actually negotiate** on the fleet segment
  (`docs/lan.md:51`) are the switch/cable, not the socket rating. Any statement of "2.5 GbE" for these
  ports is wrong; "10 Gbps capable, negotiating 2.5 Gbps here" is right.
- **USB-A count**: **7** (§1).
- **HDMI — settled by measurement, the older "EFI-GOP path" story is dead.** The HDMI socket is fed by
  `linlon_dp` DPTX `dp3`/`141b0000` on combo PHY `usbc2_dp_phy`@`9110000`, exposed as card3 **DP-3**, and
  it is driven by Linux, not by firmware: `connected`, `enabled`, EDID 256 B, 35 modes, `2560x1440`,
  `rate:540000 lanes:2`, and DRM debugfs `DP-3 → crtc-0`. The `"enabled_by_gop" = Zero` DSDT reasoning
  (§4b) belongs to the unused ACPI path. Read:
  `cat /sys/class/drm/card3-DP-3/{status,enabled,modes}` and `cat /sys/kernel/debug/dri/0/summary`.
- **The DP lane on the `USB 3.2` Type-A socket (`DP-4`) is real but never configured.** The tree inherits
  `mode-switch` on all four combo PHYs from `sky1-evb.dts`, yet only the two Type-C PHYs have a RT5453
  typec port to drive it, so `9110000`/`9180000` never get a mode. HDMI still comes up (hardware HPD +
  fixed bridge) with 100× `mode is not PHY_MODE_DP` + `Wait too long for phy ready!` as the only
  symptom; `14224000` never even sees an HPD event. `video-stack.md` §3 has the fix and the A/B.
- **The word "OCuLink" in this repo is ours, not the vendor's.** The vendor's internal list has **one**
  expansion socket — "PCIe port, PCIe 4.0 x8, does not support bifurcation" — and **no OCuLink
  receptacle**; our docs (`q3-playbook.md:27`, `bifurcation.md:161`) call that socket the OCuLink
  connector. Keep the mapping (x8 socket = PRC0) and stop implying the board carries a cable receptacle
  it does not list.
- **Board naming**: vendor calls the iGPU **Arm Immortalis-G720 MC10**; ACPI calls it `CIXH5000`
  (`video-stack.md` §9.1). Same device, two names. Vendor also states CP8180 supports **KVM and PCIe
  passthrough** — relevant if the V100 ever gets handed to a VM instead of the host driver.
- Vendor confirms the 40-pin header's existence with "pin definitions TBD"; the upstream `Datasheet/`
  now carries the actual pinout, so that gap is closed (§3).

## 6. Genuinely unsettled connector questions

1. **The dock-side plug and its 12 V rating.** The board ships a **"U.2 power — 12 V"** connector and a
   PCIe x8 socket; the V100 dock's aux-power mating connector and current rating are still not named
   anywhere we hold (`q3-playbook.md:197-198`, `enable-options.md:68-69`). This is the one item on this
   page that gates a 250 W passive card.
2. ~~Which DP-TX feeds the HDMI socket~~ — **settled**: `dp3`/`141b0000` → card3 **DP-3** (§5).
3. **Physical length of the "PCIe port"** (our docs say x16-length; the vendor table says only x8
   electrical). Matters only for what physically fits in the chassis.
4. ~~Which combo PHY serves the second USB-C socket~~ — **settled**: `usbc_phy0`@`9030000` = front socket
   (RT5453 `7-0030` → typec `port0`), `usbc_phy1`@`90A0000` = rear socket (`7-0031` → `port1`), from the
   `dp-port` phandles in the live tree plus `mux_set`/`alt mode` lines per controller. `usbc_phy2` is
   HDMI and `usbc_phy3` the Type-A, so all four have a documented consumer after all.
