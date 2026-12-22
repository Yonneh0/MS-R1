# Lost / possibly-unapplied llama.cpp optimizations — INVESTIGATION OPEN

> **Status: `INVESTIGATION OPEN - inventory being compiled from repo patches/ by another agent; do not cite this file as a finding.`**

This stub records **only what is known and unknown** about a suspected gap in the current llama.cpp
tree. It invents **no** patch names, **no** SDK names, and **no** numbers. Its whole value is stating
the gap honestly until the inventory lands.

## Known

- **Recollection (unverified — no artifact in repo):** the machine is recalled to have produced
  dramatically better llama.cpp numbers at some earlier point, when the NPU and other kernel patches
  were in play. This is a recollection, not a measurement held in this repo.
- The current tree is `build-cpu` (b13150 / `ea4b00caf`) — i.e. a **CPU** build.
- An `aipu` kernel module exists on the box as **source / DKMS**, while the other vendor modules are
  **binary-only**.

## Unknown — explicitly unknown (do not fill in by guessing)

- **Which patches existed** — neither the NPU-path patches nor the kernel patches are identified here.
- **What the NPU path was** — backend? out-of-tree module? a NEURON-SDK-style stack? None of these is
  confirmed; they are listed only as open possibilities, not findings.
- **Which kernel patches contributed**, and what each did.
- **What the actual numbers were** — the "dramatically better" throughput is unquantified in this repo.
- **Whether the current `build-cpu` tree is missing any of it** — unknown; that is the question the
  inventory is meant to answer.

## Status

`INVESTIGATION OPEN - inventory being compiled from repo patches/ by another agent; do not cite this
file as a finding.`
