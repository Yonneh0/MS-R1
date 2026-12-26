# BOOT-SURVIVAL KIT — first V100-present boot on MS-R1 (CIX CP8180)

Purpose: the board must NOT hard-hang again. Last attempt hung **before OS** (suspect: PCIe
enumeration / AER storm territory — cix-linux-main issue #103; V100 attempt left zero OS residue).
This kit is a checklist for the next window. **It is documentation only — nothing here has been
executed. The `msr1-esp-*` helper tools do not exist on this board (FACTS.md §2) — do not recreate
them, and touch nothing on the ESP outside a board window.**

## 0. Ground truth we build on (from local dumps + dossier)

- The x8/OCuLink path is **PRC0** (x8 RC, ctrl-id 0, ECAM 0x2C000000, buses C0-FF) — see
  `pcie-topology.md`. Port0 is **enabled-by-default** (`PcdPcieRootPort0Enable=TRUE`, x8, in both
  the retail and HeyMeco trees).
- `GETV(0x0D)` reads byte 0x0D of the RAM-side ARV/GPNV table at 0xFFFE0000, rebuilt every boot:
  it is the **RP0 link-up status** (0 = empty slot = normal), **not** a factory SKU byte. PRC0's
  ACPI `_STA` is gated on that link-status byte (Dsdt-CdnsPcie.asl:109-117), and UEFI skips
  link-down root bridges — so an untrained link is invisible (no ECAM, no OS device) until it
  trains. With the card seated and the link trained it enumerates as `c1:00.0 GV100GL`
  (`FACTS.md` §8).
- Kernel cmdline options below only help if a failure is in **Linux**, not EDK2. Keep both tiers.

## 1. Pre-boot checklist (card OUT baseline first)

- [ ] Boot with **no card** (proven-good baseline). Record: `cat /proc/cmdline`, `lspci -tv`,
      `dmesg | grep -iE 'pcie|aer|smmu'`, GRUB config state, ESP listing (`/boot/efi` contents).
- [ ] Confirm current cmdline already carries `pcie_aspm=off` (dossier: yes) — keep it.
- [ ] Check UEFI for **Above-4G decoding / MMIO high size** settings. PRC0's _CRS originally
      declared a 16 GiB 64-bit window (0x18_0000_0000–0x1B_FFFF_FFFF); the Q3 re-flash widened
      the measured window to 64 GiB (0x18_0000_0000–0x27_FFFF_FFFF, `firmware/FLASH-HISTORY.md`
      E14) — which is why the 32 GiB BAR1 fits at all. The docked card is the **32 GB**
      `10de:1df0` and firmware allocates BAR1 **32 GiB at 0x18_0000_0000** (measured 2026-12-25,
      `lspci -s c1:00.0 -vvv` Region 1). The old "prefer the 16 GB card" line was pre-install
      planning; do not re-open it against this card (`FACTS.md` §8).
- [ ] V100 power/cooling: 250 W TDP, **passive** card — needs directed airflow + correct aux
      power connector before first spin. OCuLink cabling: confirm the cable/connector the owner
      used is rated for the link and that PERST#/refclk wiring is sane (a bad cable alone can
      hang training).
- [ ] Serial/UART: locate the debug UART (if the board exposes one) — it is the ONLY forensic
      channel for a pre-OS hang. Note console= settings in current cmdline.

## 2. Defensive kernel cmdline (for the Linux tier)

Add to a **non-default** GRUB entry (see §3), one tier at a time:

| Option | Effect | Notes |
|---|---|---|
| `pci=noaer` | Disables AER reporting entirely | Prime suspect given cix#103 AER-storm history. First thing to try. |
| `pcie_ports=native` | Linux takes over PCIe port services (PME/AER/DPC/hotplug) even without _OSC permission | Alternative branch if firmware-first AER handling is the problem. Use INSTEAD of (not with) `pci=noaer`. |
| `pcie_aspm=off` | ASPM off | Already on this board's cmdline; keep. (`pcie_aspm=force` is documented to cause lockups — never use.) |
| `iommu.passthrough=1` | SMMU bypass for DMA | Fallback if nvidia-uvm/arm-smmu-v3 stage-1 faults appear post-detection. |
| `pci=realloc` | Reallocate bridge windows if firmware under-allocated | Useful if BAR allocation fails for the big-BAR GPU. |
| `pci=nomsi` | MSI off system-wide (INTx) | Last resort for interrupt-storm hangs; costs performance/MSI-X. |
| `pcie_pme=nomsi` | PME via INTx only | Narrower variant of the above. |

Caveats (verified against kernel 6.6 `Documentation/admin-guide/kernel-parameters.txt`, kept at
`_ref/kernel-parameters-6.6.txt`):
- `pci=assign-busses` and `pci=nocrs` are documented **[X86]** — likely no-ops on arm64. Don't
  rely on them; if bus/resource assignment is the issue, the lever is firmware, not these flags.
