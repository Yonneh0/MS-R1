# PMCF write bricked R1 below GRUB; recovered by full SPI reflash

Date: 2026-12-22. Machine: MS-R1 (CIX Sky1), X1 is the workstation.
Status: **recovered, running.** The write path that caused this is **banned** pending
understanding. Every claim below is either a measurement with the command that produced it,
or is marked HYPOTHESIS.

## 1. What happened, in order (timestamps UTC)

| time | event | evidence |
|---|---|---|
| 08:59 | `GRUB.CFG.bak-PMCF-20261222-085940` written on the ESP (pre-PMCF-flash config backup) | `ls -l /mnt/esp/GRUB/` |
| 09:15:26 | **PMCF sector written to SPI `0x3FC000`** with `firmware/pmconfig/pmcf-dvfs-cpu1800-dsu1300.bin` (sha256 `747ae2b1…`); read-back `pmafter.bin` == intended blob | flash procedure output; copies at `/root/msr1/pmconfig/live/{pmcur.bin,pmafter.bin}` |
| 09:25 | sector read back before/after staged on disk (`pmcur.bin` = `bd9c1fc8…`, `pmafter.bin`) | `ls -l /root/msr1/pmconfig/live/` |
| ~09:44 | box measured healthy over SSH: 13 DT thermal zones, `scmi-perf-domain: Initialized 12 performance domains`, `limits_get` = `-13 (DENIED)` on every domain, `/sys/devices/system/cpu/cpufreq/` empty | captured over SSH |
| 09:51 | reboot issued into a menu entry added by the bootguard installer (an **untested** entry) | `r1-bootguard status`, GRUB.CFG mtime `09:51` |
| 09:51-10:21 | **machine unreachable. Every GRUB menu entry failed - vendor entries included.** Manual reboots did not help. | operator, repeatedly |
| 10:21 | stick `fix2` replaced `GRUB.CFG` with a rebuilt config (previous saved to `MSR1BAK/GRUB.CFG.before-fix2`, `grubenv` renamed `grubenv.stuck`) | ESP listing, `MSR1BAK` mtime `10:21` |
| ~10:2x | **no change** - still no boot from any entry, with a config that had correct DTBs, rootfs PARTUUID and cmdline | operator |
| 10:26 | config edited in place (same size, different sha: entries 0/1 `root=` changed from the factory PARTUUID `1733039a…` to the installed rootfs `9b09cd6c…`) | `sha256sum /mnt/esp/GRUB/GRUB.CFG` = `ab8b09d9…`, 4018 B |
| after that | **`FlashUpdate.efi -f ms-r1_2026Q3.bin`** (same-board 8 MiB SPI image) - machine boots immediately afterwards | operator |
| 10:26:52 | up: `BOOT_IMAGE=/Image … splash loglevel=4 module_blacklist=mali_kbase root=PARTUUID=9b09cd6c… rootwait rw`, no `msr1.boot=` tag, 13 zones, no mali, cpufreq policies 0, `last hw reboot reason:0x4 (WARM RESET)` | `/proc/cmdline`, `journalctl -k -b 0` |

## 2. Conclusion

The config file was **not** the cause. A replaced config with correct DTBs, correct rootfs
PARTUUID and a known-good command line changed nothing; reflashing SPI fixed it on the first
boot. **The PMCF write at `0x3FC000` is what made the machine unbootable, and it made every
boot option fail identically because it is consumed by BL2, upstream of GRUB.**

The comfortable hypothesis for two hours was "my GRUB edit". It was wrong, and the cost of
that error is on the operator, who had to be at the machine.

## 3. Mechanism: struct-version mismatch, established from CIX's own source

Earlier in this file the cause was left as an unproven hypothesis about PM semantics. It is
now settled from source, and the explanation is simpler and less excusable.

**The sector in flash is generator output, byte-for-byte.** Compiling
`reference/q3-research/edk2-cix-sky1/edk2-project/Platform/CIX/Sky1/MGP1WSB/pm_config/csupm_bin_config.c`
(as shipped: `PM_OPP_TABLE_CONFIG 0`) with the board's own headers and running it produces a
4096-byte image that differs from the live sector by **10 bytes in 4096** - the 3-byte
`timestamp` and the two checksum fields:

```
python tools/pmcf-diff.py <generated-blob> firmware/ms-r1_2026Q3.bin   # generated scratch blobs under temp/pmcf/ were deleted in the 2026-12-22 cleanup
  10 differing byte(s) in 4096:
    0x4-0x6    timestamp      0x10-0x12  crc1      0x14-0x17  crc2
```

