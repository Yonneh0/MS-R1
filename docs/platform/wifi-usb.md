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
| `find /lib/modules/$(uname -r) -name 'rtw88*'` | `rtw88_core.ko`, `rtw88_8723d`, `rtw88_8821c`, `rtw88_8723de`, `rtw88_8821ce` … — **core and PCIe chip modules only; no `rtw88_usb`, no `rtw88_8822bu`** |
| `CONFIG_RTW88` | `=m`, and `RTW88_PCI` + `8822BE/8822CE/8723DE/8821CE` on |
| every `RTW88_*U` symbol | **`is not set`** (`RTW88_8822BU`, `8822CU`, `8821CU`, `8723DU` …) |
| `modprobe -n -v rtw88_8822bu` | `FATAL: Module rtw88_8822bu not found in directory /lib/modules/6.6.10-cix-build-generic` — correct name, so this is not a naming mistake: the module was never built, exactly as the config says |
| `/lib/firmware/rtw88/` | `rtw8822b_fw.bin`, `rtw8822c_fw.bin`, `rtw8822c_wow_fw.bin` — no `*bu` file |
| build headers | `/lib/modules/$(uname -r)/build` **exists** → external module builds are possible on the board |

So the vendor kernel shipped rtw88 for **PCIe only**. There is no USB rtw88 driver to enable at runtime,
and `rtlwifi`/`rtl8xxxu` do not claim this chip: `rtlwifi`'s USB code is 8188/8192/8723-class
(`rtl8822be` is PCIe-only) and `rtl8xxxu` has no RTL8822BU entry — the negative that matters is that
neither module binds, which the empty `ip -br link` already shows.

**Checked and rejected: the vendor's own Realtek driver.** `rtl_wlan.ko` (4,947,968 B,
`/lib/modules/$(uname -r)/extra/rtl_wlan.ko`, CIX `cix_opensource__wlan__rtl_wlan_driver`) is **loaded
right now**, refcount 0, together with `rtl_btusb`. `modinfo -F alias rtl_wlan | grep -cE 'b812|8822'` →
**0**: no match for this adapter, so it cannot be the route. Its dmesg identity line is
`RTW: rtl8852be v1.15.10.0.5-…` — an RTL8852x part — which is easy to misread as "Realtek Wi-Fi covered";
any earlier note citing `rtl8852be` as evidence of working Realtek Wi-Fi is describing a driver that binds
nothing on this board (the working Wi-Fi is the MediaTek).

## 2. The chip and what the driver needs

RTL8822BU is 2×2 (2T2R) 802.11ac — AC1200 class: 867 Mbps at 5 GHz + 300 Mbps at 2.4 GHz — with Bluetooth
4.1 on the same USB 2.0 connection. rtw88 claims the WLAN function; the Bluetooth function is a separate
interface for `btusb` and is out of scope here (whether this stick exposes it at all:
`lsusb -v -d 0bda:b812`).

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

**In the tree since v6.2.** `rtw8822bu.c` is absent at tag `v6.1` and present at `v6.2`
(`45794099f5e1` "wifi: rtw88: Add rtw8822bu chipset support"), and 6.1's rtw88 had no USB transport at all
(`pci.c` only, no `usb.c`) — the USB layer arrived with the same release. Four kernel generations of
upstream history behind it, so on a 6.6 base there is nothing to backport, only something to enable.

Two naming traps. The first is live for any tree; the second is closed for the one this board builds,
by reading that tree:

