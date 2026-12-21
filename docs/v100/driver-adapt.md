# DRIVER-ADAPT — board artifact index (V100 bring-up, MS-R1)

Canonical diagnosis document: [arm64-nvidia-bringup.md](arm64-nvidia-bringup.md) — state, failure
locus, closed explanations, open items, reproduction, platform traps. This file is an index of
what exists on the board and in `reports/`, one line each. The numbered running log formerly here
(§3.1–§3.33) is retired: its load-bearing conclusions live in the bring-up doc's closed table and
open items, and git history (`git log -- docs/v100/driver-adapt.md`) is the archive.

## Board (`192.168.1.209`)

| Artifact | Location / value |
|---|---|
| Driver fork, branch `msr1-acr-optional` (local commits, no upstream) | `/root/nvdriver/checkout` |
| Kernel build tree matching the running `6.6.10-cix-build-generic` (the distro headers package ships an x86-64 `scripts/kconfig/conf` and cannot build an aarch64 module) | `/root/nvdriver/kbuild` |
| Build command | `cd /root/nvdriver/checkout && make modules KERNEL_SOURCES=/root/nvdriver/kbuild` |
| Firmware pack, in use | `/usr/lib/firmware/nvidia-rs/580.178.04/gv100.fw` sha256 `681b0cee…` (85 records, 472,613 B) |
| Firmware pack, regen, held for comparison | `/tmp/gv100_regen.fw` sha256 `ff0f4eaa…` (81 records, 408,304 B) |
| Firmware pack, restore source | `/root/gv100_pack_681b0cee.fw` (byte-identical to in-use) |
| x86_64 donor driver (not used by this track) | `/root/donor-x86_64-580.178.04.run` |
| Built modules — `.ko` md5 history | `72785069…` (three-beat reset test), `4979ab65…` (start-write probe), `3db45981…` (placement / read-back probe; current source) |

## Fork (`/root/nvdriver/checkout`, `reports/`)

| Artifact | Path |
|---|---|
| Stock V100 MMIO trace + segment map | `reports/original-mmiotrace-b3-first/b3-bar0.txt`, `reports/original-trace-b3-segment-map.json` |
| Known-good same-driver trace (x86_64, A1.0) | `reports/hardware-first-open-b3-20261120T074603Z.json` |
| Firmware pack provenance | `reports/gv100-firmware-pack.json` |
| Closed-driver analysis notes (descriptor structure, evidence classes S/E/T) | `analysis/closed-driver-580/acr-load-implementation-notes.md` |

## Safety note that outlives the hunt log

The nvdriver project's `HANDOFF.md` documents GHES fatal-error incidents on 4× V100-SXM2 during
GV100 PMU `VOLT_SET_VOLTAGE` with stock 580.196.07 ucode — hardware was burned on the PMU/voltage
path. Do not touch PMU/voltage features on this card family. `[SOURCE]`

## Asset protection — one card, no spare, no support path

The card is a PCIe Tesla V100S 32 GB (`10de:1df0`), quoted at roughly **$1000** as of 2026-12-20
(statement relayed by lead, commit `5a275bb`; no primary record — the operator does not write in this repo
write in this repo). There is exactly one, no second unit, and no vendor support path for Volta — R580 is
the final branch for this silicon. A dead card ends the workstream, so these rules hold regardless of
what a diagnostic suggests and are not lifted by a "safe" or "reversible" tool flag:

- **Never flash, rewrite, dump-modify-write, or "recover" the card's VBIOS / option ROM.** Not as an
  experiment, not with a dump backup, not on the theory that a boot block will save us. The VBIOS
  axis stays open as a *hypothesis* and closes by reasoning or by a different card, never by writing.
- **No PMU, voltage, clock, or power-limit changes.** Read-only telemetry only (see above).
- **OCuLink is treated as non-hotplug.** Cable seating and removal only with the board powered down
  and its supply off; never re-seat "to try again" with power present.
- **Thermal oversight on any sustained load** — BAR0 `0x020460` is a working driverless temperature
  path (`bench/gpu-sampler.sh`); stop well before vendor limits, not at them.
- **Any step whose failure mode is "the card stops responding" needs a recovery story agreed with the
  operator before it runs**, and "we retry" is not a recovery story.

The host has its own hazard on this path: reading BAR0/PMC windows on an **unpowered** GPU faults and
reboots the machine (`arm64-nvidia-bringup.md` §4, reproduced 2026-12-20). That is a host-stability
rule, not a licence to probe unpowered blocks looking for hints.