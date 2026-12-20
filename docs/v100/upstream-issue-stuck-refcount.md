# Upstream issue draft 2 (consolidated) — nvdriver/nvdriver (for lead to file; technical only)

**Title:** GV100 bring-up: SEC2/PMU ACR handshake never completes at stage 8 (`0x65` = NV_ERR_TIMEOUT after a 4 s poll stall; healthy-system trace diverges at the same note with `0x00000000`) — plus the failed first-open leaves a kernel-internal module reference (`rmmod` impossible until sysfs unbind)

## Environment

- Kernel: 6.6.10-cix-build-generic (aarch64, arm-smmu-v3, no BTI, `CONFIG_ARM64_PTR_AUTH_KERNEL=y`)
- nvdriver master `e4159100d7148f62c53b6d48fc6e8174446b7f57`, built `ARCH=arm64`
- GPU: `10de:1df0` (GV100, PCI rev a1; card model string "Tesla PG500-216", V100S-PCIe-32GB class), pre-GSP path
- Firmware: `gv100.fw` sha256 `681b0cee…` (matches FIELD-REPORT-v100-sxm2.md)
- Userspace: stock 580.178.04 (unmodified)

## Part 1 — deterministic stage-8 ACR timeout

Bring-up ladder (`docs/GPU_BRINGUP_GUIDE.md` §5), stages 0–7 clean (errno-95
clean teardown per guide). Stage 8 (`bringup=8`, OBJACR Load/Unload on SEC2/PMU),
first open of the direct GPU node:

```
bringup note 41430024 007fdf79
bringup note 41430025 007fdf78
[4.0 s poll stall]
bringup note 41430030 00000065      <- NV_ERR_TIMEOUT (fake_gsp.rs:31 et al.)
bringup note 41430034 1fec9ff1
bringup note 41430001 ffff0004
...
open returns EIO (errno 5)
```

Reproduced identically with:
- module defaults (`nvlink=1`, `enable_resizable_bar=1`), and
- the #160 workaround pair (`nvlink=0 enable_resizable_bar=0`, per
  FIELD-REPORT-v100-sxm2.md:179).
- a cold-booted card with restored cooling (fan had been disconnected for the
  entire campaign; after power-cycle + fan reconnect + idle, the failure is
  unchanged — simple thermal state is not the cause).

The 4 s window matches the poll timeout; register `0x41430030` returns
`0x65` = `NV_ERR_TIMEOUT` (`gpu/fake_gsp.rs:31`, `gr_golden.rs:80`,
`falcon_ls_start.rs:94`, `gr_load_sequence.rs:27`; `acr_unload.rs:696` already
handles `0x65` in the ACR path). Deterministic across two parameter sets and
multiple reload cycles → systematic prerequisite mismatch, not transient state.

### Decode — what the captured values say (healthy-trace comparison)

Your own `reports/hardware-first-open-b3-20261120T074603Z.json` records a
first-open on a working GV100 system (`0000:b3:00.0`). Comparing note-for-note:

- **Identical up to the divergence point:** `41430024 007fdf79`,
  `41430025 007fdf78` on both systems.
- **Divergence at `41430030`:** working system `00000000`; ours `00000065`
  after the 4 s stall. The working trace then completes (stage marked
  "completed: load, then unload"); ours never does.
- **Failure-path-only notes:** ours emits `41430033 00000007` and
  `41430034 1fec9ff1`, which do not appear anywhere in the working trace.
- **Terminal status:** ours `41430001 ffff0004`; working system
  `41430001 00080000`.

The poll (`acr_load.rs:787-830`) waits for SEC2-falcon completion: request
path requires `IRQSTAT` (falcon+0x08) bit 3 set AND `REG_DC` (falcon+0xdc)
state == 5; non-request path requires `REG_DC & 0x7000 == 0`. The timeout
branch reads both status registers and returns the status as-is.

**Classification:** the completion condition never becomes true — the SEC2
falcon never reaches the started/completed state the poll waits for. This is
the "never started" class (clock / reset / power / host-side delivery /
bootstrap-entry gating), **not** the "started and rejected the image" class
(which would produce an error status from a running falcon rather than a pure
wait timeout). The identical pre-divergence notes rule out a wholesale
sequence mismatch; the difference is in whether the engine completes.

