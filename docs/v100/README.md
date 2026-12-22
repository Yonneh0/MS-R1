# `docs/v100/` — Tesla V100 / GV100 on R1

> **STATUS: BLOCKED — pending PCIe bifurcation on R1.** The GV100 is a card that is owned and intended for use. It is **currently physically disconnected** because PCIe bifurcation on R1 does not
> work yet. Making bifurcation work so the card can be re-connected is the **open, active workstream**
> that unblocks everything here. This dossier is **not retired** — it is the research record for when
> the card goes back in. Do not delete or mark dead.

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
