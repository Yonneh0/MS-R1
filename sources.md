# Source freshness log

Third-party repos this project depends on, checked on a schedule. One section per source.
**Rule: append dated entries under the section; never rewrite history.** The
`Freshness baseline:` line of a section is the only line that moves — it always describes the
state the working tree is currently built against, and each dated entry below records what moved
since the previous baseline.

Paths in this file are relative to this repo root unless they name another repo
(`../docs/…` = the fleet docs repo, `C:\Projects\docs`).

---

## nvdriver — https://github.com/nvdriver/nvdriver

The driver path for the V100 (`10de:1df0`) on this board: `nvidia_rs.ko`, clean-room-labelled Rust
(provenance caveat: `FACTS.md` §"Provenance caveat"). Working tree lives on the board at
`/root/nvdriver/checkout`, branch `msr1-acr-optional`; the mirrored clone on this workstation is
`nvdriver-msr1/nvdriver/` (gitignored, its own `.git`). Canonical bring-up record:
`docs/v100/arm64-nvidia-bringup.md`.

**Freshness baseline: upstream `e4159100d7148f62c53b6d48fc6e8174446b7f57` (2026-12-20T03:48:05Z,
"gv100: wake on the PWM rail cap when the PMU does not confirm the voltage (#1994)").** Verified
2026-12-21: `git merge-base --is-ancestor e4159100 HEAD` → true in the mirrored clone, and
`git rev-list --count e4159100..HEAD` → 35 (our local commits). No upstream commit newer than
`e4159100` is reachable from our branch, so the baseline is exact, not approximate.

Method (reproducible, no board contact): `git ls-remote` for refs → shallow fetch of `master`
(`git init` + `git fetch --depth=150 origin master`, done 2026-12-21 in
`C:\Projects\TEMP\nv-upstream-check`) → `git log`/`git diff` over
`<baseline>..<master HEAD>`. Releases/tags also read from `api.github.com/repos/nvdriver/nvdriver/releases`.

### 2026-12-21 — weekly (first check; baseline established above)

**Upstream HEAD 16706e9c (2026-12-21T13:37:29Z), 59 commits over the baseline. Verdict: MATERIAL —
read before the next build.**

1. **Releases / tags: nothing new.** Latest release is still **v0.4.0 (2026-12-17T01:58:12Z)**,
   which predates our baseline; tags `v0.1.0 … v0.4.0`, no new tag. So we are not behind a release —
   we are behind `master` by 59 commits.
2. **Volta / GV100: 13 of the 59 commits land in exactly the subsystem our rated-clock question
   hangs on** (PMU V/F, VBIOS clock/rail decoding, HBM, GV100 IRQ). The cluster (all 2026-12-20):
   `#2070` decode GV100 VBIOS `CLK_PROG 1.0` master ratios by domain · `#2073` `VfCurveProfile`
   board V/F guardrails · `#2078` bound optional NVDEC boot, retire the PMU startup budget ·
   `#2077` service a pending PMU HALT even when dispatch fails · `#2081` decode the default GV100
   LOGIC-rail PWM device from VBIOS · `#2084` cached-GPIO `PwmSource` resolution + PMU period
   bounds · `#2085` cross-check PMU voltage readings against settled VID0 PWM samples ·
   `#2087` reject truncated PMU replies · `#2106` compute GV100 **fabric** clock targets from board
   ratios and rail limits · `#2108` protect voltage-rail status storage until cancellation retires ·
   `#2117` new `docs/gv100-fabric-clocks.md` (the 7.5 MHz grid + rounding: whole-MHz floor before
   follower quantization) · `#2160` report stock max supported page size on Maxwell/Pascal/Volta ·
   `#2067` suppress routine GV100 software-method IRQ notes while preserving faults.
   *Against our gap list:* `FACTS.md` §"Divider map" still holds — upstream has **not** published a
   result against `NV_ERR_NOT_SUPPORTED` from PMU VOLT, and the docs still say auto open-loop GPC is
   capped at **1290 MHz** with `v100_p0_gpc_ndiv=190/204` (1425/1530) or `nvdriver-tune` as the
   explicit route. What changed is that the V/F + rail + fabric path was substantially reworked and
   is now board-ratio-driven, so the 1380 MHz question has to be re-measured against a tree that
   includes these, not the `e4159100` build.