- The module is **`rtw88_8822bu.ko`** and the Kconfig symbols are **`CONFIG_RTW88_USB`** and
  **`CONFIG_RTW88_8822BU`** — verified in the `Makefile` of both `gregkh/linux@linux-6.6.y` and
  `torvalds/linux@master` (`obj-$(CONFIG_RTW88_8822BU) += rtw88_8822bu.o`,
  `obj-$(CONFIG_RTW88_USB) += rtw88_usb.o`). The `rtw_…` spelling belongs to **rtw89** (the Wi-Fi 6/7
  family); the internal C symbols of rtw88 also use `rtw_` (`rtw_8822bu_id_table`), which is how the two
  conventions get confused. Writing `CONFIG_RTW_8822BU` into a defconfig is silently dropped by
  `olddefconfig`, and the radio stays dead with everything looking enabled.
  (This is the same `rtw_` vs `rtw88_` rule already recorded for the 6.18 Wi-Fi stack in `FACTS.md` §"kernel
  upgrade".)
- **Firmware naming moved on mainline** — but **not in the tree this board builds**, and that is measured,
   not assumed. 6.6.y asks for `rtw88/rtw8822b_fw.bin`; current mainline names rtw88 firmware per bus
   (`<bus>/rtw8822bu firmware-N.bin`-style, split into `rtw88/` and `rtw88/usb/`, which is why
   `linux-firmware` gained USB files in the 2026 cycle). `/usr/src/linux-6.18.71` is on the **old** naming:
   the only firmware filename anywhere in `rtw8822bu.c`, `rtw8822b.c` or `rtw8822be.c` is
   `"rtw88/rtw8822b_fw.bin"`, and that file is already on the board (`/lib/firmware/rtw88/`, 150,984 B).
   The rule still stands for any *other* tree — check `modinfo -F firmware rtw88_8822bu.ko` and the `dmesg`
   request line on the kernel actually being booted, because the filename is a property of the source, not
   of the chip.

## 3. Routes, ranked

1. **6.18.71 build (the kernel already being staged) — in-tree, zero out-of-tree.** Add explicitly to the
   defconfig fragment: `CONFIG_RTW88=y` (or `m`), **`CONFIG_RTW88_USB=m`**, **`CONFIG_RTW88_8822BU=m`**.
   The 6.18 config is derived from this board's `/boot/config-6.6.10-cix-build-generic` via `olddefconfig`
   (`docs/platform/kernel-upgrade.md` §10.2) and every USB rtw88 symbol is `# … is not set` there — so
   **they will not appear by themselves**, they must be written into the explicit-enable list. Also put the
   firmware file that build actually asks for into `/lib/firmware` (see the trap above). This is the
   durable fix and it rides the kernel work rather than adding a second one.
   **Now checked against the tree that will actually build, so the two ways this route was expected to
   fail are both gone** (measured 2026-12-26, `/usr/src/linux-6.18.71`): the sources are there
   (`drivers/net/wireless/realtek/rtw88/usb.c` 35,906 B, `rtw8822bu.c` 6,111 B), `.config` carries
   `RTW88=m` / `RTW88_USB=m` / `RTW88_8822BU=m` (verified in the written file, §10.7 of the kernel doc),
   and — decisively — **6.18's own mac80211 exports the symbol route 2 died on**:
   `net/mac80211/status.c:1308 EXPORT_SYMBOL(ieee80211_purge_tx_queue)`, called from `usb.c:465,494`.
   On 6.6.10 that symbol is local (`t` in `/proc/kallsyms`), which is why no modules-only build can work
   there; a full 6.18 build compiles mac80211 from that source, so the defect cannot recur. The firmware
   name the driver asks for is `"rtw88/rtw8822b_fw.bin"` (the only firmware filename in `rtw8822bu.c`,
   `rtw8822b.c`, `rtw8822be.c`) and that file is on disk (150,984 B) — the naming trap below does **not**
   apply to this tree. What remains on this route is mechanical: `make modules` in the 6.18 tree (the
   rtw88 `.ko`s are not built yet — only `Image` is) and the boot itself.
2. **On the running 6.6.10: dead end, measured.** The CIX tree carries the USB stack itself —
   `/usr/src/linux-cix-6.6/drivers/net/wireless/realtek/rtw88/` holds 71 files including `usb.c`,
   `usb.h`, `rtw8822bu.c`, `rtw8821cu.c` (same vintage as `gregkh/linux@linux-6.6.y`; stable did
   backport RTL8822BU USB into the 6.6.y series, so this is not a "6.8+"-only feature) — and the config
   simply never enables the promptless `CONFIG_RTW88_USB`. It cannot build against this kernel, and not
   for a header reason: `usb.c:403` calls `ieee80211_purge_tx_queue(rtwdev->hw, &txcb->tx_ack_queue)`,
   which this kernel's mac80211 contains but **does not export** — `/proc/kallsyms` says
   `t ieee80211_purge_tx_queue [mac80211]` (lowercase `t` = local) and `Module.symvers` has no entry for
   it, while the installed `include/net/mac80211.h` does not declare it either. Building the 6.6.y tree
   against `/lib/modules/$(uname -r)/build` produced 41 `.o` (including `rtw88_8822bu.o`) and stopped at
   `usb.o`: `error: implicit declaration of function 'ieee80211_purge_tx_queue'`. A probe module with its
   own prototype fails at the next stage instead — `modpost: "ieee80211_purge_tx_queue" undefined` — which
   proves it is the export, not the header. Making it work means rebuilding mac80211 itself, which is not
   a modules-only change on a box whose working Wi-Fi rides that subsystem. Sources parked at
   `/usr/src/rtw88-6.6y` (71 files, 0 `.ko`), log at `/tmp/rtw88-build.log`.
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

**Decided:** the hardware is fine, the ID is in the in-tree table, no firmware is missing, the reason it
is dead is the unset `RTW88_USB`/`RTW88_8822BU` symbols in the vendor config, and **the 6.6.10 vendor
kernel cannot carry the driver at all** — its mac80211 does not export the symbol the USB transport
calls (route 2). The adapter therefore comes up on the 6.18 build via route 1 or not before it; forcing
it on 6.6.10 means replacing mac80211, which is a larger risk than a non-working USB dongle.

**Open:**
- **Built.** `make -j12 modules` on `/usr/src/linux-6.18.71` finished in 240 s with rc=0 and no error
  lines, producing `rtw88_usb.ko` (30,736 B, `depends rtw88_core,mac80211`) and `rtw88_8822bu.ko`
  (13,024 B, `depends rtw88_usb,rtw88_8822b`), both `vermagic 6.18.71-msr1+ SMP preempt mod_unload
  modversions aarch64`. `modinfo -F firmware rtw88_8822bu.ko` is **empty** — the firmware name is
  declared by the chip module it pulls in (`rtw88_8822b.ko` → `rtw88/rtw8822b_fw.bin`), which is the
  file already on disk. So a firmware check aimed at the bus module proves nothing; aim it at the chip
  module or at the `dmesg` request line. `make modules_install` has since run, so
  `/lib/modules/6.18.71-msr1+/` carries them and `modprobe --show-depends --set-version 6.18.71-msr1+
  rtw88_8822bu` resolves the whole chain (cfg80211 → mac80211 → rtw88_core → rtw88_usb → rtw88_8822b →
  rtw88_8822bu) without a boot. What remains is the boot itself and reading the adapter bind. The two
  structural risks this route carried — the mac80211 export and the firmware filename — are closed
  above by source measurement, so a failure will be an enumeration or binding surprise, not an API one.

- **Durable across kernels, measured 2026-12-26.** The two symbols are no longer only a hand-edit
  in the board's `.config`: `patches/msr1/config-6.18/6.18-required.fragment` pins them and
  `tools/kconfig-check.py` (`make check-kconfig`) asserts them - 9/9 OK against
  `/usr/src/linux-6.18.71/.config`, 5/5 on its own selftest. Installed state re-read the same day:
  `rtw88_usb.ko` 30,736 B and `rtw88_8822bu.ko` 13,024 B both present under
  `/lib/modules/6.18.71-msr1+/kernel/drivers/net/wireless/realtek/rtw88/`, and
  `modprobe --show-depends --set-version 6.18.71-msr1+ rtw88_8822bu` still resolves the full chain.
  The dongle is enumerated right now (`lsusb`: `0bda:b812` on bus 1), so the port question below is
  not in play today. Running the checker against the **running** vendor kernel reports 5 problems,
  which is route 2 being dead expressed as an exit code rather than as prose.

  **Do not verify this with `grep CONFIG_RTW88_USB /boot/config-$(uname -r)`.** Measured today:
  `/boot/config-6.18.71-msr1+` (dated 2026-12-25 23:27, written by a `make install` that predates the
  symbols) says `# CONFIG_RTW88_8822BU is not set` and has no `RTW88_USB` at all, while the module
  built from the current config sits installed next to it. That file records the last install; the
  tree's `.config` records the last configure. Checking the wrong one is how a working driver gets
  reported missing, which is the failure this section is about.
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
# on a freshly built kernel: did the symbols make it in? CHECK THE TREE, NOT /boot -
# /boot/config-<ver> is written by `make install` and can predate the config that built the
# modules that are actually installed (measured 2026-12-26; see sec.4).
cd /usr/src/msr1 && make check-kconfig
grep -E 'CONFIG_RTW88_USB|CONFIG_RTW88_8822BU' /usr/src/linux-6.18.71/.config
```
