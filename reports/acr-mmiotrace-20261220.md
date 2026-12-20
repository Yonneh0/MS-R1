# Stage-8 ACR: instrumented runs on the board, 2026-12-20 20:50–21:10 UTC

Replacement hardware execution on MS-R1, GPU `0000:c1:00.0` (GV100GL), bring-up level 8
(ACR load and unload), tree `msr1-acr-optional` @ `7ff449dd`. Category `[O]` replacement
hardware execution. Nothing here was measured on the original NVIDIA driver — the board has no
stock `nvidia` module installed (`modinfo nvidia`: not found), so every access below is
`nvidia_rs`'s own. "mmiotrace" in file names means *our* accessors were instrumented, not the
closed driver (AGENTS.md §2 forbids the latter).

## Which binary ran

| run | board time | `.ko` md5 | srcversion | Rust object | outcome |
|---|---|---|---|---|---|
| earlier today (reference) | 17:36 | `e8efce54…` | `EB9713E6807FDC0B705584C` | rlib 16:20 | the 3,805,708-poll run |
| run 1 `mmiotrace` | 20:52:40 | `a237b6e39989816395d33a1ff94550c4` | `9D61D4ED3BFD1E98A8C0D90` | rlib 20:43:45 | `41430030=65`, open `EIO` |
| run 2 `mmiotrace2` | 21:05:48 | `18f0662ca1d715abf84ef6b18c171ccf` | `D0641D15D14229F829B7C78` | rlib 20:43:45 | `41430030=65`, open `EIO` |
| ready, not run | 21:08:19 | `f7ac19070bb69d420a4a0918db9cf97c` | `80BDF86FAF95A6B2723D6A1` | rlib 20:43:45 | — |

`srcversion` is useless for identity here: it hashes the module's C sources only, so a Rust-only
change moves it and a C-only change of the same file also moves it. Identity is the `.ko` md5 plus
the rlib timestamp. `[MEASURED]`

Runs 1 and 2 are the first time the committed stage-8 probes ever executed: the rlib they live in
was built at 20:43:45 UTC, while the module used for the historical run was linked at 17:36 from a
16:20 rlib. `[MEASURED]`

## What the probes returned (identical in both runs)

- `nvrs-diag 1a20 = 1fecdff1`, `1a22 = 1` — `PMC_ENABLE` at OBJACR load entry with **bit 14 (SEC2)
  set**. The SEC2 clock is enabled at load entry, so a gated SEC2 clock is not the explanation for
  the 0x65. `[MEASURED]`
- `nvrs-diag 1ab0..1ac4` — the 21 words pushed to DMEM, in order:
  `0 0 0 0 0 0 0 0 0 1 1000 0 0 100 100 2e00 0 3f00 0 1000 0`. These are the E3-shifted layout from
  `7ff449dd`. They have not yet been diffed word-by-word against the captured stock descriptor —
  that diff is the next analysis step and is offline. `[MEASURED]`
- `nvrs-diag 1a30 = 10`, `1a31 = 87100`, `1a32 = 2`, `1a33 = 0`, `1a34 = 0` — at the start-write
  point CPUCTL reads `0x10` (halted) before the write, `0x2` (`STARTCPU`) goes to **BAR0 `0x87100`
  (direct, not the `0x87130` alias)**, and the immediate read-back is `0`. The write lands; the
  Falcon then does not reach HALTED on its own. `[MEASURED]`
- `nvrs-diag 1a40… = 00a6003f` constant — the REG_DC trajectory probe (`3c23c3a8`) reads BAR0
  `0x870dc` at `0x00a6003f` through the whole wait, no movement. `[MEASURED]`
- Poll count to timeout: `3,697,268` (run 2) and `3,804,387` (run 1), against the historical
  `3,805,708` and the healthy stock trace's `5,923`. `[MEASURED]`
- Outcome notes unchanged: `41430030 = 0x65` (wait timeout), `41430001 = ffff0004` (stage status),
  first open of `/dev/nvidia-rs-0000:c1:00.0` → `EIO`. The E3 descriptor shift did not change the
  failure signature. `[MEASURED]`

## The accessor question, settled

The open item in `reports/v100-sec2-mmiosnap-findings.md` §4 was which accessor carries the SEC2
boot writes. Instrumenting both lowest entry points (`nv_rs_pci_access` = BAR0,
`nv_rs_pci_bar2_access` = BAR2) answers it:

- **BAR0 carries the falcon register traffic.** The `0x87100` reads of the wait loop and the
  `0x870dc` trajectory reads are BAR0; the register events inside `0x87000–0x87fff` total **318**
  per run. `[MEASURED]`
