# sky1-wdt on 6.18 — prepared port, **UNBUILT**

> Status 2026-12-25: source + build recipe, **never compiled or loaded** (R1 was down for the whole
> preparation and remains down). Nothing here has been verified on hardware. Treat every claim as
> "read from sources" until §Verify passes once.

## Why this exists

`cixtech/cix-linux-main` carries **no watchdog driver for `cix,sky1-wdt` in any patch set** — verified
at filename *and* content level across all 290 patches (`patches-6.18` 105 + `patches-7.0` 96 +
`patches-7.3` 89); the only watchdog patch anywhere is `0055-watchdog-sbsa`, unrelated Arm SBSA IP.
Our production DTB has `watchdog@16003000` `compatible = "cix,sky1-wdt"` `status = okay`, and the
vendor 6.6 kernel runs it. So a 6.18 kernel of ours would boot a board whose watchdog driver simply
does not exist. A hand-port is the only route, hence this directory.

## Files

| File | What it is |
|---|---|
| `vendor-sky1_wdt-6.6.c` | byte copy of the vendor driver, for diffing against future BSP releases |
| `sky1_wdt.c` | the port: vendor body **byte-identical** (464 lines, 0 mismatches) + a 33-line header recording provenance and the API audit |
| `Makefile` | out-of-tree build (`KDIR ?= /lib/modules/$(uname -r)/build`, same convention as our other drivers) with both invocations documented |
| `Kconfig.snippet` | vendor Kconfig stanza + the `ARCH_CIX` caveat to check in the 6.18 tree |
| `ANALYSIS.md` | the full analysis: the 290-patch survey, the 6.18.71 symbol-by-symbol API audit, the kexec/watchdog trace, the DT-binding bugs, the boot-risk notes |

## What the port actually had to change

**Nothing.** Every symbol the driver uses is unchanged in `gregkh/linux@v6.18.71` (`struct
watchdog_device`, `watchdog_ops` — `.owner` is still there — `watchdog_init_timeout`,
`devm_watchdog_register_device`, `watchdog_set_restart_priority`, `devm_regmap_init_mmio_clk`).
Vendor quirks were preserved on purpose, including the `registeration` typo, the `!wcs_val & ENABLE`
operator-precedence bug, and the `max_hw_heartbeat_ms` unit conflation — the last one is why
`/sys/class/watchdog/watchdog0/max_timeout` reads `0` on the running board. Do not "fix" these
silently: they are what keeps the file diffable against the next BSP release. Any change belongs in a
separate, clearly labelled commit.

## Verify (the gate before this is worth anything)

```sh
# 1. build out-of-tree against the 6.18 tree
make -C patches/msr1/sky1-wdt-618 KDIR=/usr/src/linux-6.18.71
# 2. vermagic must be exactly the target kernel
modinfo -F vermagic sky1_wdt.ko        # expect: 6.18.71-msr1+ ...
# 3. on the running 6.18 kernel: dmesg | grep -i registeration, then
cat /sys/class/watchdog/watchdog0/{state,timeout}
# 4. and confirm it survives a reboot with a clean reset-reason register
```

Expected noise on first probe: `debugfs: Directory '16003000.watchdog' with parent 'regmap' already
present!` — the vendor creates two regmaps with the same default name. Benign, present on 6.6 too.

## Two claims from earlier in this project that this port corrected (do not reintroduce them)

1. **`cix,sky1-srcsyscon` not binding on 6.18 does NOT block this driver.** It maps its own two
   regions (`0x16003000` ctrl + `0x16008000` refresh) via `devm_regmap_init_mmio_clk` and never calls
   `syscon_*`.
2. **"Any kernel without this driver dies 30 s after the kexec jump" is not established.** 6.6's
   `sky1_wdt_shutdown()` runs on the kexec path and reprograms the counter to its maximum (~3.26
   days) before jumping, and the self-kexec control experiment showed no 30-second reset firing. The
   identity of the block the firmware names `AP_AWDT` (`0x43`) is **UNVERIFIED**. See
   `docs/platform/kernel-upgrade.md` §10.4.
