# USB4 / Thunderbolt eGPU on Minisforum MS-R1 (CIX CP8180, arm64) — what the board has

Date: 2026-12-19 · Question: can PCIe-over-USB/TB give the R1 a usable eGPU path for the V100 (Qwen4 decode)?
Bottom line: **the board has no USB4/Thunderbolt host controller** — absent from the device tree, the EDK2 tree, and the running kernel config (evidence below) — so there is no native USB4/TB eGPU path. The Type-C ports are **10 Gbps USB (SuperSpeedPlus)**, not USB4/TB: 3 root hubs report `speed=10000`, and the device tree carries 6 controllers at `maximum-speed="super-speed-plus"`. Bandwidth comparisons below are **projections** against a ~3.5 GB/s working figure, not measurements on this card.

## Route comparison (projected bandwidth vs a ~3.5 GB/s working figure; V100 is PCIe3-only)

| Rank | Route | Mechanism | Bandwidth vs bar | arm64/Linux blockers | Risk (headless, no UART) |
|---|---|---|---|---|---|
| **1** | **PRC1 M.2 → passive PCIe riser** (ADT-Link-style M.2-M→x4/x16, no TB) → GPU | M.2 slot (Gen4 x4, PRC1) → passive riser → GPU; link trains to V100's Gen3 x4 | Gen3 x4 ≈ **3.94 raw / ~3.5–3.7 eff — at the ~3.5 GB/s working floor, weights-resident configs only** (one-time 20.5 GB load ≈ 5.5–6 s, never reload); expert-streaming ≈ 2–2.5 t/s (projected), vs ≈ 4–5 t/s for a hypothetical unsplitted Gen3 x8 | None software-side — plain PCIe endpoint, no special firmware/driver; only unknowns are slot training of a non-NVMe endpoint and having a boot path while the NVMe moves | Medium: if PRC1 won't train non-NVMe, or firmware expects NVMe there → headless hang. Mitigate: first-touch test with a low-value spare GPU (never the V100), keep NVMe path intact |
| 2 | TB/USB4 **host AIC** (Intel JHL7540/8040-style card, or ASM4242 M.2 host board) → TB4 dock → GPU | PCIe slot → host router → TB4 cable → dock PCIe port | TB3/4 PCIe tunnel **community-measured 2.2–2.8 GB/s** (source not archived here), below the ~3.5 GB/s working figure (20.5 GB load ≈ 7–9 s; expert stream ≈ half the Gen3-x4 rate) | Kernel stack is arch-neutral (`USB4` Kconfig `depends on PCI` only; usb4.c/nhi.c) but **zero ARM64 field reports** for these cards found; Intel AICs expect x86 BIOS/ACPI TBT firmware for pre-boot security + NVM init (`acpi.c` inert without it) | High: boot-time PCI enumeration + unknown firmware behavior on a box with no recovery path. |
| 3 | Native USB4/TB host on R1 | — | — | **No USB4/TB host controller is present** — absent from everything readable (evidence below): no USB4/TBT/UCSI node in DSDT/IORT, no router in the EDK2 tree, no `/sys/bus/thunderbolt` bus, no `CONFIG_USB4`/`CONFIG_THUNDERBOLT` in the running config. The Type-C ports are 10 Gbps USB (SuperSpeedPlus) + I2C TCPC, not USB4/TB. (Hypothetically a 40 G link ≈ 5 GB/s raw, PCIe tunnel ≤ ~3.5.) | n/a — no host controller present | n/a |
| 4 | USB-only "PCIe over USB" | xHCI has no PCIe tunneling; "USB→PCIe" dongles are NIC/audio/video-class only; no GPU-class bridge exists | n/a | n/a | n/a | **Non-starter** |

