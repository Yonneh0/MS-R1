# GV100 PCIe (10de:1df0) stage-8 ACR load times out (NV_ERR_TIMEOUT) at A1.0 stepping identical to a 10de:1db5 that completes on a different host and build — and a failed first open pins the module refcount

*Target repo: nvdriver/nvdriver. Logs available on request.*

## What this report covers — and what it deliberately does not claim

Two defects, one platform:

1. **Deterministic stage-8 ACR timeout.** On our card, bring-up stage 8 (OBJACR load
   on SEC2/PMU) times out every time: `41430030 = 0x65` (`NV_ERR_TIMEOUT`) after a
   ~4.1–4.3 s poll stall. A reference GV100 (`10de:1db5`) at **identical A1.0 stepping**
   completes stage 8 — on a different host architecture and driver build; its first-open
   trace ships with the repo.
2. **Refcount leak on failed first open.** After that failure, `/sys/module/nvidia_rs/refcnt`
   stays at 1 with no holders; `rmmod` is impossible until the PCI device is unbound
   via sysfs. Every retry therefore costs a detach-or-reboot.

**Silicon identity, up front, because it bounds what we claim:**

| | Our card | Reference |
|---|---|---|
| Device | `10de:1df0`, model string "Tesla PG500-216" (V100S PCIe 32 GB class), PCI rev a1 | `10de:1db5` V100-SXM2-32GB |
| Stepping | A1.0 — `PMC_BOOT_0 = 0x140000a1`, `PMC_BOOT_42 = 0x140a1000` | A1.0 — the working reference trace reads identical `PMC_BOOT_0`/`PMC_BOOT_42` |
| Host | aarch64 SoC (CIX CP8180), kernel 6.6.10-cix-build-generic, arm-smmu-v3, no BTI | x86_64 Ubuntu |
| Link | Gen3 ×4 as wired (OCuLink dock; card `LnkCap` is ×16) | — |
| Driver | `nvidia_rs` **0.4.0**, srcversion `EB9713E6807FDC0B705584C`, `ARCH=arm64`, pre-GSP path | `nvidia_rs` module sha256 `cde5dc27…`, against stock `580.178.04` |

Two notes on what we can and cannot claim. **What we ran:** `nvidia_rs` version `0.4.0`, srcversion `EB9713E6807FDC0B705584C`, md5 `e8efce54…`, built from a local branch carrying our diagnostic additions; the logic quoted here is unchanged between that tree and `ca94124c`, which is where the line numbers come from. **What co-varies:** host architecture (aarch64 vs x86_64), driver build (our local branch vs theirs), and kernel generation (6.6.10-cix vs 5.15.0) differ together between our setup and the reference, so we cannot isolate a single cause and do not claim to — the one axis we hold fixed is stepping. If it would help close the loop, we can re-run against a clean `ca94124c` build or publish the diagnostic branch, on request.

Same GV100 die family, different board variant, **identical stepping**. A host-side or
driver-path defect reproduces across variants; a power/strap/VBIOS-dependent one may not.
We are not claiming a silicon difference — stepping matches on both sides. The axes that
actually differ are host architecture and board/dock path (plus firmware-pack lineage,
below).

## Defect 1 — deterministic stage-8 ACR timeout

Bring-up completes stages 0–7 clean. Stage 8 (`bringup=8`, OBJACR Load/Unload on
SEC2/PMU), first open of the direct GPU node:

```
bringup note 41430024 007fdf79
bringup note 41430025 007fdf78
[~4.1–4.3 s poll stall]
bringup note 41430030 00000065      <- NV_ERR_TIMEOUT (nvdec_hs_run.rs:75)
bringup note 41430033 00000007      <- failure-only; absent from the working trace
bringup note 41430034 1fec9ff1      <- failure-only; PMC_ENABLE after the post-failure SEC2 stop
bringup note 41430001 ffff0004      <- stage failed (terminal)
open returns EIO (errno 5)
```

Your own `reports/hardware-first-open-b3-20261120T074603Z.json` records a first-open on
the working GV100 system (`0000:b3:00.0`). Note-for-note:

- **Identical up to the divergence:** `41430024 007fdf79`, `41430025 007fdf78` on both.
- **Divergence at `41430030`:** working system `00000000`; ours `00000065` after the stall.
  The working trace completes (stage marked "completed: load, then unload"); ours never does.
- **Terminal status:** ours `41430001 ffff0004`; working system `41430001 00080000`.

The SEC2-falcon completion wait is `flcn::wait_halt_for` (`nvdec_hs_run.rs:761-776`),
invoked at `acr_load.rs:1034` immediately after the `CPUCTL_STARTCPU` write. It re-reads
**only `CPUCTL` (falcon+0x100) for the `HALTED` bit (0x10)** plus the deadline — it never
reads `IRQSTAT` or `REG_DC`. **This is the wait that timed out**, returning `0x65`
(`NV_ERR_TIMEOUT`, logged as bringup note `41430030`). The `IRQSTAT`-bit-3 /
`REG_DC`-state==5 (request) and `REG_DC & 0x7000 == 0` (non-request) criteria belong to a
*different*, earlier wait — the context-bind handshake `bind_wait` (`acr_load.rs:762-788`)
— not to the completion poll. The two waits, for checking:

