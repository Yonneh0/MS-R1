# Upstream issue draft 2 (consolidated) — nvdriver/nvdriver (for lead to file; technical only)

**Title:** GV100 bring-up: deterministic SEC2/PMU ACR load timeout (`0x65` = NV_ERR_TIMEOUT) at stage 8, unaffected by the #160 workaround pair — and the failed first-open leaves a kernel-internal module reference (`rmmod` impossible until sysfs unbind)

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

The 4 s window matches the poll timeout; register `0x41430030` returns
`0x65` = `NV_ERR_TIMEOUT` (`gpu/fake_gsp.rs:31`, `gr_golden.rs:80`,
`falcon_ls_start.rs:94`, `gr_load_sequence.rs:27`; `acr_unload.rs:696` already
handles `0x65` in the ACR path). Deterministic across two parameter sets and
multiple reload cycles → systematic prerequisite mismatch, not transient state.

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

## Repro

As above; observed 2026-12-20, twice (default params and #160 pair — identical
failure signature, identical stuck refcnt each time). Kernel 6.6.10-cix,
`10de:1df0` rev a1. Logs available on request.