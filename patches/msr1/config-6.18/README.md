# MS-R1 kernel config: the symbols, as an artifact

One file does the work here: [`6.18-required.fragment`](6.18-required.fragment), a
`scripts/kconfig/merge_config.sh`-compatible fragment. Before it, the same requirements existed only as
a table in `docs/platform/kernel-upgrade.md` sec.10.7 and as hand-run `scripts/config` commands on the
board, which is not a state a reconfigure survives.

## Apply

```sh
cd /usr/src/linux-6.18.71
cp -a .config .config.pre-$(date +%Y%m%dT%H%M%SZ)     # keep the one that worked
./scripts/kconfig/merge_config.sh -m .config \
    /usr/src/msr1/patches/msr1/config-6.18/6.18-required.fragment
make ARCH=arm64 olddefconfig
```

## Verify - and verify against the tree

```sh
cd /usr/src/msr1 && make check-kconfig                 # or run the tool directly:
python3 tools/kconfig-check.py \
    --fragment patches/msr1/config-6.18/6.18-required.fragment \
    --tree /usr/src/linux-6.18.71
```

**Check the build tree, not `/boot/config-<ver>`.** This is not a style point. Measured 2026-12-26:
the tree's `.config` satisfies all nine symbols; `/boot/config-6.18.71-msr1+` fails four of them
(`OF_OVERLAY=n`, `DRM_PANTHOR=n`, `RTW88_USB` absent, `RTW88_8822BU=n`) because it is dated
2026-12-25 23:27 - the output of a `make install` that ran *before* sec.10.7's symbols were applied,
while the installed `rtw88_8822bu.ko` is dated 2026-12-26 10:52. So the installed kernel has the
driver and its own config file in `/boot` says it does not. `/boot/config-<ver>` records the last
install; the tree's `.config` records the last configure. Grepping the former for `CONFIG_RTW88_USB`
is how a working driver gets declared missing.

Refreshing it is a `make install` (or a deliberate copy of the tree's `.config` over it), which is a
write to the boot partition. Not done as a documentation fix; do it inside a boot window, with the
md5 read back, alongside whatever else that window is for.

## What the checker fails on, and why each one matters

| verdict | meaning | real instance |
|---|---|---|
| `MISMATCH` | a defconfig reset the value | `# CONFIG_RTW88_USB is not set` on the vendor 6.6 config - the reason the USB dongle has never worked on the running kernel |
| `ABSENT`, symbol defined by the tree | its Kconfig path is not enabled, so the prompt never appeared and the assignment was dropped | the same 6.6 config lacks `OF_DYNAMIC`, so `OF_OVERLAY` is unreachable, which is why no device-tree overlay can be applied to the running kernel |
| `ABSENT`, symbol defined nowhere | the name is wrong: `scripts/config` accepts it, `olddefconfig` deletes it, and the config then reads as enabled | `CONFIG_RTW_8822BU` is rtw89's spelling; rtw88 uses `CONFIG_RTW88_8822BU`. This exact confusion is documented in `docs/platform/wifi-usb.md` |

`tools/kconfig-check.py --selftest` runs all of these shapes against synthetic configs (5/5), because a
checker that only ever passes proves nothing.

Not covered, deliberately: the fragment does not freeze the whole config. It lists the nine symbols
whose absence costs a device or a boot-iteration, not the ~2600 that happen to be set. A drift check
on the full config belongs to a build comparison, not to this.
