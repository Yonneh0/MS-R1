# USB Wi-Fi — Realtek RTL8822BU (0bda:b812) on the MS-R1

> The adapter is enumerated and dead: no netdev, no `wiphy`. This is a **driver-availability** problem,
> not a configuration or a hardware one. The working Wi-Fi on this board is the **MediaTek MT7921**
> (`0e8d:c616`, `wlP1p97s0`, mt7921e) and that path is untouched by any of this.

## 1. Measured state (DT boot, `6.6.10-cix-build-generic`)

```sh
lsusb | grep -iE 'realtek|0bda'                     # Bus 001 Device 004: ID 0bda:b812  RTL88x2bu [AC1200 Techkey]
ip -br link; iw dev                                  # only wlP1p97s0 is a wiphy
grep -E 'CONFIG_RTW88' /boot/config-$(uname -r)
ls /lib/firmware/rtw88/ ; ls /lib/modules/$(uname -r)/kernel/drivers/net/wireless/realtek/
modprobe -n -v rtw88_8822bu
```

| Fact | Result |
|---|---|
| USB enumeration | present, `0bda:b812`, one device on bus 1 — the box is not "missing" it |
| Netdev / wiphy | **none** |
| `/lib/modules/…/realtek/` | `rtl818x rtl8xxxu rtlwifi rtw88 rtw89` directories exist |
| `CONFIG_RTW88` | `=m`, and `RTW88_PCI` + `8822BE/8822CE/8723DE/8821CE` on |
| every `RTW88_*U` symbol | **`is not set`** (`RTW88_8822BU`, `8822CU`, `8821CU`, `8723DU` …) |
| `modprobe rtw88_8822bu` | `FATAL: Module … not found` |
| `/lib/firmware/rtw88/` | `rtw8822b_fw.bin`, `rtw8822c_fw.bin`, `rtw8822c_wow_fw.bin` — no `*bu` file |
| build headers | `/lib/modules/$(uname -r)/build` **exists** → external module builds are possible on the board |

So the vendor kernel shipped rtw88 for **PCIe only**. There is no USB rtw88 driver to enable at runtime,
and `rtlwifi`/`rtl8xxxu` do not claim this chip: `rtlwifi`'s USB code is 8188/8192/8723-class
(`rtl8822be` is PCIe-only) and `rtl8xxxu` has no RTL8822BU entry — the negative that matters is that
neither module binds, which the empty `ip -br link` already shows.

## 2. The chip and what the driver needs

`0bda:b812` is an **RTL8822BU** (2×2 802.11ac, "AC1200"). In-tree the driver is
`drivers/net/wireless/realtek/rtw88/rtw8822bu.c`, whose ID table opens with

```c
{ USB_DEVICE_AND_INTERFACE_INFO(RTW_USB_VENDOR_ID_REALTEK, 0xb812, 0xff, 0xff, 0xff),
  .driver_info = (kernel_ulong_t)&(rtw8822b_hw_spec) },
```

(verified in `gregkh/linux` branch `linux-6.6.y`, `drivers/net/wireless/realtek/rtw88/rtw8822bu.c` — the
table also carries `0xb82c`, `0xb81a`, and dozens of OEM IDs: Edimax/ASUS/D-Link/TP-Link/Netgear
AC1200-AC1300 sticks). `0xff,0xff,0xff` means "any vendor-specific interface", so **no mode switch** is
required; the driver claims the function directly. The hardware spec it points at is `rtw8822b_hw_spec` —
the *same* spec as the PCIe 8822B — and that chip file requests
`.fw_name = "rtw88/rtw8822b_fw.bin"` (`rtw8822b.c`), **which is already installed on this board**. No
firmware download is needed on the 6.6 route.

Two naming traps, both live:

