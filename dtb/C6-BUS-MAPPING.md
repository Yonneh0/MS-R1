# c6 bus-mapping analysis — USB power / I2C / SPI

Preparation for the *next* DT iteration candidate ("c6"). **Analysis only — this file changes no
blob.** The live tree stays `msr1-c5-pptt12` on the PROD slot (md5 `73cd00b82b63c1d1863b4fc83cc880e7`);
every c6 edit below is a proposal gated by the normal rules (`docs/platform/boot-chain.md`: stage to
TEST via `msr1-dt-deploy.py`, boot-check, promotion is manual operator action).

Physical port inventory is owned by [`docs/platform/connectors.md`](../docs/platform/connectors.md);
this file only cross-checks the device tree against it and against the running system.

## How to re-derive every claim here (live reads)

```
# adapter map + clients + drivers (a client without a driver symlink is unbound, not "driver"):
for b in /sys/bus/i2c/devices/i2c-*; do echo "$(basename $b) $(basename $(readlink -f $b/of_node))"; done
for c in /sys/bus/i2c/devices/[0-9]-*; do echo "$(basename $c) $([ -L $c/driver ] && basename $(readlink $c/driver) || echo NONE)"; done
# DT status of a node/child:
cat /sys/firmware/devicetree/base/soc@0/<node>/status
# USB: controllers bound + root hubs + speeds:
ls -d /sys/bus/platform/drivers/cdns-usbssp/*; lsusb -t
# type-c: /sys/class/typec/ ; regulators: for r in /sys/class/regulator/regulator.*; do cat $r/name; done
# SPI: ls -l /sys/bus/spi/devices/* ; drivers: basename $(readlink /sys/bus/spi/devices/spi0.0/driver)
# vendor canonical tree (this repo): ref/vendor-kernel/arch_arm64_boot_dts_cix_sky1.dtsi (+ sky1-evb.dts)
```

## Summary verdict

The live tree is **functionally correct for this board**: all 10 `cdns-usbssp` controllers probe
(6 SS-capable combos + 4 USB2.0), both
Type-C sockets have working PD + role-switch, the RTC works, HDMI/Type-A DP lanes work
HPD-assisted, and `dmesg` carries **zero** i2c/spi error lines. What follows is cleanup inventory,
not a defect list — **none of the items is required for correct operation.**

## USB

Controller map (all bound, `cdns-usbssp`, each its own root hub — `lsusb -t` shows 10):

| Combo/socket | Host node → controller | PHY | PD controller | Live state |
|---|---|---|---|---|
| USB-C front (card0 **DP-1**) | `usb@9000000` → `9010000` | `usbdp@9030000` | `i2c@04080000 rts5453@30` (id 0, `usbc_con0`) | enabled; `/sys/class/typec/port0` with partner |
| USB-C rear (card1 **DP-2**) | `usb@9070000` → `9080000` | `usbdp@90a0000` | `i2c@04080000 rts5453@31` (id 1, `usbc_con1`) | enabled; `/sys/class/typec/port1` |
| HDMI socket (card3 **DP-3**) | `usb@90e0000` → `90f0000` | `usbdp@9110000` | none on this board | host-only; DP lane works on hardware HPD |
| USB-A 10 G socket (card4 **DP-4**) | `usb@9150000` → `9160000` | `usbdp@9180000` | none on this board | host-only; DP lane present, never mode-switched (by design, output socket) |
| (extra SS pairs) | `usb@91c0300/91c0304` → `91d0000/91e0000` | `usb3-phy@9210000` ports 0/1 | n/a | bound |
| USB2.0-A ×4 (`USB2.0-6..9`) | `usb@9250000/9280000/92b0000/92e0000` → `926/929/92c/92f0000` | internal | n/a | bound, 480 M root hubs |

The `i2c@04020000 rts5453@30/@31` pair (id 2/3, `usbc_con2/usbc_con3`) is **disabled in the tree** —
correct: those two are the HDMI and Type-A combos, output sockets with no CC logic populated on
this board (vendor EVB wiring, see connectors.md §1/§5). Do not enable.

