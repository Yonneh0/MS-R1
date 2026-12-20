# VENDOR NVIDIA PLAYBOOK — what Minisforum publishes for a dGPU on MS-R1, and what it does / does not prove

Source of record, now on disk: `C:\Projects\minisforum-docs\MS-R1-Docs\PlayBook\MS-R1-How-To-Install-NV-Driver.md`
(upstream `minisforum-docs/MS-R1-Docs`). Read 2026-12-20. **Procedure NOT attempted on this board** — the
V100 front is driver stage 8 (ACR), not packaging (`arm64-nvidia-bringup.md`).

## What the guide says [VENDOR]

1. `apt autoremove cix-libglvnd` — the vendor GLVND package **conflicts** with the NVIDIA driver's GL libs;
   `systemctl stop gdm` before installing because the driver upgrades GPU libs.
2. Install **`cix-genksyms.deb`** (Google-Drive download in the guide) — CIX's kernel-module symbol
   generator, i.e. the piece that lets an out-of-tree `.ko` build against the vendor kernel.
3. Install NVIDIA's own **CUDA 12.8.0 sbsa** runfile (driver `570.86.10`) with the GL/drm pieces
   suppressed: `./cuda_12.8.0_570.86.10_linux_sbsa.run --no-opengl-libs --no-drm --no-install-libglvnd`.
4. `nvidia-smi` → the guide's own capture shows an **RTX 2000 Ada Generation at Bus-Id
   `00000000:C1:00.0`**, driver 570.86.10 / CUDA 12.8, "no running processes".
5. Guide's own caveat, in its words: NVIDIA's X11 support on this platform is "not stable" — the
   supported shape is **compute-only / headless**, which is exactly our target (`enable` the card, never
   the display).

## What it proves for us

- **A PCIe NVIDIA GPU at `C1:00.0` — i.e. downstream of PRC0, the same slot our V100 sits in — reaches
  `nvidia-smi` on this board with arm64 (`sbsa`) binaries.** Enumeration, BAR allocation, the arm64 driver
  plumbing and the vendor kernel's module-symbol story are all *solved upstream*. Our blocker
  (Volta stage-8 ACR never reaching `HALTED`) is a different failure with a different silicon generation.
  `[VENDOR]`
- Two concrete packaging facts we did not have: the **`cix-libglvnd` conflict** and the exact
  **`--no-opengl-libs --no-drm --no-install-libglvnd`** flag set. `[VENDOR]`
- We already hold the symbol package: **`ref/cix-genksyms.deb`** exists in this repo. Whether it is the
  same build the guide's Drive link serves is unverified — check `dpkg-deb -f ref/cix-genksyms.deb
  version` (and compare against the vendor link) before assuming. `[MEASURED: file present]`

## What it does NOT prove

- Not a Volta result, not an ACR result, not a PG500-216 result. Ada ≠ Volta on the bootstrap path; the
  healthy x86 reference in `arm64-nvidia-bringup.md` is the comparison that counts.
- The numbers inside the guide's `nvidia-smi` capture are not usable: it reports `590W / 60W` on an
  8 GB Ada card. Trust the **existence** of the working state, not the readouts. `[VENDOR, unreliable data]`
- Nothing about our 580.178.04 branch build, its ABI guard, or the `msr1-acr-optional` work.