- The module is **`rtw88_8822bu.ko`** and the Kconfig symbols are **`CONFIG_RTW88_USB`** and
  **`CONFIG_RTW88_8822BU`** — verified in the `Makefile` of both `gregkh/linux@linux-6.6.y` and
  `torvalds/linux@master` (`obj-$(CONFIG_RTW88_8822BU) += rtw88_8822bu.o`,
  `obj-$(CONFIG_RTW88_USB) += rtw88_usb.o`). The `rtw_…` spelling belongs to **rtw89** (the Wi-Fi 6/7
  family); the internal C symbols of rtw88 also use `rtw_` (`rtw_8822bu_id_table`), which is how the two
  conventions get confused. Writing `CONFIG_RTW_8822BU` into a defconfig is silently dropped by
  `olddefconfig`, and the radio stays dead with everything looking enabled.
  (This is the same `rtw_` vs `rtw88_` rule already recorded for the 6.18 Wi-Fi stack in `FACTS.md` §"kernel
  upgrade".)
- **Firmware naming moved on mainline.** 6.6.y asks for `rtw88/rtw8822b_fw.bin`; current mainline names
  rtw88 firmware per bus (`<bus>/rtw8822bu firmware-N.bin`-style, split into `rtw88/` and `rtw88/usb/`,
  which is why `linux-firmware` gained USB files in the 2026 cycle). Do not carry the 6.6 filename into
  the 6.18 build by assumption — check `modinfo -F firmware rtw88_8822bu.ko` and the `dmesg` request line
  on the kernel actually being booted.

## 3. Routes, ranked

1. **6.18.71 build (the kernel already being staged) — in-tree, zero out-of-tree.** Add explicitly to the
   defconfig fragment: `CONFIG_RTW88=y` (or `m`), **`CONFIG_RTW88_USB=m`**, **`CONFIG_RTW88_8822BU=m`**.
   The 6.18 config is derived from this board's `/boot/config-6.6.10-cix-build-generic` via `olddefconfig`
   (`docs/platform/kernel-upgrade.md` §10.2) and every USB rtw88 symbol is `# … is not set` there — so
   **they will not appear by themselves**, they must be written into the explicit-enable list. Also put the
   firmware file that build actually asks for into `/lib/firmware` (see the trap above). This is the
   durable fix and it rides the kernel work rather than adding a second one.
2. **Now, on the running 6.6.10: build the 6.6.y rtw88 tree as external modules.** `gregkh/linux@linux-6.6.y`
   carries the whole USB stack (`rtw88/Makefile`: `rtw88_usb.o` + `rtw88_8822bu.o`; `rtw8822bu.c` present,
   5,058 B) — i.e. **stable backported RTL8822BU USB into the 6.6.y series**, which is why this is not a
   "6.8+"-only feature. Fetch that `drivers/net/wireless/realtek/rtw88/` directory and build it against
   `/lib/modules/$(uname -r)/build` (`make -C … M=…`), then `modprobe rtw88_8822bu`. Self-contained: it
   replaces only rtw88 modules, and nothing on this board uses rtw88 (the Wi-Fi is MediaTek), so there is
   no conflict with a loaded driver, no boot-chain change, and no reboot risk. It also settles the API-gap
   question empirically instead of by archaeology.
3. **Out-of-tree vendor driver — last resort.** The CIX BSP ships
   ` wireless/rtl8822bu/rtl8822bu-V5.15.7.1-21-g187f6516a.20230323_beta` in its Android build tree (
   `docs/sources/cix-source-map.md`), i.e. a Realtek drop that is ~3 years old, was cut for Android, and
   has no relation to the in-tree API; and the community `aircrack-ng/rtl88x2bu` fork of lwfinger's tree
   has had **no release since 2021** (latest tag `v5.14749.0` 2021-10-05, last commit touching
   `os_dep/linux/ioctl_cfg80211.c` 2021-08-17) while carrying a `cfg80211_get_bss()` signature guard only
   for `>= 6.7` — it will not build against 6.18 unmodified, and it is GPLv2 with no upstream path. Debian
   does **not** package any RTL8822BU driver (`firmware-realtek` is firmware-only;
   `realtek-rtl88xxau-dkms` is a different chip, RTL8821AU).

## 4. Deciding evidence, and what is still open

**Decided:** the hardware is fine, the ID is in the in-tree table, no firmware is missing on the 6.6
route, the reason it is dead is the unset `RTW88_USB`/`RTW88_8822BU` symbols in the vendor config, and the
6.18 build can carry it in-tree.

**Open:**
- Whether the 6.6.y rtw88 directory compiles against CIX's 6.6.10 headers (route 2). Run it; the compile
  output *is* the answer. If it needs API backports, route 1 stands alone and the adapter waits for the
  6.18 boot — say so rather than forcing a patch.
- Which firmware file the **6.18** build requests (§2 trap).
- Whether the adapter is on a port that stays powered: it is on USB bus 1 (`ls -d /sys/bus/usb/devices/1-1*`),
  and the operator noted it may have been unplugged before the last reboot. If a future boot shows the
  device absent from `lsusb` entirely, that is the port/seat, not the driver — check enumeration first,
  every time, before blaming the module.
- After it comes up: `iw reg get` and the regulatory-domain path (see `dmesg-triage.md` C16 for the
  regdb `update-alternatives` defect that affects the other adapter too).

## 5. Verification commands

```sh
# alive?  (device present, interfaces, class)
lsusb -d 0bda:b812; lsusb -t | head -20
ls /sys/bus/usb/devices/1-*/idVendor 2>/dev/null | while read f; do printf "%s %s:%s %s\n" "$(dirname $f)" \
  "$(cat $f)" "$(cat $(dirname $f)/idProduct)" "$(cat $(dirname $f)/product 2>/dev/null)"; done
# module + firmware request, in the order the kernel will hit them
modprobe rtw88_8822bu; dmesg | tail -20; iw dev
# on a freshly built kernel: did the symbols make it in?
grep -E 'CONFIG_RTW88_USB|CONFIG_RTW88_8822BU' /boot/config-$(uname -r)
```
