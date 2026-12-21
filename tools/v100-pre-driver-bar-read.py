#!/usr/bin/env python3
# ============================================================================
#  HAZARD — DO NOT RUN PRE-DRIVER. RETIRED 2026-12-20.
#
#  Running this against a cold, driver-less, UNPOWERED GPU REBOOTS THE HOST.
#  Measured: on 2026-12-20 `python3 /root/nvdriver/pre_driver_bar_read.py`
#  rebooted the box ~20 s in (uptime -s printed 00:25:58 board-local (UTC+8) on
#  2026-12-21 = 2026-12-20 16:25:58 UTC; that boot's first journal entry is
#  16:26:01 UTC, and the ~16:27 UTC RTC switch came after the boot had started).
#  No output file was written
#  (the script dumps at the end), /sys/fs/pstore was empty, and
#  `journalctl -b -1` showed only ordinary PCIe probe traffic — no fault record
#  survived. The access does not return garbage and does not hang quietly; it
#  faults the host.
#
#  Why: the 0x100cd4 indexed WPR window copied from the vendor trace (line 37715)
#  sits INSIDE driver init, after power and clocks are up. On an unpowered card
#  the BAR0 access faults. So "WPR state before any driver touches the card" is
#  NOT observable through BAR0 on this platform — the precondition that makes the
#  read safe is the same one that makes it not-pre-driver.
#
#  This file is retained ONLY as the record of that negative result. Do not run
#  it pre-driver. If the WPR-establishment fact is still wanted, read at the
#  earliest point of driver probe (power/clocks up, before ACR) — a weaker
#  precondition — and do not quote that as the cold state.
#  See docs/v100/arm64-nvidia-bringup.md (open item retired as unobservable).
# ============================================================================
"""Pre-driver BAR read for the MS-R1 V100 (GV100) ACR bring-up, cold-boot item.

RETIRED — see the HAZARD banner above; this must NOT be run pre-driver.

Run AFTER a power-on and BEFORE any nvidia_rs insmod. This samples the GPU's
pre-driver state straight off BAR0 so the first thing after boot is the sample,
not a scramble. Read-only except the index writes the 0x100cd4 indexed window
requires; no driver load, no other writes anywhere.

What it reads (offsets are BAR0 / resource0 offsets, confirmed against the
driver source):

  PMC_BOOT_0            @ BAR0+0x000000   identity. Expected 0x140000a1
                                           (GV100 stepping A1.0; driver constant
                                           PMC_BOOT_0_GV100 in nvlink_gv100.rs).
  WPR indexed window    @ BAR0+0x100cd4   acr_wpr_region.rs INDEXED_REGISTER.
                                           Mechanism (data()): write the index to
                                           the register, read the same register
                                           back; the driver decodes (raw >> 4).
                                           We sample idx0..idx5 and record BOTH
                                           the raw readback and raw>>4.

Comparison target -- the EARLY burst of the healthy vendor trace (the first WPR
observation, before ACR establishes the region), NOT the later established-state
burst:

    idx0=0x08000000  idx1=0x08000001  idx2=0x00fffe02  idx3=0x00000003

(healthy trace line 37715, t=217482.088). The later burst (line 147253,
t=217505.188: idx2=0x7fde802 idx3=0x7fdf403 idx0=0x80000c0 idx1=0x80000c1
idx4=0x1ffffe04 idx5=0x5) is the post-ACR established state -- a target, not the
cold expectation.

BOOT CLASS: this sample is only meaningful as a FIRST BOOT AFTER POWER-ON (cold).
WPR state is not cleared by a warm reboot if nothing resets the GPU, and on Volta
only the PMU (the engine ACR gates) can fully reset it -- so a warm, post-prior-
attempt sample can show the region still armed and must not be read as cold. The
a first-hand report of the boot class outranks inference; this script does not assume
one. Label the output accordingly.
"""

import datetime
import mmap
import os
import struct
import sys
import time

PCI = "/sys/bus/pci/devices/0000:c1:00.0"
RESOURCE0 = PCI + "/resource0"
RESOURCE = PCI + "/resource"

PMC_BOOT_0_OFF = 0x000000
PMC_BOOT_0_EXPECT = 0x140000A1  # GV100 A1.0