**USB power (the "power" in c6-speak):**
1. **No VBUS regulators exist anywhere in the tree** — live regulator list is exactly
   `regulator-dummy` + `VDD_3V3_PCIE`. Type-A VBUS is hardware-on; there is no software
   power-cycle of a port (soft recovery of a misbehaving device goes through usbfs port reset,
   not power). c6 option: add `regulator-fixed` + GPIO only if a schematic-grade GPIO map says a
   switch exists; the vendor trees carry nothing either. **Recommend: leave.**
2. Type-C source power is negotiated by the RT5453 firmware (port1 reads `power_role=source`);
   no `power_supply` class entries — correct for a desktop, nothing to do.
3. `usb-role-switch` is set on **all four** combo controllers, but the HDMI and Type-A
   controllers' endpoints point into the **disabled** connector nodes → dangling, inert (host-only
   ports never switch). c6 cleanup candidate: drop the property (+`port` graph) on `90f0000`/`9160000`.
   Cosmetic; zero functional delta.

## I2C

Adapter map is by probe order, stable and readable (command above): `i2c-0..7 = 04010000..04080000`;
`i2c-11..15` are DRM DP-AUX adapters (normal, not DT i2c hosts). Adapter 8/9 (`0803/08040000`,
safe-island "sfi_i2c") and the `i2c_slave` alias of bus 2 are disabled — correct, no AP consumer.

| Bus | DT children | Live | Assessment |
|---|---|---|---|
| i2c-0 `04010000` | `lt7911uxc@43` | instantiated, **unbound** (no `lontium,lt7911uxc` driver in the vendor kernel) | EVB HDMI-input bridge; MS-R1 has no HDMI **in**. Silent, no traffic (driverless ⇒ no probe IO). Cleanup candidate: disable node. |
| i2c-1 `04020000` | rts5453 pair (id 2/3) | disabled | correct (no CC chips on HDMI/Type-A combos). |
| i2c-2 `04030000` | `codec@1a` rt5682s, `i2c-hid-dev@68/@15` | disabled | correct: MS-R1 has no on-board ALC codec; audio = SoC HDA over DP/HDMI + USB. |
| i2c-3 `04040000` | `ra8900ce@32` (compat `rtc,rx8900`) | bound `rtc-rx8900`, IRQ group `pinctrl_ra8900ce_irq` present | the system RTC — keep. |
| i2c-5 `04060000` | `keyboard@3a` (`hid-over-i2c`) | instantiated, **unbound**; `i2c_hid_of` module loaded, usecount 0 → probe failed (NACK, vendor kernel logs it silently) | phantom EVB touchscreen/keyboard. One failed probe per boot, no error-line spam. Cleanup candidate: disable node. |
| i2c-6 `04070000` | `ec@76` cros-ec (battery/pwrkey/gpio/fan subtree) | disabled | correct: MS-R1 has no Chrome EC; fan/power = PM mailbox (`docs/platform/cooling.md`), power button = PM firmware (no AP interface; do **not** fabricate). The EC's `cix_ec_gpio` phandle is referenced by `codec@1a` (disabled), `wlan-poweren` (disabled), **and** `wireless_bluetooth` + `rfkill_wwan` (both `okay`, CIX vendor compatibles with no driver in this kernel → never probed). A provider reference dangling against the disabled EC: harmless while those drivers are absent, but enabling the EC would give them real providers (BT reset / WWAN power GPIOs on the EC expander). |
| i2c-7 `04080000` | rts5453 pair (id 0/1) | bound `rts5453h`, typec ports registered | the two real Type-C sockets — keep. |

**40-pin header I2C** (datasheet pins 3/5 = SDA0/SCL0, 27/28 = SDA2/SCL2): usable from userspace
(`/dev/i2c-*`, adapter 0 and 2 respectively per vendor numbering) — both buses carry no *enabled*
children that generate traffic, so external devices on the header are safe. No DT change needed;
pinout already documented in connectors.md §3.

## SPI