All 3508 bytes of PMIC, PVT, OPP, the three fan blocks, NOC-idle, WDT and GPIO are identical.
MS-R1 is board **MGP1WSB**, so this board's PM config is published by CIX and Minisforum's
image is built from it. The same generator built with clang on X1 reproduces the R1 gcc build
the same way (timestamp + CRC only), so the format is fully reproducible offline; the
generator honours `SOURCE_DATE_EPOCH` (`csupm_bin_config.c:44-49`) for byte-exact rebuilds.

**My blob was the wrong struct version.** `pm_export_config.h` says `PM_CONFIG_VERSION 3.1` and
`csupm_bin_config.c:550` sets `length = sizeof(pm_export_config_crc_t)` = **3532**. The sector
in flash is v3.1/3532. What I wrote was **v3.0/3516** - a 16-byte-shorter layout, whose CRC
recomputes clean (so nothing about "the CRC was invalid" is true) but whose fields past the
v3.0→v3.1 growth point do not line up with what the PM firmware parses. Authoritative v3.1
offsets (from `offsetof()` over the vendor header, the scratch layout file was deleted in the 2026-12-22 cleanup; the layout is re-derived in `tools/pm-config-decode.py`):

| field | offset | size |
|---|---|---|
| `pmic_config` | 24 | 94 |
| `pvt_config` | 118 | 34 |
| `opp_config.opp_valid` | 152 | 1 |
| `opp_config.opps[0..12]` | 153 | 2756 |
| `fan_config[0..2]` | 2909 / 3047 / 3185 | 138 each |
| `noc_idle_config` | 3339 | 20 |
| `wdt_timeout` | 3399 | 4 |

Which sub-struct absorbed the 16 bytes between 3.0 and 3.1 is **not determined** - no v3.0
header is on this machine. What follows regardless: writing a 3516-byte layout into a region the
firmware parses as 3532 misaligns every field past that point, so the PM firmware reads fan,
NOC-idle, WDT and GPIO data from bytes that were never meant to be those fields. Undefined
behaviour in early boot is the expected consequence, and that is what the machine did.

Two further rules the vendor generator enforces and my hand-patch did not
(`csupm_bin_config.c:99-156`, `:408-450`): `sustained_idx < size <= 13` for every populated
domain; a **DSU** entry is mandatory; each CPU domain's sustained voltage must be within 200 mV
of DSU's and its frequency must satisfy `freq / 2 <= dsu_sustained_freq`; fan tables need
`2 <= rpm_table_items <= 9` with rpm/up-temp/down-temp strictly increasing. The OPP units are
`level` = MHz for CPU domains, `frequency` = kHz (populated for GPU only), and the fourth field
is a relative **pwrCost**, not milliwatts.

The corrected artifact exists and needs no guessing: `PM_OPP_TABLE_CONFIG=1` with CIX's own
ladder builds clean through the vendor validator, and `tools/pmcf-diff.py` shows the payload
change confined to `opp_config.opps` (`0x98-0xa88`, i.e. inside 152..2909) with the fan blocks,
PVT, NOC-idle and WDT byte-identical to the shipped sector. Building it is not the same as
flashing it: a write still needs the operator's explicit decision, with the current sector read
back first.


**What the sentinel values actually mean.** Both factory captures look blank in the PMIC and OPP
regions:

```
# temp\pmcf\ms-r1_2026Q3-3FC000.bin   sha256 aea5e989…  version 3.1  length 3532
# temp\pmcf\r1-spi-backup-3FC000.bin  sha256 ffe4d11f…  version 3.0  length 3516
  pmic_scheme    : INVALID (raw 2147483647)
  pmic opp_max[] : 65535 for all 13 domains
  edp_cfg[0..7]  : vr=7 cap=65535 i2c 7:7F.7 vboot=4095 mV delta=-1 mV   (all invalid)
  thermal_trip_soc: INVALID = 105 C      weight_valid: 1 (invalid)
  opp_valid      : 255  (OPP TABLES INVALID -> no DVFS)
```