INDEXED_REGISTER_OFF = 0x100CD4  # acr_wpr_region.rs INDEXED_REGISTER
IDX_COUNT = 6  # idx0..idx5

# Early (cold) burst of the healthy trace, for the output header only.
EARLY_BURST = {0: 0x08000000, 1: 0x08000001, 2: 0x00FFFE02, 3: 0x00000003}


def rd32(mm, off):
    return struct.unpack("<I", mm[off:off + 4])[0]


def wr32(mm, off, val):
    mm[off:off + 4] = struct.pack("<I", val)


def bar0_size():
    """BAR0 size from sysfs 'resource' (first line: start end flags)."""
    try:
        with open(RESOURCE) as fh:
            line = fh.readline().split()
            start, end = int(line[0], 16), int(line[1], 16)
            return end - start + 1
    except Exception as exc:  # noqa: BLE001
        print(f"[warn] could not parse BAR0 size ({exc}); assuming 0x1000000",
              file=sys.stderr)
        return 0x1000000


def main():
    boot_class = sys.argv[1] if len(sys.argv) > 1 else "UNSPECIFIED"
    size = bar0_size()
    if size <= INDEXED_REGISTER_OFF + 4:
        print(f"[fatal] BAR0 size 0x{size:x} too small for offset "
              f"0x{INDEXED_REGISTER_OFF:x}", file=sys.stderr)
        return 2

    fd = os.open(RESOURCE0, os.O_RDWR | os.O_SYNC)
    try:
        mm = mmap.mmap(fd, size)
    except Exception as exc:  # noqa: BLE001
        print(f"[fatal] mmap({RESOURCE0}, 0x{size:x}) failed: {exc}",
              file=sys.stderr)
        os.close(fd)
        return 2

    now = datetime.datetime.now().isoformat(timespec="seconds")
    out = [
        f"# MS-R1 V100 pre-driver BAR read",
        f"# time:        {now}",
        f"# boot class:  {boot_class}  (pass as argv[1]; cold-sample validity "
        f"depends on this)",
        f"# BAR0 size:   0x{size:x}",
        f"# device:      0000:c1:00.0  (GV100 / Tesla V100S PCIe)",
        "",
    ]

    # --- identity: PMC_BOOT_0 ---
    boot0 = rd32(mm, PMC_BOOT_0_OFF)
    ident_ok = boot0 == PMC_BOOT_0_EXPECT
    out.append(f"PMC_BOOT_0 @0x{PMC_BOOT_0_OFF:07x} = 0x{boot0:08x}  "
               + ("OK  (GV100 A1.0)" if ident_ok else
                  f"MISMATCH (expected 0x{PMC_BOOT_0_EXPECT:08x})"))
    if not ident_ok:
        out.append("#   WARNING: identity mismatch -- wrong BAR/offset, or not "
                   "a GV100 A1.0. Treat the WPR reads below with suspicion.")
    out.append("")

    # --- WPR indexed window ---
    out.append(f"WPR indexed window @0x{INDEXED_REGISTER_OFF:07x} "
               "(write idx, read back; driver decodes raw>>4):")
    for idx in range(IDX_COUNT):
        wr32(mm, INDEXED_REGISTER_OFF, idx)
        raw = rd32(mm, INDEXED_REGISTER_OFF)
        note = ""
        if idx in EARLY_BURST:
            note = ("  [early-burst target 0x%08x]" % EARLY_BURST[idx])
        out.append(f"  idx{idx}: raw=0x{raw:08x}  >>4=0x{raw >> 4:08x}{note}")
    out.append("")
    out.append("# early-burst target = healthy trace line 37715 (t=217482.088), "
               "the pre-ACR WPR state.")

    text = "\n".join(out) + "\n"
    sys.stdout.write(text)

    fname = f"/root/nvdriver/pre_driver_bar_read_{time.strftime('%Y%m%d_%H%M%S')}.txt"
    try:
        with open(fname, "w") as fh:
            fh.write(text)
        print(f"[saved] {fname}", file=sys.stderr)
    except Exception as exc:  # noqa: BLE001
        print(f"[warn] could not save {fname}: {exc}", file=sys.stderr)

    mm.close()
    os.close(fd)
    return 0 if ident_ok else 1


if __name__ == "__main__":
    sys.exit(main())