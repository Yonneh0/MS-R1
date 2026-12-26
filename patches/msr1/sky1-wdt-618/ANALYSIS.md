# sky1-wdt → Linux 6.18 port — analysis

**Agent:** wdt (subagent of lead) · **Date:** 2026-12-25 · **Status: UNBUILT.**
R1 (build box) is down; nothing in this document was compiled, loaded, or tested on hardware.
Every kernel claim below is cited to a fetched source (URL + file:line) or tagged **UNVERIFIED**.
Board facts are cited as "lead measurement".

Ground facts used (lead measurement, not re-derived): MS-R1 / CIX CP8180 "Sky1", DT boot `acpi=off`,
Debian 12, vendor `6.6.10-cix-build-generic`; live DT has `soc@0/watchdog@16003000`,
`compatible = "cix,sky1-wdt"`, `status = "okay"`; 6.6 driver prints
`sky1-wdt 16003000.watchdog: registeration successful`; `/sys/class/watchdog/watchdog0`:
`dev=242:0 timeout=30 max_timeout=0 status=0x8000 nowayout=0 state=active`; writing `V` to
`/dev/watchdog0` → `Device or resource busy`; firmware `last sw reboot reason:0x143` = AP_AWDT;
6.18 build tree `/usr/src/linux-6.18.71` = v6.18.71 base + CIX patches-6.18 + lead fixes,
`LOCALVERSION="-msr1"` → `6.18.71-msr1+`; reference 6.6 tree `/usr/src/linux-cix-6.6`
(`cix_p1_k6.6_master` tip `9c2c8c53a`).

> **Corrections applied by lead after this report was filed (2026-12-25).** Two claims in the
> original text were inherited from the task brief, not measured, and are **withdrawn**: (a) that
> the firmware word `0x143` (`AP_AWDT`) records *this* watchdog biting, and (b) that a kernel
> without this driver "resets at last-pet+30 s regardless of progress". Both were wrong or
> unestablished — the report's own §5a is what disproves them: `sky1_wdt_shutdown()` runs on the
> kexec path and reprograms the counter to ~3.26 days, and lead's control experiment (self-kexec of
> the healthy 6.6 kernel, fired 2026-12-25 23:44:57 UTC) then produced **no reset at all in 40+
> minutes**, it just stopped answering. Whether `sky1-wdt@0x16003000` is the block firmware calls
> `AP_AWDT` was never established, and our 6.18 config has the `dst` reboot-reason writer disabled,
> so that register can never describe a 6.18 kernel. The port, the API audit, the 290-patch survey
> and the probe analysis are unaffected. Record: `docs/platform/kernel-upgrade.md` §10.4 and
> `README.md` next to this file.

---

## 0. TLDR

1. **Does a known-good newer-set port exist? NO.** Verified at filename *and* content level across
   all **290** patches in `cixtech/cix-linux-main` (`patches-6.18`: 105, `patches-7.0`: 96,
   `patches-7.3`: 89; repo cloned @ `main`): none adds a `cix,sky1-wdt` driver. The only watchdog
   patch in any set is `0055-watchdog-sbsa-Update-the-value-of-the-refresh-regist.patch`
   (ARM SBSA generic watchdog — different IP, unrelated). Only that one patch touches
   `drivers/watchdog/` or `bindings/watchdog/` in any set. Consistent with lead's `ls` of the
   patched 6.18 tree. **The 6.6 driver must be ported by hand — done, see §3/§7.**
2. **Can it probe on our DTB? YES (high confidence).** The driver is self-contained: it ioremaps
   **two of its own** MMIO regions and builds its own regmaps (`sky1_wdt.c:255,259-260,267,271-272`);
   it never touches syscon/`cix,sky1-srcsyscon`, never requests the DT interrupt, clock, or reset
   (no `request_irq`/`clk_get`/reset API anywhere in the file). So the srcsyscon provider not
   binding on 6.18 is **irrelevant to this driver**. Requirements: DT node `compatible =
   "cix,sky1-wdt"` + `status = "okay"` (present — lead measurement), ≥2 `reg` entries (vendor
   `sky1.dtsi:3198-3204` has exactly two: `0x16003000/0x1000` ctrl + `0x16008000/0x1000` refresh;
   the live DTB must carry both because 6.6 probes successfully — deduction, §3.4), driver compiled.