3. **Behaviour change that bites benching (new text in `docs/v100-notes.md`, from `#2082`):** a live
   `v100_hbm_ndiv` sysfs write is applied **only on an organically idle 1 Hz tick** (zero GR/FB
   activity, no concurrent RMAPI/NVML allocations). Under sustained load or NVML polling the write
   does not take effect — set it **at module load** in `/etc/modprobe.d/` for a deterministic clock.
   Also: a downward write only supersedes a pending ECC backoff when it reaches or beats the required
   safety rung. → Any "restore spec 1107 MHz (`ndiv=82`)" step in our bench plan must be a load-time
   parameter, not a runtime write, and a bench that polled sysfs and saw the value change has to be
   re-read for which clock actually ran.
4. **aarch64 / ARM64 PCIe:** no change to the non-coherent DMA path we depend on. `dma_adapter.c`
   `NV_RS_DMA_MAX_BYTES` 64 MiB → **256 MiB**, driven by the new GB20B `ZERO_FB` GSP heap — harmless
   for us (Volta has FB), no interface change. The GSP `SET_SYSTEM_INFO` / ARM64 ACPI-default work in
   this range is GSP-only (Turing+) and does not touch pre-GSP Volta. `extract_gv100_firmware.py` and
   the GV100 firmware pack are **untouched**.
   - **`docs/KERNEL_COMPAT.md` gained a new "ARM64 shadow call stack builds" section**: when the
     kernel has `CONFIG_SHADOW_CALL_STACK=y`, the Rust core must reserve **x18**, which requires
     `rustup component add rust-src` and a one-time
     `RUSTC_BOOTSTRAP=1 cargo -Zbuild-std=core build --locked --release --target aarch64-unknown-none -p nv-rs-abi`
     cache from the repo root; a missing cache entry now **stops the build**. *Verify on the board*
     (`grep SHADOW_CALL_STACK /boot/config-6.6.10-cix-build-generic`) before the next build: our own
     gate run reported "no x18 clobber under SCS" while precompiled-libcore x18 lines are known to
     trip that check elsewhere, which suggests the CIX config does not enable SCS — unproven, so
     check rather than assume.
   - **Our open blocker is still open, and now independently documented upstream.** The gate in
     `tools/check_kernel_module.py` (`no_Rust_object_calls_to_memcpy_memset_memmove`) is **unchanged**
     in this range — the arm64 `-C target-feature=-neon` lowering to `memcpy/memmove/memset`
     (`docs/v100/upstream-issue-arm64-memcpy-gate.md`) still fails it. But the new
     `docs/FIELD-REPORT-gb20b-dgx-spark.md` §4.2 lists, as upstream's *own* open ARM64 gate items,
     exactly (a) large struct copies lowered to `bl memcpy/memset/memmove` under
     `aarch64-unknown-none -C target-feature=-neon` and (b) five unreachable `x18` lines in
     precompiled `libcore`. That is corroboration from a second aarch64 platform, not a fix — it
     strengthens the issue text (quote it) but the exemption is still ours to obtain or work around.
     The one real gate change here is `no_ARM64_x18_clobber_under_scs`, now permissive of the standard
     link-register push/pop through x18.
5. **Install / firmware-extraction workflow: no change to our path.** Root `install.sh` untouched.
   The churn is desktop/display boot tooling: `tools/install_desktop_boot.sh` (+131),
   `tools/uninstall_desktop_boot.sh`, `tools/bind_dev_nodes.sh`, `tools/reload_stage1.sh` — now
   honouring kernel `DeviceFile{UID,GID,Mode}` from `/proc/driver/nvidia/params`, fail-closed, and
   `make modeset-bridge NV_RS_MODESET_RELEASE=615.71.09` selects a profile's stock `nvidia-modeset.ko`.
   *Watch item, not a defect:* if a future board step creates `/dev/nvidia*` nodes through
   `tools/bind_dev_nodes.sh`, node ownership/mode now follows the kernel params instead of 0666.