That is now explained by the board source rather than by speculation. `MGP1WSB/pm_config/user_config.h:52-53`
sets `PM_PMIC_CONFIG 0` and `opp_config_custom.h:10` sets `PM_OPP_TABLE_CONFIG 0`, and the
generator memsets the whole struct to invalid before copying in only the sections that are
compiled on. So the blank PMIC rails and absent OPP ladder are **two switches left off in this
board's config**, not a chip limitation: `opp_max`, `edp_cfg` and the OPP tables all have real
definitions available in CIX's tree (`user_config.h:66-91` carries a full `edp_cfg` rail table with
`VR_MP2845` rails and per-domain power caps, and `common/pm_config/opp_config_custom.h` carries the
ladder). Note the two are independent: enabling OPP without `PM_PMIC_CONFIG` leaves `pmic_scheme`
invalid, which is exactly how the OPP-enabled build described above is configured, and how the
vendor's own non-OPP sector is configured.

`limits_get` returning `-13 (EACCES)` on all 12 SCMI perf domains is consistent with the firmware
having no ladder to expose for those domains. It is **not** evidence that DVFS cannot be
provisioned, and the earlier line in this file claiming "CPU DVFS is simply not provisioned by the
vendor" is withdrawn - CIX publishes the ladder and the switch; leaving it off is Minisforum's
board decision, which is exactly the work that falls to the board partner now.

## 4. Cost of the recovery, and how to get it back

The same-board image `ms-r1_2026Q3.bin` restored firmware **including the memory config**, so
the DDR-6400 tuning is gone:

| clock | before (6400 state, measured earlier) | now (post-reflash) |
|---|---|---|
| `ddrc*_dficlk` | 800 MHz | **687 MHz** |
| `ddrc*_aclk` | 1066 MHz | **916 MHz** |
| `ci700_gclk0` | 1.5 GHz | 1.5 GHz |
| `npu_memclk` | 750 MHz | 750 MHz |

`cat /sys/kernel/debug/clk/clk_summary`. Consequence: **any llama.cpp / STREAM number taken from
now on is measured on slower memory than the KNOWN-BAD BASELINE rows**, so it is not comparable
until the memory config is re-applied. The blobs are on the ESP: `post6400.bin` (976 B,
sha256 `01b58add…`) and `tq3.bin` (976 B, `f7cc2d1a…`); `memory_config` lives at SPI `0x3F8000`.
Re-applying it is another flash write, so it is **the operator's decision, not a step to be
taken casually** - after today, nothing gets written to SPI without the image identity and the
rollback being nailed down first.

## 5. Standing rules from this

1. **No writes to SPI `0x3FC000` (PMCF).** `firmware/pmconfig/pmcf-dvfs-*.bin` are DANGEROUS:
   they are structurally valid PMCF images that have been shown to prevent this machine from
   booting. They are kept for study, not for flashing.
2. Only ever flash an image whose board identity is proven for MS-R1. `cix_flash_all2_MGP1WSB_*`
   is a different SKU name and must not be used here. Same-board images we hold:
   `firmware/ms-r1_2026Q3.bin`, `firmware/r1-spi-backup.bin` (raw dumps; whether `FlashUpdate -f`
   accepts a raw dump is a separate open question - this recovery worked with `ms-r1_2026Q3.bin`).
3. Keep a same-board full SPI image on the rescue stick at all times, because it is the only
   recovery that is known to work on this machine.
4. A boot-path change is not "ready" because it parses. It is ready when it has been **booted**.
   No reboot into an untested entry, ever - not with `next_entry` (which is inert on this cfg
   anyway: no `load_env` block), not by hand.
5. Any risky boot needs the `sky1-wdt` watchdog armed. `r1-bootguard entry N` skipping the
   arm was a design defect.

## 6. Live artifacts

- Working config as it booted, byte-truth: `ab8b09d93590493df383d18ef6798e101eadacf81789da07edfaee46edee2164`
  saved on R1 at `/root/msr1/esp-live/GRUB.CFG.WORKING-20261222T1026`, plus
  `GRUB.CFG.before-fix2` and `GRUB.CFG.bak-PMCF-20261222-085940` alongside it.
- PMCF candidates extracted from our full dumps: `firmware/ms-r1_2026Q3.bin`,
  `firmware/r1-spi-backup.bin`.
- The sector that was in flash immediately before my write (`bd9c1fc8…`) is **not held anywhere**;
  it does not appear at `0x3FC000` in either dump we have (`ffe4d11f…` and `aea5e989…`).
  Unexplained, and recorded as unexplained.
- Ongoing kernel message since this boot: `usb usb10-port1: Cannot enable. Maybe the USB cable is
  bad?` every ~4 s - untriaged, relevant to the USB-C display work.