3. **The one action:** build the ported driver **into** the 6.18 kernel (in-tree,
   `CONFIG_SKY1_WATCHDOG=y`) before the boot experiment. It is the only thing that makes 6.18 pet
   the hardware at all — without it the kernel has no watchdog support on a board whose DT node is
   `status = "okay"`, so nothing can be configured, fed, or reported, whatever the hardware's own
   deadline turns out to be. *The earlier wording here ("any 6.18 boot resets at last-pet+30 s
   regardless of boot progress") is withdrawn — see the correction block above and §6.* Files
   delivered in this directory (`sky1_wdt.c`, `Makefile`, `Kconfig.snippet`, plus the verbatim
   `vendor-sky1_wdt-6.6.c` for diffing); recipe §4. **UNBUILT.**
4. **Bonus finding (kexec):** on the kexec path the 6.6 driver's own platform `.shutdown` hook
   **does** run (`kernel_kexec` → `kernel_restart_prepare` → `device_shutdown` →
   `platform_shutdown`, kexec_core.c:1201 + reboot.c:112-115 + platform.c:1397-1407,1455) and
   reprograms the offset to `SKY1_WDT_MAX_TIME` (sky1_wdt.c:338-352) — so a kexec *from 6.6*
   nominally extends the fuse to ~3.26 days rather than leaving 30 s, **if** the hardware honors a
   mid-count offset rewrite (UNVERIFIED; the driver's own suspend path relies on the same mechanic,
   sky1_wdt.c:366). The 30 s scenario applies to crashes/hard power-cycles and to any boot where
   that hook didn't run. The watchdog *core* contributes nothing on kexec: its reboot notifier acts
   only on SYS_DOWN/HALT/POWER_OFF (watchdog_core.c:164) and isn't even registered for this driver
   (watchdog_core.c:302-317); the `.restart` force-reset op is a restart handler that kexec never
   calls (reboot.c:255-258 vs kexec_core.c:1153-1217).

---

## 1. Driver source located (vendor 6.6 tree)

Repo `cixtech/cix_opensource__linux`, branch `cix_p1_k6.6_master` (default-branch confirmed via
API; repo id 1066092527).

| Item | Path | Fetch |
|---|---|---|
| Driver | `drivers/watchdog/sky1_wdt.c` (431 lines, 12,358 B) | `https://raw.githubusercontent.com/cixtech/cix_opensource__linux/cix_p1_k6.6_master/drivers/watchdog/sky1_wdt.c` |
| Kconfig | `drivers/watchdog/Kconfig:1050-1062` | same repo, `drivers/watchdog/Kconfig` |
| Makefile | `drivers/watchdog/Makefile:102` | same repo, `drivers/watchdog/Makefile` |
| DT binding | `Documentation/devicetree/bindings/watchdog/sky1-watchdog.yaml` (1,045 B) | same repo |
| SoC dtsi | `arch/arm64/boot/dts/cix/sky1.dtsi:3198-3211` | same repo |

The file is identified beyond doubt by the vendor typo at `sky1_wdt.c:324`:
`dev_info(dev, "registeration successful\n");` — matches lead's 6.6 dmesg exactly
(`DRIVER_NAME "sky1-wdt"` at :22, platform device `16003000.watchdog`).

Kconfig stanza (verbatim, `drivers/watchdog/Kconfig:1050-1062`):

```
config SKY1_WATCHDOG
	tristate "SKY1 Watchdog"
	depends on ARCH_CIX
	depends on OF
	select WATCHDOG_CORE
	help
	  This is the driver for the hardware watchdog
	  on the Cixtech SKY1 and later processors.
	  If you have one of these processors and wish to have
	  watchdog support enabled, say Y, otherwise say N.

	  To compile this driver as a module, choose M here: the
	  module will be called sky1_wdt.
```

Makefile hunk (verbatim, `drivers/watchdog/Makefile:102`): `obj-$(CONFIG_SKY1_WATCHDOG) += sky1_wdt.o`

Binding (`sky1-watchdog.yaml`): `compatible: const: cix,sky1-wdt`; `reg: maxItems: 1`;
`interrupts: maxItems: 1`; `clocks: maxItems: 1`; required: compatible/reg/interrupts/clocks;
example `reg = <0x0 0x16003000 0x0 0x10000>;`, `interrupts = <GIC_SPI 175 …>`.
**The binding contradicts both the driver and the dtsi** (see §3.4) — vendor doc bug, noted not fixed.

SoC dtsi node (verbatim, `sky1.dtsi:3198-3204`):

```
		watchdog: watchdog@16003000 {
			compatible = "cix,sky1-wdt";
			reg = <0x0 0x16003000 0x0 0x1000
			       0x0 0x16008000 0x0 0x1000>;
			interrupts = <GIC_SPI 376 IRQ_TYPE_LEVEL_HIGH>;
			status = "disabled";
		};
```

(Two reg regions: ctrl @0x16003000, refresh @0x16008000, 4 KiB each; dtsi default `disabled` —
the board DTB enables it, lead measurement.) The adjacent SRC node (`sky1.dtsi:3206-3211`) is
`reset-controller@16000000`, `compatible = "cix,sky1-src", "syscon"` — note the vendor dtsi carries
`"syscon"`, while the board DTB's `cix,sky1-srcsyscon` (lead measurement) does not. Irrelevant to
this driver (§3.3), relevant to anything that phandles to SRC.

Verbatim original saved as `vendor-sky1_wdt-6.6.c` (byte-identical copy of the fetched file).

---

## 2. Newer CIX patch sets — no port exists (checked first, as instructed)

Method: cloned `cixtech/cix-linux-main` @ `main` (single branch; patch sets are directories, not
branches/tags — repo has 0 tags). README maps `patches-6.18`→v6.18.x LTS, `patches-7.0`→v7.0,
`patches-7.3` present; build recipe is `git am ../cix-linux-main/patches-7.0/*.patch`.

| Set | Patches | sky1/wdt content hits | Watchdog-driver hits |
|---|---|---|---|
| `patches-6.18` | 105 | clk/reset/pinctrl/PCI/DRM/sound/audss/dst — none a WDT driver | none |
| `patches-7.0` | 96 | same classes | none |
| `patches-7.3` | 89 | same classes | none |

Checks run on all 290 `.patch` files: (a) filename grep `watchdog|wdt|sky1`; (b) content grep
`sky1.wdt|sky1_wdt|cix,sky1`; (c) content grep for patches touching `drivers/watchdog` or
`bindings/watchdog`; (d) added-line grep `^\+.*(watchdog|wdt)`. Result: the **only** watchdog patch
in any set is `0055-watchdog-sbsa-Update-the-value-of-the-refresh-regist.patch` (ARM SBSA generic
watchdog — not CIX IP); it is the only patch touching `drivers/watchdog/` in all three sets.
Content-grep (b) hits are all other-subsystem patches that merely mention `cix,sky1*` compatibles
(e.g. `00050-dt-bindings-soc-cix-add-sky1-audss-cru-controller.patch`, `00059/00060/00061/00062`
reset, `00481/00482/00484/00485` pinctrl, `00305` PCIe, `0009` remoteproc, `00066` cix_dst).
Cross-check: lead's `ls drivers/watchdog/` on the fully patched 6.18.71 tree shows no sky1/cix
entry — consistent.

**Conclusion: no known-good newer-core port of `cix,sky1-wdt` exists in any public CIX patch set.**
Hand port required (§3). Side finding: `0066-add-cix_dst-driver.patch` (present in all three sets)
adds `include/linux/soc/cix/mntn_public_interface.h` (202 lines) and the `cix_dst` driver — i.e.
the `#ifdef CONFIG_CIX_DST` block in the driver (§3.5) has its header dependency satisfied in the
6.18/7.x trees; that patch also defines `config PLAT_MNTNDUMP` with `depends on SKY1_WATCHDOG &&
PLAT_BBOX` (patch line 207) and references `MODID_AP_AWDT_BL31` (line 1490) — CIX expects a
`SKY1_WATCHDOG` symbol that their upstream sets never ship.

---

## 3. Port to 6.18

### 3.1 Base selection (tag verified, not assumed)

- `torvalds/linux` has **no** `v6.18.71` tag (API: `GET /repos/torvalds/linux/git/ref/tags/v6.18.71`
  → 404 "Not Found"); it has `v6.18` (tag object `f7b88edb52c8dd01b7e576390d658ae6eef0e134`).
- `gregkh/linux` (official stable mirror) **has** `v6.18.71` (tag object
  `a849c6633f4e865182d82e7565465e850263eb4c`) and `v6.18` (same object as torvalds).
- All 6.18 citations below are from **`gregkh/linux` @ `v6.18.71`** via
  `https://raw.githubusercontent.com/gregkh/linux/v6.18.71/...` — the exact base of
  `/usr/src/linux-6.18.71`. Stable-patch deltas between v6.18 and v6.18.71 inside
  `drivers/watchdog/` were not individually diffed (**UNVERIFIED**), but every cited file is the
  v6.18.71 text itself, so citations are exact for the build base.

### 3.2 API delta analysis — result: ZERO changes required

Every kernel API the driver touches is present with an identical signature in v6.18.71. The ported
file (`sky1_wdt.c`) is the vendor file verbatim plus a non-functional header comment.
Evidence (all `gregkh/linux@v6.18.71`):

| Driver uses | v6.18.71 location | Delta |
|---|---|---|
| `struct watchdog_device` `.parent .info .ops .min_timeout .timeout .max_hw_heartbeat_ms .bootstatus .status` | `include/linux/watchdog.h:98-126` (fields :100,:102,:103,:108,:106,:111,:105,:117) | none — byte-identical struct to the vendor 6.6 header (`wdt` scratch copy `watchdog-6.6-vendor.h:94-122`) |
| `WDOG_HW_RUNNING` status bit; `set_bit(..., &wdd->status)` | `watchdog.h:122` (bit 3); `status` is `unsigned long` :117 | none |
| `struct watchdog_ops` `.owner .start .ping .set_timeout .restart` | `watchdog.h:47-60` (owner :48, start :50, ping :52, set_timeout :54, restart :57) | none — **`.owner` was NOT removed** (task asked; it is still there and used: `watchdog_dev.c:892` `try_module_get(wdd->ops->owner)`, `:1079` `cdev.owner`) |
| `struct watchdog_info` `.options .identity` | `include/uapi/linux/watchdog.h:18-22` | none |
| `WDIOF_SETTIMEOUT` / `WDIOF_MAGICCLOSE` / `WDIOF_KEEPALIVEPING` / `WDIOF_CARDRESET` | `uapi/linux/watchdog.h:46` (0x80) / `:47` (0x100) / `:51` (0x8000) / `:44` (0x20) | none |
| `WATCHDOG_NOWAYOUT` | `watchdog.h:128` | none |
| `watchdog_set_drvdata` / `watchdog_get_drvdata` | `watchdog.h:198-206` | none |
| `watchdog_set_nowayout` / `watchdog_active` / `watchdog_hw_running` | `watchdog.h:147-151` / `:132-135` / `:141-144` | none |
| `watchdog_stop_on_reboot()` / `watchdog_stop_on_unregister()` (task asked) | `watchdog.h:154-157` / `:160-163` | **exist** (inline setters for `WDOG_STOP_ON_REBOOT`/`WDOG_STOP_ON_UNREGISTER`); the sky1 driver uses neither |
| `WDT_CORE_*` macros (task asked) | — | **do not exist** in v6.18.71 `include/linux/watchdog.h` or `include/uapi/linux/watchdog.h`; the status-bit macros are `WDOG_*` (`watchdog.h:119-124`) and the uapi flags are `WDIOF_*`/`WDIOS_*`/`WDIOC_*` (`uapi:24-55`). Reported as asked; nothing to port. |
| `watchdog_init_timeout(wdd, parm, dev)` | decl `watchdog.h:220-221`; impl `drivers/watchdog/watchdog_core.c:119-156` | none — same semantics (module param → DT `timeout-sec` → fallback; `watchdog_core.c:130-148`) |
| `watchdog_set_restart_priority(wdd, 128)` | decl `watchdog.h:219`; impl `watchdog_core.c:234-238` | none |
| `devm_watchdog_register_device(dev, wdd)` | decl `watchdog.h:230`; impl `watchdog_core.c:434-455` | none |
| registration validation `!ops->start || (!ops->stop && !max_hw_heartbeat_ms)` → `-EINVAL` | `watchdog_core.c:248-249` | none — driver has **no `.stop`** but **does** set `max_hw_heartbeat_ms` (`sky1_wdt.c:285`), so it passes; had it set neither, registration would fail on 6.18 exactly as on 6.6 |
| `devm_regmap_init_mmio_clk(dev, NULL, base, &cfg)` | `include/linux/regmap.h:1143-1144` (macro), `struct regmap_config` :399 | none |
| `regmap_read` / `regmap_write` | unchanged | none |
| `devm_platform_ioremap_resource(pdev, 0/1)` | `include/linux/platform_device.h:67,83` | none |
| `platform_driver` `.probe` (int) / `.shutdown` (void) | `platform_device.h:232` / `:234` | none — note `.remove` is **void** in 6.18 (`:233`); driver defines no `.remove`, so no impact |
| `SIMPLE_DEV_PM_OPS`, `module_platform_driver`, `of_match_ptr`, `ACPI_PTR`, `alloc_workqueue`, `queue_delayed_work_on`, `msecs_to_jiffies`, `mdelay` | unchanged macros/APIs | none |

Conclusion: **the 6.6→6.18 delta touches nothing this driver uses.** The port is the vendor file
verbatim (plus header comment); every quirk below is preserved deliberately for behavioural
fidelity, not overlooked:

- `sky1_wdt.c:324` — `"registeration successful"` typo (kept; it is the fingerprint lead used).
- `sky1_wdt.c:78` — `if (!wcs_val & SKY1_WDT_WCS_ENABLE)` parses as `(!wcs_val) & BIT(0)`: the
  ENABLE bit is only set when WCS reads zero. Kept.
- `sky1_wdt.c:285` — `max_hw_heartbeat_ms = SKY1_WDT_MAX_TIME` (0x44B82 = 281 474) assigns a
  seconds-based value to a field documented in milliseconds (`watchdog.h:81-83`). Kept. (This also
  explains lead's `max_timeout=0` sysfs reading: the driver never sets `max_timeout`, and
  `max_hw_heartbeat_ms` "replaces max_timeout if specified", `watchdog.h:77-79`; sysfs `max_timeout`
  is read-only and shows `wdd->max_timeout` = 0, `watchdog_dev.c:536-543`.)
- No `.stop` op (`sky1_wdt.c:221-227`) and no `.remove` → cannot be stopped via `/dev/watchdog`
  (§5c) and `rmmod` leaks the workqueue / leaves the HW unfed (§6). Kept.
- `sky1_wdt.c:244-249` — `#ifdef CONFIG_CIX_DST` gate on `check_himntn(HIMNTN_AP_WDT)`; header
  `mntn_public_interface.h` is provided by CIX patch 0066 in all three sets (§2). Whether the bare
  `<mntn_public_interface.h>` include resolves in the 6.18 tree is **UNVERIFIED**; if
  `CONFIG_CIX_DST` is unset the block compiles out, so the file builds either way.

### 3.3 The syscon/regmap question — answered: the driver does NOT use syscon

The driver obtains its regmaps **directly from its own DT resources**, never via syscon:

- `sky1_wdt.c:255` `base_ctrl = devm_platform_ioremap_resource(pdev, 0);`
- `sky1_wdt.c:259-260` `wdt->regmap_ctrl = devm_regmap_init_mmio_clk(dev, NULL, base_ctrl, &sky1_wdt_regmap_config);`
- `sky1_wdt.c:267` `base_fresh = devm_platform_ioremap_resource(pdev, 1);`
- `sky1_wdt.c:271-272` same for `regmap_fresh`.

No `#include <linux/mfd/syscon.h>`, no `syscon_*` call anywhere in the file (verified over all 431
lines). **Therefore the `cix,sky1-srcsyscon` provider not binding on 6.18 cannot block this
driver's probe.** For completeness, the 6.18 syscon contract (in case anything else phandles to
SRC): `syscon_node_to_regmap()` only auto-creates a regmap when the target node is compatible
`"syscon"` (`drivers/mfd/syscon.c:272-276`, gate at :274) or was registered via
`of_syscon_register_regmap()` (`syscon.c:207-242`); otherwise `-EINVAL` (`syscon.c:182-187`);
`syscon_regmap_lookup_by_phandle()` just routes through it (`syscon.c:294-315`). The vendor dtsi's
SRC node carries `"syscon"` (`sky1.dtsi:3207`); the board DTB's `cix,sky1-srcsyscon` (lead
measurement) would not qualify — relevant to `reset-sky1.c`/other SRC consumers per lead, **not**
to sky1-wdt.