| Wait | Location (`ca94124c`) | What it tests |
|---|---|---|
| Context-bind `bind_wait` | `acr_load.rs:762-788`, called from `bind` at `:822`/`:825` | request: `IRQSTAT` (falcon+0x08) bit 3 set AND `REG_DC` (falcon+0xdc) bits 14:12 == 5; non-request: `REG_DC & 0x7000 == 0` |
| Completion `flcn::wait_halt_for` | `nvdec_hs_run.rs:761-776`, invoked at `acr_load.rs:1034` | loop `:769`: `while rd(CPUCTL) & CPUCTL_HALTED == 0` — polls **only `CPUCTL` (falcon+0x100) for HALTED (0x10)** + deadline; never `IRQSTAT`/`REG_DC` |

**Classification, refined by instrumentation:** the falcon is *not* "never told to start"
— `acr_load.rs:1027-1031` writes `CPUCTL_STARTCPU` (=2), and our instrumented build reads
back the same three-beat signature the stock trace shows at `b3-bar0.txt` lines
141315–141317 (`R 087100 0x10` / `W 087100 0x2` / `R 087100 0x0`, where `0x0` is the
normal value while running). The engine is powered (gate read `PMC_ENABLE = 0x1fecdff1`,
SEC2 bit set — the skip gate did not skip), the reset pulse reads back (bit 0 = 1 after
assert, 0 after deassert), the scrub completes, and the start write demonstrably lands.
**The falcon leaves halt and never completes.** Measured state during the wait: `REG_DC`
frozen at `0x00a6003f` across ten samples ~20 ms apart (pre-start `0x008ed03d`);
`IRQSTAT` reads 0 throughout; `CPUCTL`'s immediate post-start read-back is `0x0`, where
the working board re-reads `0x10` ~17 ms after its start write.

**What we excluded** (each by experiment; all produced byte-identical failures):

| Hypothesis | Experiment | Result |
|---|---|---|
| Parameter set | module defaults (`nvlink=1 enable_resizable_bar=1`) vs the #160 pair (`nvlink=0 enable_resizable_bar=0`, per your FIELD-REPORT-v100-sxm2.md:179) | identical |
| Thermal state | fan reconnected after a disconnected campaign; idle 52–53 °C measured over BAR0 `0x020460`; cold boot | identical |
| Timeout too short | `acr_boot_timeout_us` raised to 60 s | identical timeout, identical notes |
| IOMMU translation | boot-time `iommu.passthrough=1`; default domain verified identity | byte-identical failure |
| PCIe relaxed ordering / MMIO barriers / longer poll | each toggled | no change |
| SEC2 needs a full reset-and-reconfigure cycle, not one pulse | patched to emit the traced **three beats** with the traced intervening config values (`0x87040`, `0x87084`, `0x87014`, confined to `0x87000–0x87fff`) | byte-identical failure, same timeout, `CPUCTL` still 0 — **closed as a negative result** |
| DMEM descriptor layout (+4 vs public `RM_FLCN_BL_DMEM_DESC`) | +4 experiment run: pushed descriptor verified as the exact closed layout (written-word notes), then a read-back probe reads DMEM immediately after push, before falcon start — matches the pushed buffer word-for-word (`w16=0`, `w17=0x3f00`, `w19=0x1000`) | ACR still timed out; **no push misalignment; descriptor layout ruled out as the stage-8 cause** |
| Firmware pack content | regenerated the historically-validated container (`ff0f4eaa…`, 81 records, from `4526e6a8`, input verified against `source_sha256 5269a23f…`) and ran it as the single variable | byte-identical failure, including no record-lookup error on the 4-record-smaller container — **pack content is not the variable on this platform** |
| Image placement / content / transport | computed dest `0xfe00`, boot vector `0xfd00` from this chip's HWCFG (`0x20420100 & 0x1ff = 256`); image reads back intact; 128 IMEMD writes on both sides; read-back words 0–7 byte-identical to source and to the stock stream | closed |

**What remains open:** the divergence is in what the HS ACR boot loader does with the
descriptor and registers it is handed — but the +4 layout experiment is a clean negative,
so the public-vs-closed layout theory is also closed. We are not able to observe the
falcon's internal state past `REG_DC`/`IRQSTAT`/`CPUCTL`.

