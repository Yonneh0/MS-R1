# VENDOR NVIDIA PLAYBOOK — what Minisforum publishes for a dGPU on MS-R1, and what it does / does not prove

Source of record: Minisforum's published MS-R1 documentation package, `MS-R1-Docs/PlayBook/MS-R1-How-To-Install-NV-Driver.md`.
**That package is not vendored here**: the local path this line used to cite
(`C:\Projects\MS-R1\minisforum-docs\...`) does not exist in this repo or anywhere under `C:\Projects`, so the
citation resolved against nothing. Read 2026-12-20; what the playbook says and does not prove is recorded in
this note, which therefore stands on its own. Re-fetch from Minisforum if the document itself is needed.
**Procedure NOT attempted on this board** — the
V100 front is driver stage 8 (ACR), not packaging (`arm64-nvidia-bringup.md`).

## What the guide says [VENDOR]

1. `apt autoremove cix-libglvnd` — the vendor GLVND package is stated to **conflict** with the NVIDIA driver's GL libs;
   `systemctl stop gdm` before installing because the driver upgrades GPU libs.
2. Install **`cix-genksyms.deb`** (Google-Drive download in the guide) — CIX's kernel-module symbol
   generator, i.e. the piece that lets an out-of-tree `.ko` build against the vendor kernel.
3. Install NVIDIA's own **CUDA 12.8.0 sbsa** runfile (driver `570.86.10`) with the GL/drm pieces
   suppressed: `./cuda_12.8.0_570.86.10_linux_sbsa.run --no-opengl-libs --no-drm --no-install-libglvnd`.
4. `nvidia-smi` → the guide closes with an **example `nvidia-smi` capture** (RTX 2000 Ada Generation at
   `00000000:C1:00.0`, driver 570.86.10 / CUDA 12.8). **This is the vendor's own illustration: machine
   unrecorded, hardware never present in our fleet, and the capture carries impossible readouts
   (`590W / 60W` on a 60 W-class card). Treat it as marketing-grade, not as a field report.**
5. Guide's own caveat, in its words: NVIDIA's X11 support on this platform is "not stable" — the
   supported shape is **compute-only / headless**, which is exactly our target (`enable` the card, never
   the display).

## What it proves for us

- **Nothing about our board.** The guide makes no verifiable claim about any machine we can reach. Its
  `C1:00.0` bus-id matching our layout is a consequence of the Q3 bus-numbering, not evidence that a GPU
  ever ran in our slot on stock driver. No inference from this document may cite our hardware. `[VENDOR, unverified]`
- Two concrete packaging facts we did not have: the **`cix-libglvnd` conflict** and the exact
  **`--no-opengl-libs --no-drm --no-install-libglvnd`** flag set. `[VENDOR]`
- The guide is compute/headless-shaped (`--no-drm`, "X11 not stable") — consistent with, but not proof of,
  the compute-only target this campaign already uses.
- We already hold the symbol package: **`ref/cix-genksyms.deb`** exists in this repo. Whether it is the
  same build the guide's Drive link serves is unverified — check `dpkg-deb -f ref/cix-genksyms.deb
  version` (and compare against the vendor link) before assuming. `[MEASURED: file present]`

## What it does NOT prove

- Not a Volta result, not an ACR result, not a PG500-216 result. Ada ≠ Volta on the bootstrap path; the
  healthy x86 reference in `arm64-nvidia-bringup.md` is the comparison that counts.
- Every number and every device inside the guide's capture is unusable (impossible power field; no
  recorded host). Even the existence of the "working state" is a vendor assertion.
- Nothing about our 580.178.04 branch build, its ABI guard, or the `msr1-acr-optional` work.