**Independent defect — load/unload asymmetry on `0x65`:** the unload path
special-cases the timeout (`acr_unload.rs:696-706`: "a status other than zero
and 0x65 does not end the wait"; on `TIMEOUT` → `pmu_slot_508()` + break), but
the load path returns `0x65` as-is → terminal EIO. Whatever the root cause,
the load path should not treat a wait timeout as unrecoverable while the
unload path handles the same status gracefully.

Context: the field report's validated vehicle is `10de:1db5` (V100-SXM2-32GB);
this report is `10de:1df0` (V100S-PCIe class) — same GV100 silicon, different
variant. The #160 workaround set does not cover this instance.

Question for upstream: is the SEC2/PMU ACR image/sequence in the `gv100.fw` pack
stepping- or revision-sensitive, and is there a supported no-ACR / degraded
bring-up path for pre-GSP Volta when the ACR handshake times out?

## Part 2 — failed first-open leaks a module reference (no unload path)

After the stage-8 failure above:

- `/sys/module/nvidia_rs/refcnt` stays at **1** indefinitely.
- `/sys/module/nvidia_rs/holders/` empty; `fuser` on all `/dev/nvidia-rs-*`:
  no holders; `/proc/*/fd` scan: no open descriptors anywhere.
- `rmmod nvidia_rs` → "Module is in use". The module cannot be unloaded.

Recovery that works: `echo <BDF> > /sys/bus/pci/devices/<BDF>/driver/unbind`
drops refcnt to 0; `rmmod` then succeeds. Note: the unbind value must be the
device's BDF — `drivers/base/bus.c` `unbind_store()` looks the device up by the
written name, so `echo 1 > .../unbind` fails ENODEV without detaching anything
(this cost one diagnostic cycle; worth documenting in the ABI/docs).

Impact: any stage-8 first-open failure converts into a mandatory device detach
(or reboot) before reload — on a remote board, the difference between a
five-minute retry and a lost day. Matches the field report's "returning to
stock needs a reboot — the module refcount does not reach zero".

Suggested fixes (either or both):
1. Error-path unwind: the first-open path should release whatever reference it
   takes when a bring-up stage fails (RAII / explicit cleanup in the open error
   path), so a failed stage leaves refcnt unchanged.
2. Document the unbind-based recovery (and the BDF-value requirement) in
   `GPU_BRINGUP_GUIDE.md` as the standard recovery for failed first-opens.

## Part 3 — two additions (upstream already documented the uncertainty we hit)

1. **Their own bootstrap analysis concedes the exact gap we empirically hit.**
   From `reports/gpu-acr-bootstrap.txt` (580.178.04 ACR packaging analysis),
   verbatim:

   > "This proves matching bootloader bytes only. Main ACR load image differs
   > and its compatibility is NOT established by this match."

   And the firmware pack format carries **no chip/revision/instance
   discrimination at all**: records are keyed solely by descriptor/bundle/tag
   addresses in the analysis database (verified by parsing the shipped
   `gv100.fw`: 85 records, fields descriptor/bundle/tag/sizes/flags/offset/
   reserved/hash — nothing chip- or revision-related). There is therefore no
   mechanism by which one pack could be correct for multiple steppings "by
   selection" — it is either right for our stepping's content or it is not.

2. **Request: an ACR-disable or degraded-boot knob.** Without one, a failed
   ACR handshake is terminal by construction: no reload path, no fallback, and
   — combined with the Part-2 refcount leak — any attempt becomes a
   detach-or-reboot situation. A documented degraded mode (skip OBJACR at
   bring-up, or a module parameter to boot pre-GSP Volta without ACR) would
   turn a terminal failure into a diagnosable one, and would let users on
   variants the pack does not cover still run the rest of the stack.

3. **Question for upstream:** what is the `PMC_BOOT_42` of the validated
   `1db5` (V100-SXM2) vehicle in the field report? Our `1df0` reads
   `0x140a1000` → arch `0x140`, impl 0, major rev `0xa`, minor 1, ext 0
   (A1.0; `PMC_BOOT_0` = `0x140000a1`, an exact match to the driver's GV100
   identification constant). If the validated card was also A1.0, the stepping
   axis disappears entirely and the remaining variable is the board/dock path;
   if it differs, that difference is the prime suspect for the ACR content.

## Questions for upstream

1. **Is the SEC2/PMU ACR image or sequence stepping-sensitive?** Our card reads
   `PMC_BOOT_0 = 0x140000a1` (exact match to the driver's GV100 identification
   constant) and `PMC_BOOT_42 = 0x140a1000` → arch 0x140, impl 0, **major rev
   0xa, minor 1, ext 0 (A1.0)**. The `gv100.fw` pack carries no
   chip/revision/instance discrimination (85 records keyed solely by
   descriptor/bundle/tag), so there is no mechanism for one pack to serve
   multiple steppings "by selection".
2. **What is the `PMC_BOOT_42` of the validated `1db5` (V100-SXM2) vehicle in
   FIELD-REPORT-v100-sxm2.md?** If it was also A1.0, stepping is eliminated as
   an axis and the remaining variable is the board/dock path; if it differs,
   that difference is the prime suspect for the ACR content.
3. **Bootstrap-mode/gate question:** your bootstrap RE notes state ACR bootstrap
   entry is gated ("016931 only enters bootstrap after real preflight/region
   setup and ACR398 != 0"; mode-1 selection "is conditional, not proof current
   production has reached it"). Which mode/gates does a platform like ours
   (PCIe GV100 behind an OCuLink dock, no display, headless) reach — and can
   those gates differ between an SXM2 board and a PCIe/dock path in a way that
   would prevent the SEC2 handshake from completing?
4. **Is there a supported no-ACR / degraded-boot path** (see Part 3 item 2)?

## Repro

As above; observed 2026-12-20, four times (default params; #160 pair; a
cold-booted card with restored cooling; an instrumented idle retry — identical
failure signature and identical stuck refcnt each time). Kernel 6.6.10-cix,
`10de:1df0` rev a1. Logs available on request.