| Host | DT children | Live | Assessment |
|---|---|---|---|
| `spi@04090000` | `spi@0_0`, `spi@0_1` both `rohm,dh2228fv` | both bound — **via spidev's compat table**, not an RF driver | accidental-but-stable userspace handles at `/dev/spidev0.0/0.1`. The DH2228FV identity is an EVB fiction. |
| `spi@040a0000` | `spi@1_0` `rohm,dh2228fv` | same, `/dev/spidev1.0` | **this is the 40-pin header's SPI2** (note below) — `/dev/spidev1.0` is the header handle. |
| `spi@08070000` (`sf_spi`, safe island) | `spi@2_0`/`spi@2_1` (`rohm,dh2228fv`, inert with the host) | disabled | correct: `sfi_spi_grp` pinctrl exists but no AP consumer; keep off. |
| `xspi@04180000` | `jedec,spi-nor` | disabled | **by design**: the NOR is firmware-owned; firmware reflashes go through the EFI-shell FlashUpdate path (`firmware/FLASH-SPEC.md`), never through the AP. Keep off. |

Header "SPI2" (datasheet pins 19/21/23/24/26 = MOSI/MISO/CLK/CS0/CS1): **settled — `spi@040a0000`**
(DT alias `spi1`, pinctrl group `pinctrl_fch_spi1_grp`); not `spi@04090000` (its pads 0xA8-0xB8 @fn0
are the HDA group) and not the safe-island `spi@08070000`. Chain, all pad-level: the CIX firmware
pinmux (`ref/q3-research/edk2-cix-sky1/edk2-platforms/Platform/CIX/Sky1/{Edge,Merak}/Library/
PinMuxTableLib/PinMuxTableLib.c:98-102`) muxes `IO_S0_GMAC1_TXD0..TXD3` + `TX_CLK` at `IO_FUNC02`
under the comments `SPI2_MISO / CS0_L / CS1_L / MOSI / CLK` (pad numbers per
`Silicon/CIX/Sky1/Include/IoConfig.h`: 0x1E8/0x1EC/0x1F0/0x1F4/0x1F8); `pinctrl_fch_spi1_grp` in the
live tree is **exactly those five pads at function 2** (`dtb/msr1-c5.dts:4236-4238`, phandle `0x3b`)
and is the `pinctrl-0` of `spi@040a0000` (`:1476`). That pinmux carries **both** header chip-selects
on one controller, so the two CS pins need no second host — the single `spi@1_0` child is a
board-device artifact. Naming trap (why sources conflict): EDK2 calls `04090000`/`040A0000`
"SPI0/SPI1", the block diagram calls the XSPI boot flash "SPI0" and the optional dTPM "SPI1"; only
the pinmux tables and the vendor GPIO datasheet use "SPI2" for `040A0000` — **trust pads, not
names**. Independently corroborated on the I2C side: datasheet `I2C0`/`I2C2` = aliases i2c0/i2c2 =
`0401/04030000` (`pinctrl_fch_i2c0/i2c2` pads 0x78/0x88). Zero-inference physical check when the
header is next in use: jumper 19↔21 and loop back on `/dev/spidev1.0` (`spidev_test` echoes its own
bytes); `/dev/spidev0.0` must not echo.

## c6 candidate list (priority order, all optional)

1. Disable `lt7911uxc@43` (i2c-0) and `keyboard@3a` (i2c-5) — kills two dead EVB devices; zero risk,
   zero function change. (Only worthwhile if c6 is being rebuilt for another reason.)
2. Drop `usb-role-switch` + connector `port` graph from `usb-controller@90f0000/@9160000` —
   removes dangling endpoints into disabled connectors. Cosmetic.
3. Relabel the `rohm,dh2228fv` SPI children under the two enabled hosts as intended users
   (`spidev`, or the real add-on device if the 40-pin header ever gets one) — three live, five in
   the tree; the two under disabled `spi@08070000` stay with that host.
4. VBUS regulators: **not** proposed — no evidence of port switches on this board (vendor trees
   carry none); re-open only with schematic data.

Everything else bus-facing (Type-C PD pair, RTC, xspi/sfi isolation, USB2.0-A controllers,
safe-island i2c/spi slave) matches measured reality and must carry forward **unchanged** into c6.
