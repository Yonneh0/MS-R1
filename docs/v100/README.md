# `docs/v100/` — Tesla V100 / GV100 on R1

> **STATUS — re-measured 2026-12-22T18:20Z: the card is docked and enumerated; the blocker is driver
> init, not seating.** The earlier sentence here ("currently physically disconnected") was true when it was
> written and is now stale: `lspci -d 10de:` → `0001:c1:00.0 GV100GL [Tesla PG500-216]`, BAR1 32 GiB
> allocated at `0x1800000000`, `LnkSta` Gen3 **x4**, `Kernel driver in use: nvidia`. What blocks this shelf
> is the proprietary driver's adapter init — `NVRM: Chipset not recognized (vendor ID 0x1f6c, device ID
> 0x0001)` → `RmInitAdapter failed!`, so `nvidia-smi` reports "No devices were found" — and the
> `nvdriver` / `nvidia_rs.ko` path that replaces it (`FACTS.md` §8).
> **Before acting on any state sentence in this shelf, run `lspci -d 10de:`.** This dossier is **not
> retired** — it is the research record. Do not delete or mark dead.

## The open TODO (what unblocks this shelf)

1. **PCIe bifurcation on R1** — the blocking item. See [`../pcie/bifurcation.md`](../pcie/bifurcation.md)
   and [`../pcie/bifurcation-impl.md`](../pcie/bifurcation-impl.md) (the 2nd-V100 / width plan).
2. **Re-attach** — the card needs Q3 firmware to host its 32 GiB BAR1, and Q3 is now installed
   (**PMCF v3.1 / 3532**, restored by the 2026-12-22 recovery re-flash); the remaining blockers are PCIe
   bifurcation and re-seating the card. See [`q3-playbook.md`](q3-playbook.md) and
   [`enable-options.md`](enable-options.md).
3. **Driver bring-up** — once connected: the stage-8 ACR / **BAR2 aperture data path** is the known
   failure locus; no CUDA run has ever happened on this card. See
   [`arm64-nvidia-bringup.md`](arm64-nvidia-bringup.md) §2–§4.

## What is here (by subject)

| Subject | File |
|---|---|
| **Driver bring-up state / failure locus** (the main dossier) | [`arm64-nvidia-bringup.md`](arm64-nvidia-bringup.md) |
| PCIe topology, PRC0, window arithmetic | [`pcie-topology.md`](pcie-topology.md), [`enable-options.md`](enable-options.md) |
| Q3 firmware playbook + kernel paths | [`q3-playbook.md`](q3-playbook.md), [`q3-kernel-paths.md`](q3-kernel-paths.md) |
| Driver plan / adaptation / capability | [`driver-plan.md`](driver-plan.md), [`driver-adapt.md`](driver-adapt.md), [`volta-capability.md`](volta-capability.md) |
| Benchmarks (CPU-control matrix; §5.1) | [`cuda-build-bench.md`](cuda-build-bench.md) |
| Vendor / field playbooks | [`vendor-nvidia-playbook.md`](vendor-nvidia-playbook.md), [`heymeco-field-report-draft.md`](heymeco-field-report-draft.md), [`package-ready-checklist.md`](package-ready-checklist.md) |
| Upstream issue drafts | [`upstream-issue-arm64-memcpy-gate.md`](upstream-issue-arm64-memcpy-gate.md), [`upstream-issue-stuck-refcount.md`](upstream-issue-stuck-refcount.md) |
| OS / survival / USB4 | [`armbian-session-pack.md`](armbian-session-pack.md), [`boot-survival-kit.md`](boot-survival-kit.md), [`usb4-egpu.md`](usb4-egpu.md) |
| `maintainer-package/` | HeyMeco maintainer submission |
| `_ref/` | reference extracts (see `_ref/`) |

Closed-driver analysis corpus (separate, first-class): [`../nvdriver-msr1/`](../nvdriver-msr1).
