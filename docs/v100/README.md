# `docs/v100/` — Tesla V100 / GV100 on R1

> **STATUS — card on the bus; blocked on driver init, not on seating.** `lspci -d 10de:` → `0001:c1:00.0`
> GV100GL, 32 GiB BAR1, `LnkSta` Gen3 x4, `Kernel driver in use: nvidia` — but `Chipset not recognized
> (vendor ID 0x1f6c, device ID 0x0001)` → `RmInitAdapter failed!`, so `nvidia-smi` reports no device. The way
> forward is `nvdriver` / `nvidia_rs.ko` (`FACTS.md` §8). **Run `lspci -d 10de:` before trusting any state
> sentence here.** Not retired — this is the research record; do not delete or mark dead.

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
| Q3 firmware playbook + kernel paths | [`q3-playbook.md`](q3-playbook.md), [kernel-upgrade](../platform/kernel-upgrade.md) |
| Driver plan / adaptation / capability | [`driver-plan.md`](driver-plan.md), [`driver-adapt.md`](driver-adapt.md), [`volta-capability.md`](volta-capability.md) |
| Benchmarks (CPU-control matrix; §5.1) | [`cuda-build-bench.md`](cuda-build-bench.md) |
| Vendor / field playbooks | [`vendor-nvidia-playbook.md`](vendor-nvidia-playbook.md), [`heymeco-field-report-draft.md`](heymeco-field-report-draft.md), [`package-ready-checklist.md`](package-ready-checklist.md) |
| Upstream issue drafts | [`upstream-issue-arm64-memcpy-gate.md`](upstream-issue-arm64-memcpy-gate.md), [`upstream-issue-stuck-refcount.md`](upstream-issue-stuck-refcount.md) |
| OS / survival / USB4 | [`armbian-session-pack.md`](armbian-session-pack.md), [`boot-survival-kit.md`](boot-survival-kit.md), [`usb4-egpu.md`](usb4-egpu.md) |
| `maintainer-package/` | HeyMeco maintainer submission |
| `_ref/` | reference extracts (see `_ref/`) |

Closed-driver analysis corpus (separate, first-class): [`../../ops/nvdriver-msr1/`](../../ops/nvdriver-msr1).
