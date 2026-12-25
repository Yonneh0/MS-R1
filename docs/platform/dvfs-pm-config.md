# Sky1 CPU DVFS and the PM config (`csu_pm_config`) — authoritative note

Single authoritative note on CPU DVFS and the PM firmware config for CIX Sky1 (MS-R1 = board
**MGP1WSB**. Impersonal voice; anything unproven is marked as such. No benchmark numbers appear
here by design.

**The measured brick mechanism** (why this note's rules exist): writing a hand-built **v3.0/3516**
PMCF blob to SPI `0x3FC000` made **every** boot entry fail identically — the sector is consumed by
BL2, upstream of GRUB, so no menu change could recover it. Recovery was a same-board full-SPI
re-flash (`ms-r1_2026Q3.bin`), which also reset the memory config (6400 → stock 5500; re-applied
per `firmware/MEM-6400.md`). The blob's CRCs were clean; the defect was struct **version** (§3).

## 1. What owns DVFS

- The **PM firmware** owns voltage and the actual clocks. It reads its config — `csu_pm_config` —
  from SPI flash at **`0x3FC000`** (flash type 4; magic **`PMCF`** at table offset `+0x0C`, per
  `FlashUpdate.h` `PMCFG_MAGIC_OFF`). Decode any dump with
  `python tools/pm-config-decode.py <file> [--offset 0x3FC000] [--all]`.
- The **kernel** reaches it through **SCMI perf domains**. The shipped config initialises **12
  performance domains** (`drivers/msr1-scmi-probe/README.md`: "the 12 performance domains with their
  limits/level/frequency"). With the shipped config, `limits_get` measures **`-13 (EACCES)`** on the
  domains — the limits interface is denied, so no DVFS ladder is exposed
  (`drivers/msr1-scmi-cpufreq/README.md`: "`DOMAIN_LIMITS` is already answered with `-EACCES`").
- Net: **the firmware ships no OPP table, so it exposes no DVFS of its own** — not because the
  hardware lacks it. CPU frequency control works via the `msr1-scmi-cpufreq` driver's built-in ladder
  instead (see [power-posture.md](power-posture.md) §2); the firmware PM config itself is unchanged.

## 2. Why there is no ladder today

Both enabling switches are off in the MS-R1 board tree:

- `MGP1WSB/pm_config/user_config.h:52-53` — `PM_PMIC_CONFIG 0`.
- `MGP1WSB/pm_config/opp_config_custom.h:10` — `PM_OPP_TABLE_CONFIG 0` (the file is a 225-byte stub).

The generator (`csupm_bin_config.c`) memsets the whole config invalid (`:544`,
`memset(&g_config, 0xff, …)`) and copies in only the sections whose switch is enabled — so with both
off, the OPP table is absent and `opp_valid` reads invalid.

**The real definitions exist in the tree; they are simply not compiled in for this board:**

- Rail / EDP config: `MGP1WSB/pm_config/user_config.h:66-91` (`edp_cfg`, `VR_MP2845`, per-domain
  `pwr_cap` / `vboot_mV`).
- The OPP ladder: `ref/cix_proprietary__cix_firmware/common/cix_config/common/pm_config/opp_config_custom.h`
  (also `ref/cix-src/common_cix_config_common_pm_config_opp_config_custom.h`). Per-domain
  numbers are **not** transcribed here — read the file.

So "no ladder" is a **build-configuration** fact, not a missing-vendor-data fact.

## 3. The format, and the version trap

- **v3.1 = 3532 bytes = `sizeof(pm_export_config_crc_t)`** (`csupm_bin_config.c:550`,
  `g_config.length = sizeof(pm_export_config_crc_t)`); **v3.0 = 3516**. `PM_CONFIG_VERSION` is 3.1 in
  `MGP1WSB/pm_config/pm_export_config.h:18-19`.
- **Layout offsets:** not restated here — the offset table lives in
  table below. Any image must match the struct version the PM firmware parses; a v3.0 blob against
  a v3.1 parser mismatches every field past the v3.0→v3.1 growth point (which sub-struct absorbed
  the 16 bytes is undetermined — no v3.0 header is on this machine). Authoritative v3.1 offsets,
  from `offsetof()` over the vendor header, re-derived in `tools/pm-config-decode.py`:

  | field | offset | size |
  |---|---|---|
  | `pmic_config` | 24 | 94 |
  | `pvt_config` | 118 | 34 |
  | `opp_config.opp_valid` | 152 | 1 |
  | `opp_config.opps[0..12]` | 153 | 2756 |
  | `fan_config[0..2]` | 2909 / 3047 / 3185 | 138 each |
  | `noc_idle_config` | 3339 | 20 |
  | `wdt_timeout` | 3399 | 4 |
- **Checksum:** two independent 32-bit accumulators over the 32-bit words — `cka = Σ u32`,
  `ckb = Σ (running cka)` (`double_check_sum()`, `csupm_bin_config.c:54-78`); these become `crc1` /
  `crc2`. The CRC fields are excluded while the sum is taken.
- **Units in an OPP entry** (`dvfs_opp_t`, `pm_export_config.h:119-124`): `level` = **MHz** for CPU
  domains; `frequency` = **kHz** (populated for GPU only) — confirmed by `dump_opp_config()` printing
  `freq(kHz)` (`csupm_bin_config.c:206`); the 4th field is a relative **`pwrCost`**, **not**
  milliwatts (`csupm_bin_config.c:218`), despite the header comment saying mW.

## 4. The supported route to change it

1. Build the **board copy** of the generator: `MGP1WSB/pm_config/Makefile` runs
   `gcc -Wall -Wno-overflow csupm_bin_config.c` and then executes it to emit `csu_pm_config.bin`.
2. Flip the switch in the **board tree** (e.g. `PM_OPP_TABLE_CONFIG`), not a vendored copy.
3. Run it; it validates itself with `check_opp_table()` (`:99`) and `check_fan_table()` (`:422`) —
   size ≤ `DOMAIN_MAX_OPP_ENTRIES` (13), a DSU entry present, sustained freq/volt cross-checked
   against DSU, fan rpm/up_temp/down_temp strictly increasing, `rpm_table_items` in 2..9.
4. **Provenance:** an unmodified build reproduces the flashed sector to within timestamp + CRC;
   `SOURCE_DATE_EPOCH` (`csupm_bin_config.c:43-49`, `BuildTime()`) pins the timestamp so rebuilds are
   byte-identical. **Reproduce-or-don't-write** — if a hand-built blob does not reproduce the
   known-good sector, do not flash it.

Per-board copies differ, so the **MS-R1/MGP1WSB** copy is the one to build: `pm_export_config.h` is
6760 B (MGP1WSB) vs 6277 B (Orion O6); `csupm_bin_config.c` 20182 B vs 18454 B.

## 5. Standing rules

- **No hand-patched blobs.** `firmware/pmconfig/pmcf-dvfs-*.bin` are **v3.0-era and must never be
  flashed** (version mismatch against the v3.1 parser; see §3).
- **Nothing is written to `0x3FC000`** without: operator go-ahead, a fresh `-r 4` read-back stashed,
  and a byte-exact rollback identified.
- A sector write is not "ready" because it parses or validates — it is ready when the **machine
  booted from it**, once, with rollback in hand. No reboot into an untested boot path, ever.
- Keep a same-board full SPI image (`firmware/ms-r1_2026Q3.bin`) on the rescue stick at all times;
  it is the only recovery known to work on this machine. `cix_flash_all2_MGP1WSB_*` is a different
  SKU name and must not be used here.

## 6. Open questions (stated as open — not resolved)

- Which sub-struct absorbed **16 bytes** between v3.0 (3516) and v3.1 (3532)? No v3.0 header is
  present on this machine to diff against.
- Does the PM firmware **validate `version` / `length`** at parse time, or silently mis-read a
  mismatched struct? Unproven.
- Does SCMI `level_set` **work once OPP is enabled**? Never tested (limits are `-EACCES` today, §1).
- What is the **kernel driver contract**? The driver answers frequency from its built-in CIX
  `opp_config_custom.h` ladder (§2). `pmcf-opps.h` is a generation artifact from the v3.0 candidate
  and is not the ladder source.