**Independent defect — load/unload asymmetry on `0x65`:** the unload path special-cases
the timeout (`acr_unload.rs:648-659`: "a status other than zero and 0x65 does not end the
wait"; on `TIMEOUT` → `pmu_slot_508()` + break), but the load path returns `0x65` as-is →
terminal EIO. Whatever the root cause, the load path should not treat a wait timeout as
unrecoverable while the unload path handles the same status gracefully.

## Defect 2 — failed first-open leaks a module reference (no unload path)

After the stage-8 failure above:

- `/sys/module/nvidia_rs/refcnt` stays at **1** indefinitely.
- `/sys/module/nvidia_rs/holders/` empty; `fuser` on all `/dev/nvidia-rs-*`: no holders;
  `/proc/*/fd` scan: no open descriptors anywhere.
- `rmmod nvidia_rs` → "Module is in use". The module cannot be unloaded.

Recovery that works: `echo <BDF> > /sys/bus/pci/devices/<BDF>/driver/unbind` drops refcnt
to 0; `rmmod` then succeeds. Note: the unbind value must be the device's **BDF** —
`drivers/base/bus.c` `unbind_store()` looks the device up by the written name, so
`echo 1 > .../unbind` fails ENODEV without detaching anything.

Impact: any stage-8 first-open failure converts into a mandatory device detach (or reboot)
before reload — on a remote board, the difference between a five-minute retry and a lost
day. This matches the SXM2 field report's observation that returning to stock needs a
reboot because the module refcount does not reach zero.

Suggested fixes (either or both):

1. Error-path unwind: the first-open path should release whatever reference it takes when
   a bring-up stage fails (explicit cleanup in the open error path), so a failed stage
   leaves refcnt unchanged.
2. Document the unbind-based recovery (and the BDF-value requirement) in
   `GPU_BRINGUP_GUIDE.md` as the standard recovery for failed first-opens.

## Pack-identity facts (context for defect 1)

1. Your own bootstrap analysis concedes the exact gap we hit. From
   `reports/gpu-acr-bootstrap.txt` (580.178.04 ACR packaging analysis), verbatim:
   *"This proves matching bootloader bytes only. Main ACR load image differs and its
   compatibility is NOT established by this match."*
2. The firmware-pack format carries **no chip/revision/instance discrimination at all**:
   records are keyed solely by descriptor/bundle/tag addresses (verified by parsing the
   shipped `gv100.fw`: 85 records; fields descriptor/bundle/tag/sizes/flags/offset/
   reserved/hash — nothing chip- or revision-related). There is therefore no mechanism by
   which one pack could be correct for multiple steppings "by selection" — it is either
   right for our stepping's content or it is not.
3. Container drift: current `main` builds a different container (`681b0cee…`, 85 records,
   from `ea605a10`) than the one your own level-8 pass used (`ff0f4eaa…`, 81 records, from
   `4526e6a8`), and records are appended, so insertion shifts offsets — anyone rebuilding
   the pack from HEAD inherits that silently.
4. The historically-validated container fails identically on our platform (experiment
   above), so pack content is not the variable here.

## Requests

1. **A degraded / no-ACR boot knob.** Without one, a failed ACR handshake is terminal by
   construction: no reload path, no fallback — and combined with defect 2, every attempt
   becomes a detach-or-reboot. (`acr_timeout_tolerate` at verdict level and the ACR-skip
   path both return EIO, failing one stage later at PMU bring-up, which requires completed
   ACR; there is no ACR-off module parameter.) A documented degraded mode — skip OBJACR at
   bring-up, or a module parameter to boot pre-GSP Volta without ACR — would turn a
   terminal failure into a diagnosable one.
2. **An observable entry/progress point for the HS ACR** on platforms that never complete
   (tracepoint, debug register, or log), so the "started-but-never-completes" state can be
   attributed instead of inferred. Read from source, this would also close a blind spot: a
   `bind_wait` timeout at `acr_load.rs:822` is skipped without recording anything, so a
   failure of that context-bind handshake is structurally invisible in the trace.

## Questions

1. **Platform gate:** which bootstrap mode/gates does a PCIe GV100 behind an OCuLink dock,
   headless, no display, reach? Your RE notes state ACR bootstrap entry is gated
   ("016931 only enters bootstrap after real preflight/region setup and ACR398 != 0";
   mode-1 selection "is conditional, not proof current production has reached it"). Can
   those gates differ between an SXM2 board and a PCIe/dock path in a way that would
   prevent the SEC2 handshake from completing?
2. **Variant sensitivity:** is the SEC2/PMU ACR image or sequence sensitive to board
   variant (SXM2 vs PCIe), host architecture (x86_64 vs aarch64), or dock path — given
   both platforms read stepping A1.0 with identical `PMC_BOOT_0`/`PMC_BOOT_42`, so stepping
   is eliminated as an axis?

## Repro

Observed 2026-12-20, four times (module defaults; #160 pair; a cold-booted card with
restored cooling; an instrumented idle retry after ~65 min) — identical failure signature
(`41430030 = 0x65` after ~4.1–4.3 s; terminal `41430001 = ffff0004`) and identical stuck
refcount each time. Kernel 6.6.10-cix (aarch64), `10de:1df0` rev a1, driver
`nvidia_rs` 0.4.0, srcversion `EB9713E6807FDC0B705584C`. Bring-up reachable per your `GPU_BRINGUP_GUIDE` stage ladder (`bringup=8`).
Logs available on request.