The lead's 6.6 dmesg line `debugfs: Directory '16003000.watchdog' with parent 'regmap' already
present!` is explained by the driver itself: both regmaps are created with
`devm_regmap_init_mmio_clk(dev, NULL, …)` → both debugfs dirs are named after the platform device
(`16003000.watchdog`) under `regmap/` → the second creation collides. Benign vendor noise; expect
it on 6.18 too.

### 3.4 DT reg resolution (binding vs driver vs dtsi)

The binding yaml says `reg: maxItems: 1` with a 64 KiB example region and GIC SPI 175; the driver
needs **two** resources (`devm_platform_ioremap_resource(pdev, 0)` and `(pdev, 1)`,
`sky1_wdt.c:255,267`); the vendor dtsi has exactly two 4 KiB regions (ctrl 0x16003000, refresh
0x16008000, `sky1.dtsi:3200-3201`) and GIC SPI 376. The binding is simply wrong/stale (vendor doc
bug). Consequence for our DTB: since 6.6 probes successfully on the board (lead measurement —
"registeration successful"), the live DTB **must** carry ≥2 reg entries; a single-entry reg would
make `devm_platform_ioremap_resource(pdev, 1)` fail and probe would abort before the success
message. (**Deduction** from source + lead measurement; the exact live DTB reg cells are
UNVERIFIED — not readable with R1 down.) The driver never requests the DT interrupt or clock, so
the binding's `interrupts`/`clocks` "required" entries are irrelevant to probing.

### 3.5 Probe-ability verdict on 6.18

Probe succeeds iff: (a) DT node `compatible = "cix,sky1-wdt"` present + `status = "okay"` — yes
(lead measurement); (b) ≥2 reg entries — yes by deduction (§3.4); (c) driver built/loaded — the
only missing piece, delivered here. No syscon/clock/reset/interrupt dependency (§3.2-§3.4). The
`CONFIG_CIX_DST` block is optional (§3.2). Verdict: **it will probe on our DTB once compiled in.**
(Not tested — R1 down.)

---

## 4. Build / verify recipe for lead — **UNBUILT, nothing below has been run**

### (a) Out-of-tree module

`wdt/Makefile` follows the repo convention `KDIR ?= /lib/modules/$(uname -r)/build`:

```sh
# On the 6.6-live box (builds against the running kernel's build dir):
cd <dir-with-sky1_wdt.c+Makefile>
make                                    # KDIR defaults to /lib/modules/$(uname -r)/build

