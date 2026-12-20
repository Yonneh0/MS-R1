# Upstream issue draft 2 — nvdriver/nvdriver (for lead to file; technical only)

**Title:** First-open failure during bring-up leaves a kernel-internal module reference — `rmmod` impossible ("in use") until sysfs unbind

## Environment

- Kernel: 6.6.10-cix-build-generic (aarch64)
- nvdriver master `e4159100d7148f62c53b6d48fc6e8174446b7f57`, built `ARCH=arm64`
- GPU: GV100-class (`10de:1df0`), pre-GSP path
- Load: `insmod nvidia_rs.ko pci_target=<BDF> bringup=8 runtime_engines=0`

## Symptom

With `bringup=8` (OBJACR Load/Unload on SEC2/PMU), the first open of the direct
GPU device node fails partway through the stage-8 ACR load (observed: ~4 s poll
window, then register `0x41430030` reads `0x65` = `NV_ERR_TIMEOUT`; open returns
EIO). After the failed open:

- `/sys/module/nvidia_rs/refcnt` stays at **1** indefinitely.
- `/sys/module/nvidia_rs/holders/` is empty.
- `fuser` on all `/dev/nvidia-rs-*` nodes: no holders.
- Scan of `/proc/*/fd` for `nvidia-rs*`: no open descriptors anywhere.
- `rmmod nvidia_rs` → "Module is in use". The module cannot be unloaded.

## Recovery (works, but should not be necessary)

```
echo <BDF> > /sys/bus/pci/devices/<BDF>/driver/unbind
```

drops refcnt to 0; `rmmod` then succeeds. Note the unbind value must be the
device's BDF: `drivers/base/bus.c` `unbind_store()` looks the device up by the
written name, so `echo 1 > .../unbind` fails with ENODEV without detaching
anything (this cost us one diagnostic cycle; the ABI could be documented).

## Impact

Any stage-8 first-open failure converts into a mandatory device detach (or a
reboot) before the module can be reloaded — on a remote board, the difference
between a five-minute retry and a lost day. This also matches the field report's
"returning to stock needs a reboot — the module refcount does not reach zero".

## Suggested fix (either or both)

1. Error-path unwind: the first-open path should release whatever reference it
   takes when a bring-up stage fails (RAII / explicit cleanup in the open error
   path), so a failed stage leaves refcnt unchanged.
2. Document the unbind-based recovery (and the BDF-value requirement) in
   `GPU_BRINGUP_GUIDE.md` as the standard recovery for failed first-opens.

## Repro

As above; observed 2026-12-20, twice (default params and with `nvlink=0
enable_resizable_bar=0` — identical failure signature, identical stuck refcnt).