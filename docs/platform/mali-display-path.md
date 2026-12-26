# Mali → display path: can the vendor stack scan out to `linlon_dp`?

Offline crux analysis for task-5 (task-5 stays unclaimable while blocked on task-4; this is
the offline half the lead pointed at). Question: can `/opt/cixgpu-pro`'s `libmali` render to
something `linlon_dp` (CIX's Type-C/DP display stack) can scan out — or does that require
the panthor/mainline path? Answered from userspace layout, module symbol surfaces, and the
existing display audit; no board writes, no module loads.

**Verdict: the vendor stack is architecturally complete for GPU→display scanout — kernel
display side has PRIME/dma-buf import, userspace side has EGL+GBM over Mali memory. What is
missing is wiring and runtime verification, not capability. The kbase-vs-panthor question
does NOT gate scanout: the import happens on the display side and is producer-agnostic.**

## 1. Userspace: the render half exists

`/opt/cixgpu-pro/lib/aarch64-linux-gnu/` (factory image, Oct 2025) ships `[MEASURED]`:

| file | size | role |
|---|---|---|
| `libmali.so.0.53.0` | 63.6 MB | unified DDK blob (r53p0 userspace; `valhall` build marker in strings) |
| `libgbm.so.1.0.0` | 68 KB | GBM implementation — full modern BO API: `gbm_bo_create_with_modifiers2`, `gbm_bo_get_fd`, `gbm_bo_get_fd_for_plane`, per-plane stride/offset/modifier. Self-contained DRM access (NEEDED: `libudev`, `libc` only — no libdrm; contains a `card[0-9]*` open pattern) `[MEASURED]` |
| `libEGL_cix.so.1.4.0` | 67 KB | CIX EGL wrapper (NEEDED: `libc` only) `[MEASURED]` |
| `libOpenCL.so.1.0.0` | 133 KB | the OpenCL shim from the segfault report |

`libmali` strings expose `EGL_KHR_platform_gbm` (plus Wayland platforms) and Mali
dma-buf integration properties (`dma_buf_legacy_compat`, `dma_buf_map_on_demand`)
`[MEASURED]`. So: EGL-over-GBM rendering into Mali-backed, fd-exportable buffers is a
supported configuration of this blob.

**Gap — wiring:** the box's only registered EGL ICD is `50_mesa.json`
(`/usr/share/glvnd/egl_vendor.d/`); `libEGL_cix` is **not** registered `[MEASURED]`. The
running session is a GNOME **Wayland** one (LightDM autologin; GDM is installed but starts no
server — `display-bringup.md` §"Display manager"). The CIX EGL
path needs the same kind of shadowing/registration treatment the OpenCL shim already has
(`docs/platform/opencl-mali-on-the-r1.md` §2).

## 2. Kernel display side: `linlon_dp` HAS the import machinery

Symbol surface of `linlon-dp.ko` (4.6 MB, ARMChina, "Linlondp KMS driver", GPL v2)
`[MEASURED]` — defined:

- GEM/fb: `linlondp_gem_dma_dumb_create`, `linlondp_fb_create`, `linlondp_fb_create_handle`,
  `linlondp_fb_destroy`, `linlondp_fb_funcs`, `linlondp_fb_check_src_coords`
- format awareness: `linlondp_get_afbc_format_bpp`, `linlondp_fb_is_layer_supported`,
  `linlondp_fb_get_pixel_addr` — **AFBC** (ARM Frame Buffer Compression) handling: the
  display hardware is built to scan out Mali-style compressed surfaces `[INFERRED from names]`
- full atomic KMS: crtc/plane/connector atomic helpers, `linlondp_wb_connector_mode_valid`
  (writeback connector), `linlondp_mode_config_funcs/helpers`

Undefined imports — the decisive list `[MEASURED]` (`nm -u`):

- **`drm_gem_dma_prime_import_sg_table`** — the DMA-helper PRIME import entry: linlon wires
  external dma-buf import into its GEM objects `[INFERRED: this function's only purpose is
  dma-buf import; a reference in a DRM driver is its `.gem_prime_import` wiring]`
- `drm_gem_dma_dumb_create_internal`, `drm_gem_handle_create`, `drm_gem_object_lookup`,
  `drm_gem_mmap`, `drm_gem_object_free` — GEM handle/lookup/mmap machinery
- `drm_fb_dma_get_gem_obj`, `drm_framebuffer_init/cleanup`, `drm_helper_mode_fill_fb_struct`
  — framebuffer construction off GEM objects
- `drm_fbdev_generic_setup`, `drm_fb_helper_lastclose` — fbdev emulation (the `enable_fb`
  knob's implementation)

`trilin-dpsub.ko` (the DPTX connector/encoder side) is connector/MST/EDID/HDR work only —
no GEM involvement, as expected; buffer import lives on the KMS card side (linlon).

**Reading:** a Mali-rendered dma-buf can, in principle, be imported by linlon as a framebuffer
and scanned out through the atomic KMS path. The AFBC helpers say the hardware was designed
for exactly this. Caveat: symbol presence is strong evidence, not a runtime proof — the
board-window test below is what closes it.

## 3. The panthor question, answered directly

Task-5 framed the choice as "vendor kbase blob vs panthor+DRM integration". For **scanout**
that framing is a false dichotomy:

- The import/scanout machinery is on the **display** side (linlon), and it accepts any
  dma-buf producer. Swapping the GPU kernel driver (vendor `mali_kbase` ↔ mainline panthor)
  does not change it. `[INFERRED from §2]`
- Panthor would not remove the need for linlon import support; it would still need a
  dma-buf producer on the other end. And panthor for this GPU requires a mainline-era kernel
  (6.18 class; `docs/platform/kernel-upgrade.md`) — a different world from the 6.6.10 vendor
  kernel this board runs, with its own bring-up cost.
- What panthor *would* change is compute-side standards (DRM/GEM semantics, the r63p0-series
  features noted in `kernel-upgrade.md`) — irrelevant to the display question.

So: **the vendor stack is the right stack to pursue for display**, and the open work is
wiring + verification, not a driver swap.

## 4. What is actually missing (ranked)

1. **EGL wiring** — register/steer EGL to the CIX path (ICD json or LD shadowing like the
   OpenCL shim), or drive GBM directly from a test program. Without it nothing renders.
2. **Runtime proof of the import path** — board window test (below). Symbol evidence is
   strong; modifier/format negotiation (AFBC vs linear, `gbm_bo_create_with_modifiers2`
   against linlon's accepted formats) is unverified.
3. **The physical link** — resolved, and it was never the blocker: both Type-C sockets train
   and scan out unassisted at boot (`Alt Mode:DP` → `mux_set mode: 6` → `main link training
   done`), and HDMI is driven by Linux too. No cold-attach requirement, no `enable_fb=1`
   trick — `video-stack.md` §1-§2. What remains below is purely the **GL/import** question.
4. The compositor is **not** missing — a GNOME **Wayland** session runs on this board
   (LightDM autologin, `user-session=gnome-wayland`) and already does atomic modeset + scanout
   on two outputs. Direct KMS (`modetest`) is still the right tool for isolating P3.

## 5. Board-window test plan (for when a window is posted)

1. Wire EGL (or skip EGL): smallest useful proof is a GBM buffer from `libgbm` +
   `libmali`, fd handed to linlon via `DRM_IOCTL_MODE_ADDFB2` (dma-buf) on card3 (DP-3/HDMI) or
   card1 (DP-2/Type-C), atomic-commit a plane, pattern visible on the monitor. `modetest` alone
   does not test import; a ~100-line C test does.
2. Success/failure is binary and logged: ADDFB2 accepted (import works → stack complete)
   vs rejected with errno (format/modifier mismatch → the AFBC negotiation question becomes
   the follow-up; linear-only fallback may exist via `gbm_bo_create` without modifiers).
3. Hazards: none of this touches `mali_kbase` load state beyond what the shim window
   already covers; no `rmmod linlon_dp` ever (pstore-proven oops, `video-stack.md` §5) — use
   platform `unbind`/`bind` to re-probe a port. No cold-attach requirement (see §4 item 3).

## 6. Scanout prerequisites — measurement checklist

Each prerequisite, how it is measured, and its current evidence status
(**evidenced** = measured on this board; **assumed** = plausible from static evidence
only). Order of attack: P1 first (without a trained link nothing downstream is
observable), then P2 (independent of the GPU), then P3+P4 together (import+render
pair), P5 last. Every variant that touches linlon configuration is boot-time only via
the TEST slot (`set default=5`, `panic=20`; see boot-chain.md); no `rmmod`.

| # | Prerequisite | How measured | Status |
|---|---|---|---|
| P1 | Type-C link trains (HPD + EQ + EDID) | `dmesg` HPD/`chanel_eq_ok` lines; `/sys/class/drm/card1-DP-2/{status,edid}`; connector `link-status` property | **Evidenced working** 2026-12-22: trains `rate:270000 lanes:4` on DP-2 and `540000 lanes:2` on HDMI, both `connected`/`enabled`, 256 B EDID, and DRM debugfs maps each to a live `crtc-0`. The old `chanel_eq_ok[0]` warm-plug story is dead |
| P2 | KMS modeset on card3 | `modetest -M linlondp` list + commit; connector state transitions | **Evidenced** 2026-12-22: modeset + atomic commit + scanout happen on card1/DP-2 and card3/DP-3 in the running Wayland session (connector→crtc mapping live in debugfs). Only *external dma-buf* commit is still unproven — that is P3 |
| P3 | linlon imports an external dma-buf as fb (PRIME) | `DRM_IOCTL_MODE_ADDFB2` with a mali-exported dma-buf fd on card3 → valid fb id (small C test, or strace a compositor) | **Assumed** — kernel-side wiring evidenced (§2: `drm_gem_dma_prime_import_sg_table` + GEM handle machinery imported); runtime unproven |
| P4 | libmali renders into an importable BO (GBM/EGL) | `gbm_bo_create_with_modifiers2` → `gbm_bo_get_fd` → EGL render → fd importable as fb | **Assumed** — `EGL_KHR_platform_gbm` + vendor libgbm present (§1); negotiation unproven |
| P5 | Flip works with a rendered buffer | `DRM_IOCTL_MODE_PAGE_FLIP` / atomic commit with the fb; flip-event count via event consumer | **Assumed** |

Note on P2's evidence: the Dec-18 `modetest` run was **list-only** (no commit) on card0/DP-1.
It is superseded: as of 2026-12-22 the compositor performs modeset + commit + scanout on both
DP-2 and DP-3 every boot, so the driver surface is proven end to end for its own buffers. The
open question is narrowed to P3 — whether a **mali-exported** dma-buf is accepted as an fb.

## Evidence pointers

- `/opt/cixgpu-pro` layout, lib strings, NEEDED entries, `nm -u`/symbol surfaces: this
  analysis's read-only probes, 2026-12-20 (board `192.168.1.209`; outputs retained in the
  session, re-runnable: `ls /opt/cixgpu-pro/lib/aarch64-linux-gnu/`, `strings libmali*`,
  `objdump -p libgbm*`, `nm -u linlon-dp.ko`).
- `docs/platform/video-stack.md` — display audit (card map, Type-C link status, rmmod
  hazard, enable_fb knob).
- `docs/platform/kernel-upgrade.md` — panthor/mainline kernel context.
- `docs/platform/opencl-mali-on-the-r1.md` — the shadowing pattern the EGL wiring would
  follow.
- Task-5 description (shared board) — full R0–R4 sequence this analysis feeds.