- `pci=noaer` requires `CONFIG_PCIEAER` in the kernel (check `/boot/config-$(uname -r)`).

## 3. Blind-revert strategy (headless, GRUB/ESP)

The board boots headless via the ESP GRUB menu (`GRUB/GRUB.CFG`); `\startup.nsh` must stay **absent**
from the ESP root (boot-chain rule — a shell boot auto-runs it). The ESP is normally unmounted and
written only inside a maintenance window (`docs/platform/boot-chain.md` §5). Policy: **nothing on the
ESP is replaced, only added alongside**, and `set default=0` (NORMAL, frozen) never points at an
experiment.

1. **Before the attempt** (in a board window, inside a maintenance window):
   - Copy the live `GRUB.CFG` to `GRUB.CFG.bak-<stamp>` beside it; record md5 of both copies.
   - `grep -a '^menuentry' /mnt/esp/GRUB/GRUB.CFG` — confirm the six-slot layout is intact.
2. **Make the experiment non-default**: put the §2 options on the TEST entry (`5`, which already
   carries `panic=20`) and reach it with `next_entry=5`: `python3 tools/grub-env.py set --path
   /mnt/esp/GRUB/grubenv next_entry=5`. If the experimental boot hangs, `panic=20` returns the box to
   NORMAL with **no interaction**, and the block clears `next_entry` while GRUB parses its config, so
   the experiment cannot persist into the next boot.
3. **Never edit the default entry in place.** TEST slot only.
4. Physical revert always exists: unplug the OCuLink card → board boots clean (proven baseline).

## 4. If it still hangs (pre-OS, card in, defensive cmdline in)

- Power-cycle, boot card-out, confirm baseline healthy → the hang is **firmware/PCIe-training**
  territory, not Linux. Kernel cmdline cannot fix it.
- Levers, in order of risk:
  1. **BIOS/firmware update** (README row 3: fully feasible headless, `-s pkg 7` UEFI-only,
     rollback entry built — deferred so far; this is the lever if the hang is firmware).
  2. **SKU-byte investigation**: the gate is `GETV(0x0D)` = byte at phys `0xFFFE000D`. Direct
     read is blocked (`/dev/mem` strict devmem on R1). Flipping it is a factory-config change —
     needs vendor tooling/risk acceptance (see FLASH-SPEC/CDCB knowledge in firmware/). Do NOT
     poke this casually; it gates PRC0+PCP0+PCI0 together.
  3. Ask CIX / check cix-linux-main #103 for the known sky1 PCIe init hang + fix (dossier also
     references a `sky1-x2-strap` fix — strap-related training failures are a known family).
- Capture whatever UART output exists before/while hanging; it is the only evidence channel.

## 5. Post-boot verification (if OS is reached with card present)

- [ ] `lspci -vvv` — ANSWERED 2026-12-25: the endpoint is exposed: `<domain>:c1:00.0` — probe the
      domain first (`lspci -d 10de: -D`); domains 0000–0004 all occur across boots (`FACTS.md` §8).
      `10de:1df0` GV100GL [Tesla PG500-216] behind PRC0 (bus C1). PRC0 gating (§4) is closed.
- [ ] `dmesg | grep -iE 'aer|pcieport|10de'` — watch for correction storms even on "successful" boots.
- [ ] Current failure state (stock 575.57.08): modules load, device binds, but
      `RmInitAdapter failed! (0x24:0x72:1589)` — the stock RM refuses this root complex; the
      `nvidia_rs` path (`ops/nvdriver-msr1/`) is the way through, not a workaround of convenience.
- [ ] Only then install the driver per DRIVER-PLAN.md (proprietary module; Volta ≠ open modules).
- [ ] Record link state: measured **`LnkSta: Speed 8GT/s, Width x4 (downgraded)`** — the dock's
      2-port splitter presents each half as x4; LnkCap is x8. Treat ≈ 3.9 GB/s raw / ~3.4 GB/s
      effective as the link budget (V100 is Gen3; RC is Gen4-capable). MaxPayload negotiates
      128 B / MaxReadReq 512 B (`lspci DevCtl`, 2026-12-25).

## 6. Do-not list

- The `msr1-esp-*` helper tools do not exist on this board (FACTS.md §2) — do not recreate them;
  no ESP writes outside a board window.
- Do NOT replace ESP files (add alongside only).
- Do NOT `pcie_aspm=force`.
- Do NOT assume the 32 GB V100's BAR1 fits the 16 GiB aperture — check first.
- Do NOT SSH anywhere for this (mission constraint; benchmark owns the board).