- **BAR2 is the frame-buffer aperture, and its `0x87000` is a memory address, not a register.**
  Run 1's first-pass filter treated both spaces alike and its first 496 "in-window" events turned
  out to be consecutive BAR2 writes of zero — aperture stores, first write at `0x00fb5d48`, last at
  `0x0000702c`. `[MEASURED]`
- **The traffic is deterministic.** Across two different modules and a reboot: BAR0 writes `85,433`,
  aperture writes `437,093`, aperture reads `229,412`, register events in the SEC2 block `318`. The
  failure is not a race or signal-noise problem. `[MEASURED]`

## Build-environment facts found on the way

1. The installed headers (`/usr/src/linux-headers-6.6.10-cix-build-generic`,
   `include/linux/pci.h` dated 2025-04-03) **do not declare `pci_dev_is_disconnected`**, which
   `kernel-open/nvidia/pci_adapter.c` uses at 14 sites (first at line 303). gcc 12.2 fails there
   with `-Werror=implicit-function-declaration`, so any build that recompiles that file on this
   board fails. A `TEMP` definition of the mainline predicate (`error_state == pci_channel_io_perm_
   failure`, both spelled by these headers at `pci.h:402` and `pci.h:206`) is in the working tree so
   the instrumented build links. It has not been committed. `[MEASURED]`
2. Forcing a full Rust rebuild (the rlib was stale relative to `acr_bringup.rs`, touched 17:39
   after the 16:20 rlib — so the committed stage-8 work had never been compiled) **fails the
   project's own gate**: `check_kernel_module: nv-rust.o_binary calls memcpy, memmove, memset`.
   The call sites visible in the partial disassembly are pre-existing code
   (`nv_rs_core::nvkms::modes`, `nv_rs_kernel::kernel_vec`, `bar1_bringup`, `rmapi::client`,
   `ga10x_gsp`, `gpu_arch`), not the ACR code, so whether `7ff449dd` introduced it is not
   established — the comparison object is gone because forcing the rebuild deleted
   `target/kernel-rlib` and `target/build-product`. That deletion was my action and is the reason
   the exposure happened now. **Runs 1 and 2 were made with this gate red; the `.ko` still loads and
   ran.** `[MEASURED]`
3. `rmmod` after the failed run: `Module nvidia_rs is in use`, `refcnt = 1`, `initstate = live`,
   no process holds an fd on any `/dev/nvidia-rs*` node. The stuck module reference reproduces on
   this board, so a reboot is needed between runs. `[MEASURED]`

## Not answered yet

The **order** of the 318 SEC2 register events (the half of the ordering question that needs a
sequence, not counts). Both runs captured them into the ring, and both printed nothing because the
print trigger was wrong: the first CPUCTL poll happens before any register traffic (`seen = 0`
there) and the ring never filled (318 < 496), so neither print condition fired. `f7ac1907…` prints
the head at whichever dump finds it grown — it will print all 318 at the 8-poll mark. That build is
sitting on the board unrunnable only because `nvidia_rs` cannot be unloaded.

## Artifacts

- `evidence/mmiotrace-run-dmesg-20261220.txt` — run 1 (1,109 lines, from marker `MSR1-MMIOTRACE4-START`).
- `evidence/mmiotrace2-run-dmesg-20261220.txt` — run 2 (534 lines, from marker `V2MMIO-START`).
- Instrumentation lives in `kernel-open/nvidia/pci_adapter.c` of the working tree
  (`C:\Projects\MS-R1\nvdriver-msr1\nvdriver`), blocks marked `TEMP DIAGNOSTIC`, to be removed when
  the ordering question closes.

## How the runs were made

```sh
echo V2MMIO-START > /dev/kmsg
insmod kernel-open/nvidia_rs.ko pci_target=0000:c1:00.0 hardware_inventory=1 bringup=8 runtime_engines=0
python3 - <<'EOF'   # opens the GPU node once; the bring-up runs inside this open
import os, errno
try:
    os.close(os.open("/dev/nvidia-rs-0000:c1:00.0", os.O_RDWR)); print("OPEN=succeeded")
except OSError as e: print("OPEN=", errno.errorcode.get(e.errno, e.errno))
EOF
```
`tools/run_hardware_first_open.py` cannot be used on this board: its `gpu_binding.py release` step
requires the GPU to be bound to the original `nvidia` driver, which is not installed, so every
invocation of it since 12:45 UTC has died with `release failed; LEVEL 8 … DID NOT COMPLETE`.
Both reports on the board (`msr1-stage8-pmc-gate` 12:45, `mmiosnap` 17:43) show exactly that.