6. **Known-gap bookkeeping:** nothing in this range closes non-coherent DMA or Xid handling for
   Volta (`gsp_event` decoding is GSP-only; `#2067` is GV100 IRQ-note suppression). New
   `docs/STOCK_DIVERGENCES.md` ledger (`SD-<n>` ids, SD-1…25 reserved) — useful as a first stop when
   an upstream behaviour looks wrong on our card. `docs/PARITY_AND_UNLOCKS.md` documents that the
   **native** modeset/DRM stack refuses `dma_buf_vmap()`/sg-table for video-memory PRIME exports
   (`-EOPNOTSUPP`) where stock hands out the WC BAR1 mapping: display/importer path only, but it
   forecloses any plan that reads an imported V100 buffer from a CPU kernel mapping.
7. **Housekeeping:** `MILESTONES.md` exit criteria now cite AGENTS §1.5 (was §1.4); hwmon live poll
   reads from the RUSD buffer in 615 mode, offline only, "not yet run on hardware".

The baseline is pinned to `e4159100`; the baseline line does not move this week, because our branch
is still on it — the 59 commits are unreconciled upstream work, not our build state.
`../docs/hardware/R1.md` carries no nvdriver swap-plan claim (the driver-plan content lives in
`docs/v100/driver-plan.md`), so there was no claim to rewrite in place. Nothing on the board was
touched; no build or reflash was implied.

### 2026-12-25 — recheck against the local upstream clone

The upstream history is local: `temp/nvdriver` (branch `master`, tip `98c50c99`, `origin
https://github.com/nvdriver/nvdriver`); the rb2 work branch lives in `temp/nvdriver-rb-lead`
(`rb2 = f88adfb9`, `golden-rb2 = c7a30a06` = rb2 + 1 diagnostic commit). `git rev-list --count
e4159100..master` = **764** unreconciled upstream commits at this recheck — a count of the upstream
tree, not of our build state, which is still on the baseline.

Volume worth naming for the GV100 lane (subjects as upstream states them): `341e9d14` read the
V/F curve of a GV100's own VBIOS; `60da0041` retry the GV100 voltage raise after a lost command;
`9a4cba28` raise the rail before a clock above 1290 MHz; `0b73bf0a` confirm the startup voltage and
its restore from the PWM registers; `e25cdaec`/`994d34fa`/`8d2d3377` HBM precharge and step rules;
`6d68737e` record why the PMU's power policies are not started on GV100; `5a607bff` a GV100 that is
alone gets no NVLink PLL or PHY start; `14566e5c` drop a PBDMA method that raised an error;
`6b5e116c` `acr_unload`: keep two PMU flags when a launch fails part-way; `931b35bd` repeat a Falcon
promotion with the VA it was sent with.

The PMU **PreOS** pair is *not* a fix for a bring-up halt: `d2d43f8c` (start the ROM's PreOS image
on a GV100 PMU) and `c6cf0f27` (stage it in `devinit_bringup`) both say in their own commit messages
that nothing calls the new functions, and `d2d43f8c` scopes it to stock's PMU *PostUnload*
(`_nv052515rm`) — the fan running with no driver attached `[SOURCE]`.

New upstream documents that constrain GV100 work and were not previously read here:
`docs/STOCK_DIVERGENCES.md` (the `SD-<n>` ledger), `docs/gv100-cold-devinit-admission.md`,
`docs/gv100-fabric-clocks.md`, `docs/v100-notes.md`, `docs/FIELD-REPORT-v100-sxm2.md` and
`docs/FIELD-REPORT-v100-sxm2-stock-baseline.md`. No tree on any host was modified by this recheck;
no build or reflash was implied.