## Local evidence (this box, this session)
- `ref/acpi/dsdt.dsl`: 10× `PNP0D10` xHCI (XHC0–5 + USB0–3; MMIO from 0x09018000) + CIXH2030–34 USB subsystems; `CUB0` (CIXH2031) = DWC3-class OTG controller, `maximum-speed = "super-speed-plus"` (10 Gbps), wired to `usbc_con0/con1` via I2C7 TCPC `CIXH200D` @0x30 (data-role host, power-role source). **Zero TBT/USB4/UCSI nodes.** `pinctrl_usb4` (L16049) is a pinmux group name only — same string appears as `PinGroup … ResourceProducer` in EDK2 `Iomux.asl`: pin naming, not a controller.
- `ref/acpi/iort.dsl`: SMMU covers DPU0–4, AEU0–4, NPU0, ISPM, CBD0/CBD2 — **no USB device behind the SMMU**.
- Board probe: 10 root hubs — **3 at `speed=10000` (SuperSpeedPlus, 10 Gbps)** and 7 at `speed=480`; **zero** PCI class-0x0c0330 devices, so every USB controller is an SoC platform device and none of them sits behind a PCIe link (there is no PCIe-generation ceiling to blame for USB throughput). **Read `/sys/bus/usb/devices/usb*/speed`; do not read `product`** — every hub here self-names plainly `xHCI Host Controller`, and an earlier probe of mine recorded "12 root hubs — 4× SuperSpeed + 8× USB2" from those strings, which under-reported the 10 Gbps ports. That claim is retracted: the ports are 10 Gbps as the vendor states.
- No USB4, three independent ways: no `TBT`/`UCSI`/USB4 node in the DSDT, no USB4/TB host controller anywhere in the CIX EDK2 tree, and at runtime no `/sys/bus/thunderbolt` bus **and no `CONFIG_USB4`/`CONFIG_THUNDERBOLT` entry in the running kernel config** — so there is no driver that could bind a router even if one appeared. `drivers/thunderbolt/Kconfig` gates `menuconfig USB4` on `depends on PCI` (not on x86), so the driver would *build* on arm64; there is simply nothing to bind it.
- EDK2 tree (`reference/q3-research/edk2-cix-sky1`; board MGP1WSB = MS-R1; also Radxa Orion O6/O6N, same CD8180 family): grep `usb4|thunderbolt|TBT` across all sources → pinmux name only. **No USB4/TB host controller in CIX firmware for MS-R1 or O6.**
- Vendor: cixtech.com/geren lists CP8180/CD8180 as Arm CPU + desktop GPU + NPU; no USB4/TB claim. Die-level USB4 pins: UNKNOWN (irrelevant — no controller node, no board wiring, no driver path).

## Kernel / stack findings (why route 2 is not viable even if bandwidth were fine)
- `drivers/thunderbolt/Kconfig` (v6.6): `menuconfig USB4` → **`depends on PCI`** — no x86-only gate; only x86-ish bit is `select APPLE_PROPERTIES if EFI_STUB && X86` (Apple glue). USB4 host-router logic lives in `drivers/thunderbolt/usb4.c` + `nhi.c` (NHI = USB4-spec Native Host Interface, shared by Intel TB and generic USB4 host routers) + `usb4_port.c`. There is no `drivers/usb/usb4`.
- x86-coupled pieces: `acpi.c` (firmware/_DSM discovery), ICM/NVM vendor flows, security-level handshake. On ARM/DT these are inert; enumeration is plain PCI. The DSDT `TBT_` host-router objects x86 BIOSes provide simply do not exist here — nothing to hook.
- "TB AIC in a random PCIe slot without vendor BIOS, x86 Linux": kernel binds by PCI ID and tunnels post-boot with userspace authorization (bolt); pre-boot DMA protection / some NVM init depend on firmware. Community confirmation: search engine degraded this session → **UNKNOWN** (the bandwidth projection is already below the ~3.5 GB/s working figure, so it does not change the outcome).
- Dock-side chips (the question as posed): PCIe is a defined USB4/TB tunnel type (USB4 v1.0 tunnels per PCIe 4.0 spec; core to TB3/4) — **yes, TB4/USB4 dock silicon can hang a PCIe x4 GPU off a USB4 host**: ASM2464PD (USB4 peri/NVMe, PCIe x4 Gen4), JHL8440/JHL9440 (hub/peri), host-side ASM4242 (USB4 v1, 40 G, PCIe x4 Gen4, TB4/USB4-certified), JHL8540 (Maple Ridge host, PCIe x4 Gen3). `JHL8150`: not found — **UNKNOWN**. Caveats: only behind a real USB4/TB **host** (R1 is not one); DP-tunnel sharing eats PCIe bandwidth. Source: en.wikipedia.org/wiki/USB4 controller table.