# Against the 6.18 tree on R1 (once back):
make KDIR=/usr/src/linux-6.18.71 modules
# equivalently:  make -C /usr/src/linux-6.18.71 M=$PWD modules
```

Prerequisite for the 6.18 tree: it must be configured and prepared (`.config` + `Module.symvers`
present). If `/usr/src/linux-6.18.71` is not a full build tree:

```sh
make -C /usr/src/linux-6.18.71 olddefconfig
make -C /usr/src/linux-6.18.71 modules_prepare
```

Verify the artifact matches the target kernel **before** loading:

```sh
modinfo -F vermagic sky1_wdt.ko     # expect leading field: 6.18.71-msr1+
uname -r                            # on the booted 6.18.71-msr1+ kernel — must match vermagic's first field
modinfo sky1_wdt.ko | grep -E 'name|license|vermagic'
```

`LOCALVERSION="-msr1"` → `6.18.71-msr1+`; confirm the tree really produces that with
`make -C /usr/src/linux-6.18.71 kernelversion` and by checking `EXTRAVERSION`/`LOCALVERSION`
handling in the top Makefile / `scripts/setlocalversion`. Install (module form):

```sh
make -C /usr/src/linux-6.18.71 M=$PWD modules_install   # or copy sky1_wdt.ko into
# /lib/modules/6.18.71-msr1+/kernel/drivers/watchdog/ and run: depmod -a 6.18.71-msr1+
modprobe sky1_wdt
dmesg | grep -i sky1        # expect: sky1-wdt 16003000.watchdog: registeration successful
cat /sys/class/watchdog/watchdog0/state     # expect: active
cat /sys/class/watchdog/watchdog0/identity  # expect: sky1, watchdog
```

### (b) In-tree form (recommended: `=y`)

1. Copy `sky1_wdt.c` → `/usr/src/linux-6.18.71/drivers/watchdog/sky1_wdt.c`.
2. Add to `drivers/watchdog/Makefile`: `obj-$(CONFIG_SKY1_WATCHDOG) += sky1_wdt.o`
   (vendor placement: line 102 of the 6.6 tree, after `SUNPLUS_WATCHDOG`).
3. Add the stanza in `wdt/Kconfig.snippet` to `drivers/watchdog/Kconfig` (vendor placement:
   lines 1050-1062, between `SUNPLUS_WATCHDOG` and the X86 section). **Caveat:** it says
   `depends on ARCH_CIX` — verify that symbol exists in the 6.18 tree; if not, relax (e.g.
   `depends on COMPILE_TEST || ARCH_CIX`). Out-of-tree builds ignore Kconfig entirely.
4. Config symbols (v6.18.71 `drivers/watchdog/Kconfig`):

| Symbol | Line | Value for this port | Note |
|---|---|---|---|
| `WATCHDOG` | :7-29 | `y` | menu "Watchdog Timer Support" |
| `WATCHDOG_CORE` | :33-39 | `y` (or `m`) | auto-`select`ed by `SKY1_WATCHDOG` |
| `SKY1_WATCHDOG` | snippet | `y` (recommended) or `m` | `select WATCHDOG_CORE`, `depends on OF` |
| `WATCHDOG_HANDLE_BOOT_ENABLED` | :50-59 | `y` | **default y** (:52); see §5b |
| `WATCHDOG_NOWAYOUT` | :41-48 | `n` | default n; lead measured `nowayout=0` |
| `WATCHDOG_OPEN_TIMEOUT` | :61-68 | `0` | default 0 = infinite; cmdline `watchdog.open_timeout=` overrides |
| `WATCHDOG_SYSFS` | :70-74 | `y` | CIX defconfigs set it |

The CIX defconfigs (`cix-linux-main/config/config-6.18.defconfig`, also `-7.0`/`-7.3`) already
carry `CONFIG_WATCHDOG=y`, `CONFIG_WATCHDOG_SYSFS=y`, `CONFIG_WATCHDOG_HRTIMER_PRETIMEOUT=y`,
pretimeout governors, and no `HANDLE_BOOT_ENABLED`/`NOWAYOUT`/`OPEN_TIMEOUT` lines → Kconfig
defaults apply (y / n / 0). After configuring: `grep SKY1_WATCHDOG .config` must show `=y` (or
`=m`); build (`make -C /usr/src/linux-6.18.71` or at minimum
`make -C /usr/src/linux-6.18.71 drivers/watchdog/sky1_wdt.o` on a prepared tree). For `=m` repeat
the vermagic check from (a); for `=y` there is no `.ko`/vermagic — the driver is in `vmlinux`.

**Nothing above was executed. R1 is down. UNBUILT/UNTESTED.**

---

## 5. kexec / watchdog interaction (6.18.71 citations; the vendor 6.6 core is equivalent on every path below)

### (a) Does the watchdog core stop a running watchdog on the kexec path?

**The core's stop logic never runs on kexec — but the driver's own `.shutdown` hook does.**

- `kernel_kexec()` (`kernel/kexec_core.c:1153`), non-`preserve_context` branch
  (`:1199-1214`): `kexec_in_progress = true;` → **`kernel_restart_prepare("kexec reboot")` (:1201)**
  → `migrate_to_reboot_cpu() (:1202)` → `syscore_shutdown() (:1203)` → `cpu_hotplug_enable()
  (:1211)` → `machine_shutdown() (:1213)` → `kmsg_dump(KMSG_DUMP_SHUTDOWN) (:1216)` →
  `machine_kexec(kexec_image) (:1217)`.
- `kernel_restart_prepare()` (`kernel/reboot.c:110-116`) runs
  `blocking_notifier_call_chain(&reboot_notifier_list, SYS_RESTART, cmd)` (**:112**) and
  **`device_shutdown()` (:115)**. So reboot notifiers *do* fire on kexec, with `SYS_RESTART`.
- The watchdog core's reboot notifier (`drivers/watchdog/watchdog_core.c:158-176`) acts **only**
  on `SYS_DOWN || SYS_HALT || SYS_POWER_OFF` (**:164**) — never `SYS_RESTART` — and it is
  registered only when `WDOG_STOP_ON_REBOOT` is set (`watchdog_core.c:302-317`), which happens
  only via `watchdog_stop_on_reboot()` or the `stop_on_reboot` module param (default `-1`,
  `watchdog_core.c:47-49`). The sky1 driver calls neither → **no reboot notifier is registered at
  all** → nothing in the core stops the watchdog on reboot, halt, poweroff, *or* kexec.
- `device_shutdown()` (`drivers/base/core.c:4871-4873`, "call ->shutdown() on each device") →
  `platform_bus_type.shutdown = platform_shutdown` (`drivers/base/platform.c:1455`) →
  `if (drv->shutdown) drv->shutdown(dev)` (`platform.c:1406-1407`) → **the vendor driver's
  `sky1_wdt_shutdown()` runs on the kexec path** (`sky1_wdt.c:338-352`): if the HW is running it
  reprograms the offset to `SKY1_WDT_MAX_TIME`, pings, and prints
  `"Device shutdown: Expect reboot!"`. (Same hook runs on normal reboot via
  `kernel_restart_prepare`, and on halt/poweroff via `kernel_shutdown_prepare`,
  `reboot.c:312-319`.)
- The `.restart` op (`sky1_wdt_restart`, `sky1_wdt.c:71-94`: offset→0, `mdelay(500)` → forced HW
  reset) is registered as a **restart handler** (`watchdog_core.c:319-326`,
  `register_restart_handler`) and runs only via `do_kernel_restart()` (`reboot.c:255-258`) from
  `kernel_restart()` (`reboot.c:297-309`). **`kernel_kexec()` never calls `do_kernel_restart()`**
  — it goes straight to `machine_kexec()`. So the force-reset path is skipped on kexec.
- `machine_shutdown()` on arm64 is `smp_shutdown_nonboot_cpus(reboot_cpu)`
  (`arch/arm64/kernel/process.c:90-93`; declared `include/linux/reboot.h:62`) — CPU teardown only,
  no watchdog interaction. `machine_kexec()` (`arch/arm64/kernel/machine_kexec.c:166`) jumps via
  `cpu_soft_restart`/`arm64_relocate_new_kernel` — no watchdog interaction.
- `kexec_load` (image loading) itself touches nothing; only the jump (`kexec -e` /
  `reboot --kexec` → `kernel_kexec`) runs the above. The `CONFIG_KEXEC_JUMP` `preserve_context`
  flow (`kexec_core.c:1164-1197`) is a freeze/dpm-suspend flow that does **not** call
  `kernel_restart_prepare` either (no `device_shutdown`, no notifiers).

**Answer:** kexec does *not* bypass shutdown handling entirely — `device_shutdown()` runs, so the
driver's `.shutdown` fires and nominally extends the fuse to `SKY1_WDT_MAX_TIME` (~3.26 days at the
driver's 1 GHz arithmetic, `sky1_wdt.c:40,45,348`), **provided the hardware honors an offset
rewrite mid-count (UNVERIFIED — the driver's own suspend path does the same, `sky1_wdt.c:366`)**.
The core contributes nothing on any path for this driver, and the `.restart` force-reset is skipped.

### (b) What `CONFIG_WATCHDOG_HANDLE_BOOT_ENABLED` does

Kconfig (`drivers/watchdog/Kconfig:50-59`, default **y**): "ping watchdog devices that were
enabled before the driver has been loaded until control is taken over from userspace using the
/dev/watchdog file. If you say N here, the kernel will not update the watchdog on its own. Thus if
your userspace does not start fast enough your device will reboot."

Implementation: `watchdog_dev.c:60-61` (`handle_boot_enabled = IS_ENABLED(...)`); at character-dev
registration (`watchdog_cdev_register`, `:1025-1114`): if `watchdog_hw_running(wdd)` (**:1102** —
i.e. the `WDOG_HW_RUNNING` bit is already set) → pin the module + `get_device` + if
`handle_boot_enabled` start the keepalive hrtimer immediately (**:1105-1107**), else print
`"watchdog%d running and kernel based pre-userspace handler disabled"` (**:1109**). The keepalive
worker (`:204-227`) then pings while `watchdog_hw_running(wdd) && !watchdog_past_open_deadline()`
(**:214**); the deadline is `open_timeout ? now+open_timeout : KTIME_MAX` (`:65-74`, set at
registration `:1096`), and `CONFIG_WATCHDOG_OPEN_TIMEOUT` defaults to **0** = infinite
(`Kconfig:61-68`; cmdline `watchdog.open_timeout=`, module param `watchdog_dev.c:1327-1330`,
mode 0644 = runtime-writable; `handle_boot_enabled` param mode 0444 = boot-time only,
`watchdog_dev.c:1322-1325`).

**Does it keep petting a DT `status="okay"` watchdog nobody opens (our 6.6 case)?** Only if the
driver reports `WDOG_HW_RUNNING` *at registration time*. For sky1_wdt it does **not**: the bit is
set only in the not-running branch of `sky1_wdt_start()` (`sky1_wdt.c:216`), which runs *after*
`devm_watchdog_register_device()` (`:308` vs `:319`) — so at `watchdog_cdev_register` time the bit
is clear and the core's boot-enabled path does **not** engage on first probe. If the HW was already
running at probe, `sky1_wdt_start` takes the `is_running` branch (`:212-213`) and reprograms the
timeout **without** setting the bit — same conclusion. What actually keeps our 6.6 board alive is
the **driver's own workqueue**: `sky1_wdt_mond` (`:190-205`) is queued unconditionally at probe
(`:314-317`) and re-pings every `kick_time = (timeout>>1)-1` ≈ 14 s at timeout=30 (`:295-298`).
So on 6.6: petting = vendor driver workqueue, not `HANDLE_BOOT_ENABLED`. (If both were active they
would simply double-ping — harmless.)

### (c) Disarming a running kernel that cannot open `/dev/watchdog` (busy)

- **Why busy:** `watchdog_open()` returns `-EBUSY` when the device is already open —
  `watchdog_dev.c:881-883` (`test_and_set_bit(_WDOG_DEV_OPEN, …)` → `-EBUSY`, "the watchdog is
  single open!"); identical in the vendor 6.6 tree (`v66-vendor-watchdog_dev.c:879-880`). The
  write path itself never returns EBUSY (`watchdog_write`, `:700-739`), so the lead's
  `echo V > /dev/watchdog0` failure is an **open()** failure: *something already holds the device*.
  Other EBUSY sources: `try_module_get` failure (`:892-894`) and `nowayout` stop refusal
  (`:299-303`) — the latter is ruled out by the measured `nowayout=0`.
  Note the deduction: measured `state=active` + `status=0x8000` imply `WDOG_ACTIVE` and
  `WDIOF_KEEPALIVEPING` are set, which the core only does via `watchdog_start()`/`watchdog_ping()`
  from an **open** descriptor (`:263,270,198`) — consistent with a holder that opened the device
  and is pinging it. The vendor driver itself never opens `/dev/watchdog*` (it pets via its
  workqueue), so the holder is a userspace process (or other component) — **who** it is is
  UNVERIFIED; find it on-board with `fuser -v /dev/watchdog0` / `lsof /dev/watchdog*`.
- **Even with the device open, magic-close cannot stop this hardware:** `watchdog_release`
  (`:945-993`) → `watchdog_stop` (`:292-320`): with **no `.stop` op** the driver takes the else
  branch — `set_bit(WDOG_HW_RUNNING, …)` (`:309-311`) — and returns 0 **without touching the
  hardware**. `WDIOC_SETOPTIONS | WDIOS_DISABLECARD` (`:787-799`) hits the same `watchdog_stop`.
  So "write V, close" is a no-op for the sky1 HW.
- **sysfs cannot disarm it:** `timeout` is read-only (`DEVICE_ATTR_RO`, `:518-525`), `pretimeout`
  read-only (`:545-552`) — so `echo 0 > …/pretimeout` does not exist as a writable operation (and
  pretimeout governs panic-on-pretimeout, not disarming); `nowayout` is RW but only 0→1
  (`:456-473`, "nowayout cannot be disabled once set"); `state`/`status`/`bootstatus` RO
  (`:476-498,581-591`).
- **Kernel params:** there is no `watchdog.handlaunch` in 6.18.71. Real knobs:
  `watchdog.handle_boot_enabled` (0444, boot-time only, `:1322`), `watchdog.open_timeout` (0644,
  runtime, `:1327`), and in the core `stop_on_reboot` (`watchdog_core.c:47-49`, 0444). These
  control the core's auto-ping of boot-running watchdogs / reboot policy — none disarms an armed
  HW counter. `nowayout` here is a *per-driver module param* (`sky1_wdt.c:56-59`) + Kconfig
  `WATCHDOG_NOWAYOUT`; it prevents stopping, never causes disarming.
- **What actually works** (details + commands in §6): stop the holder, then raise the timeout via
  `WDIOC_SETTIMEOUT` (driver reprograms the offset register, `sky1_wdt.c:163-174`) — raises, does
  not disarm; or clear the WCS ENABLE bit by direct MMIO write — true disarm, UNVERIFIED register
  semantics, last resort; or rely on the driver's `.shutdown` path (§5a) — but that reboots the
  machine. `rmmod sky1_wdt` is **not** safe: no `.remove`, the workqueue is never destroyed
  (leak/dangling work on devm-freed memory) and the HW keeps its last deadline with no petter →
  it fires.

### (d) What makes the driver *adopt* an already-running watchdog

- **Core side:** at registration, `watchdog_cdev_register` checks `watchdog_hw_running(wdd)`
  (`watchdog_dev.c:1102`) → pins the module and, with `HANDLE_BOOT_ENABLED`, starts the keepalive
  immediately (`:1105-1107`). `watchdog_set_last_hw_keepalive()` (`:1202-1222`) exists for drivers
  that find the HW running but cannot ping immediately: it backdates `last_hw_keepalive` and, if
  `handle_boot_enabled`, pings once (`:1217-1218`). `WDOG_HW_RUNNING` is set by the core in
  `watchdog_start()` after `ops->start` succeeds (`:271`) or by the driver itself.
- **sky1 side:** it uses **neither** core adoption hook. It sets `wdd->bootstatus` from the WCS
  WS0 bit → `WDIOF_CARDRESET` (`sky1_wdt.c:286-287`) — a "was reset by watchdog" indicator, not an
  adoption flag; it sets `WDOG_HW_RUNNING` only in the not-running start branch (`:216`); and it
  "adopts" by simply reprogramming the timeout and starting its own pinger at probe
  (`:314-319`: queue work + `sky1_wdt_start()`), regardless of prior HW state. There is no
  `wdt_keepalive` helper in the core under that name — the equivalent is the hrtimer/kthread
  worker (`watchdog_dev.c:217-237`) gated by `handle_boot_enabled`.
- **Consequence for 6.18:** with the ported driver built in, an already-armed watchdog is taken
  over at probe: first pet happens when `sky1_wdt_start()` runs during probe; the exposure window
  is "6.18 entry → driver probe". Built-in (`=y`) probes early via `module_platform_driver`
  (device_initcall); exact ordering vs initramfs unpack is UNVERIFIED but the window is small
  compared to the 30 s fuse. If the driver is absent (today's 6.18), nothing pets it — §6.

---

## 6. Risk note for lead's boot experiment

- **The fuse:** 30 s from the last pet (lead measurement: `timeout=30`, `status=0x8000` =
  `WDIOF_KEEPALIVEPING` (`uapi:51`), `state=active`). Vendor default is 60 s
  (`SKY1_WDT_DEFAULT_TIME`, `sky1_wdt.c:41`) — the live 30 came from somewhere (userspace
  `WDIOC_SETTIMEOUT`, DT `timeout-sec` via `watchdog_core.c:141`, or the `sky1_wdt.timeout=`
  module param, `sky1_wdt.c:61-64`); which one is **UNVERIFIED** (the vendor dtsi node carries no
  `timeout-sec`, `sky1.dtsi:3198-3204`).
- **While 6.6 runs:** the driver re-pets every ~14 s (`kick_time = (30>>1)-1`, `sky1_wdt.c:295-298`)
  → the fuse effectively never expires under 6.6.
- **After the kexec jump:** 6.6 stops petting at the jump. Per §5a the driver's `.shutdown` runs on
  the kexec path and nominally reprograms to `SKY1_WDT_MAX_TIME` (0x44B82 = 281 474 "seconds"
  ≈ 3.26 days at the driver's 1 GHz arithmetic, `sky1_wdt.c:40,45,348`) — **if** the HW honors a
  mid-count offset rewrite (UNVERIFIED). If it doesn't (or the hook is skipped — crash, hard
  power-cycle, or a 6.18 boot that never ran 6.6's shutdown), the deadline is ≤30 s from the last
  pet. **Measured update (lead, 2026-12-25): the extension did land in the one case we can see** —
  the self-kexec control (healthy 6.6 → same 6.6, driver loaded, `.shutdown` therefore ran) produced
  no watchdog reset in 40+ minutes; the board sat unreachable until a physical power cycle. So the
  branch that matters for a real boot experiment is "did the rewrite take", and the only observation
  available says yes. Attributing the `0x143` words to *this* block is withdrawn: the identity of
  the block firmware calls `AP_AWDT` is UNVERIFIED, and with the `dst` writer disabled in our 6.18
  config that register cannot describe a 6.18 kernel under test at all.
- **56 MB initrd boot:** with no sky1 driver in 6.18, *nothing* pets the dog — a successful boot to
  shell does **not** save it, and nothing can be configured after the fact either. The deadline is
  then whatever 6.6's `.shutdown` left behind: ~3.26 days if the rewrite landed (the one observed
  case), ≤30 s if it did not. Either way the fix is the same: the driver has to be in the kernel. So the
  experiment requires either the driver in 6.18, or a pre-kexec fuse raise/disarm.
- **Safe pre-kexec actions from 6.6 (exact commands + evidence each produces):**
  1. Identify the holder: `fuser -v /dev/watchdog0` and `lsof /dev/watchdog*` → evidence: PID +
     command line (this also explains the EBUSY, §5c).
  2. Raise the fuse (needs the holder stopped first — single-open, `watchdog_dev.c:881-883`):
     open `/dev/watchdog0`, `ioctl(WDIOC_SETTIMEOUT, 281474)` (SKY1_WDT_MAX_TIME; driver reprograms
     the offset register, `sky1_wdt.c:163-174`). Minimal program:
     ```c
     /* set_timeout.c — cc -o set_timeout set_timeout.c ; run: ./set_timeout /dev/watchdog0 281474 */
     #include <fcntl.h>
     #include <stdio.h>
     #include <stdlib.h>
     #include <unistd.h>
     #include <sys/ioctl.h>
     #include <linux/watchdog.h>
     int main(int argc, char **argv) {
         int fd = open(argv[1], O_RDWR | O_NONBLOCK);
         unsigned int t = argc > 2 ? (unsigned)strtoul(argv[2], 0, 0) : 281474u;
         if (fd < 0) { perror("open"); return 1; }
         if (ioctl(fd, WDIOC_SETTIMEOUT, &t) < 0) { perror("WDIOC_SETTIMEOUT"); return 1; }
         printf("timeout set to %u s\n", t);
         close(fd);   /* expect one "watchdog did not stop!" pr_crit — harmless, HW keeps running */
         return 0;
     }
     ```
     Evidence: `cat /sys/class/watchdog/watchdog0/timeout` prints 281474. Caveats: single-open
     (holder must be gone); HW honoring a live offset rewrite UNVERIFIED (§5a); closing without a
     magic `V` prints `watchdog0: watchdog did not stop!` (`watchdog_dev.c:970-973`) — expected,
     the HW simply keeps running at the new deadline.
  3. Disarm (last resort): read-modify-write clear bit0 (ENABLE) of WCS @ `0x16003000`:
     `devmem 0x16003000 32` → note value → `devmem 0x16003000 32 <value & ~1>` (preserve WS0/WS1
     bits; do **not** write 0 blindly). Evidence: readback shows bit0 clear; definitive check =
     wait >30 s with no reset. Risk: register semantics UNVERIFIED; the 6.6 driver's workqueue
     keeps writing the refresh register afterwards (harmless on a disabled counter — UNVERIFIED).
  4. Do **not** bother with: `echo 0 > /sys/class/watchdog/watchdog0/pretimeout` (attribute is
     read-only, `watchdog_dev.c:545-552`); `nowayout=0` (already 0, lead measurement — and it
     never disarms); `rmmod sky1_wdt` (no `.remove`; workqueue leaks; HW fires with no petter).
5. **The real fix:** land the ported driver in 6.18 (`=y`) → adoption at probe (§5d). Evidence
     after boot: `dmesg | grep -i sky1` shows `registeration successful`;
     `/sys/class/watchdog/watchdog0/state` = `active`. (The firmware reboot-reason register is NOT
     evidence on 6.18 — the `dst` writer that populates it is disabled in our config.)
- **Cold reboot vs kexec:** a `reboot` command runs the same `.shutdown` path (extension as in
  §5a); a hard power-cycle/crash does not. The earlier sentence reading the `0x143` events as proof
  that "the fuse bites across some power transitions" is **withdrawn**: those words are recorded by
  6.6/firmware, the block behind `AP_AWDT` is not identified, and the one kexec we observed with a
  loaded driver did not reset at 30 s.

---

## 7. Files delivered

| Path | What |
|---|---|
| `C:\Projects\MS-R1\temp\audit\sky1-wdt-618-port.md` | this analysis |
| `C:\Projects\MS-R1\temp\audit\wdt\sky1_wdt.c` | ported driver (464 lines = 431 vendor lines verbatim + 33-line port header; zero API changes required, §3.2) |
| `C:\Projects\MS-R1\temp\audit\wdt\Makefile` | out-of-tree build, `KDIR ?= /lib/modules/$(uname -r)/build` convention + in-tree instructions (§4) |
| `C:\Projects\MS-R1\temp\audit\wdt\Kconfig.snippet` | `SKY1_WATCHDOG` stanza (vendor verbatim) + companion-config notes (§4b) |
| `C:\Projects\MS-R1\temp\audit\wdt\vendor-sky1_wdt-6.6.c` | byte-identical copy of the vendor original (reference/diff baseline) |

Scratch (fetched sources, clone of cix-linux-main) lives in `%TEMP%\wdt-work\` — outside the repo,
per instructions. Nothing else in the repo was touched.