## Cheapest decisive experiment (~$20–50, zero-flash, reversible)
1. Buy an M.2 (M-key) → PCIe x4/x16 **passive riser** (ADT-Link or generic, ~$15–35) + a low-value slot-powered spare GPU. **Not the V100** - a USD 1200-class card is not a probe device.
2. Open the MS-R1, photograph the slot map, `lspci -t` before/after; identify which root port each M.2 hangs off. **Confirm a second boot path exists** (2nd M.2 / SATA / USB boot) before moving the boot NVMe.
3. Fit riser + spare GPU in the PRC1 M.2 slot; `lspci -vv` → expect LnkSta Gen3 x4; dmesg clean; reboot once headless.
4. Physical-fit notes: slots are internal on a compact mini-PC; GPU lives outside via riser cable; check case clearance; many risers need external 12V/big-4 power (M.2's 3.3 V alone cannot run a GPU). Only trust the proven rig with the 250 W V100.

Success = PRC1 trains a non-NVMe endpoint and stays up headless. Failure = put the NVMe back; box boots as before.

## Biggest single unknown
Whether PRC1 + its firmware will train/power a **non-NVMe endpoint** at all, and whether any second boot path exists for when the NVMe must move. No MS-R1/O6 community report of an M.2-riser eGPU was found this session (search engine degraded) — the experiment above is exactly what settles it.

## Sources
- Local: `ref/acpi/dsdt.dsl` (L13823+ XHC, L14307 CUB0, L16049 pinctrl_usb4), `ref/acpi/iort.dsl`, `reference/q3-research/edk2-cix-sky1` (boards/ms-r1.yaml; Radxa O6/O6N Iomux.asl); board probe 2026-12-19.
- Web: en.wikipedia.org/wiki/USB4 (tunnel types + controller table); raw.githubusercontent.com/torvalds/linux/v6.6/drivers/thunderbolt/Kconfig + dir listing (usb4.c/nhi.c/usb4_port.c; no drivers/usb/usb4); cixtech.com/geren.
- UNKNOWN / fetch failed: TB-AIC-without-BIOS community threads; JHL8150; ASM4242-on-ARM field reports; adt-link.com (DNS fail this session).

## LANES BAR (working acceptance, 2026-12-19; origin via lead-relay only — unconfirmed; replace if measurement contradicts it)
- Usable = sustained **≥ Gen3-x4 ≈ 3.5 GB/s**. V100 is **PCIe3-only**.
- One-time 20.5 GB weight load: **x1 ≈ 20 s, x4 ≈ 5.5 s, x8 ≈ 2.6 s**. Expert-stream configs pay this per token.
- TB-host-chip chains (TB3 tunnel **2.2–2.8 GB/s**, community figure, source not archived): below the ~3.5 GB/s working figure.
- Native USB4 is not present on this board (no host controller — see the route table), so this path does not apply; hypothetically a 40 G link ≈ 5 GB/s raw, PCIe tunnel ≤ ~3.5.
- PRC1 M.2 riser: Gen4-x4 slot negotiating **Gen3-x4** to the V100 ≈ 3.94 GB/s raw; projected marginal, weights-resident only. Set aside by operator preference (`bifurcation-impl.md` §2A); never tested.
- PRC0: straps to x8, but the OCuLink splitter presents each half as x4, so the realized link is **Gen3 x4 ≈ 3.94 GB/s raw** (the V100 dock sits on it and enumerates today). A direct, unsplitted x8 connection would be ~7.88 GB/s raw.
