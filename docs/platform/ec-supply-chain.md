# The dead EC is one root cause with two symptoms: NIC #2 and every power control

`[MEASURED 2026-12-22]` Board rebooted on the moved switch port; wired was dark, the desktop had no
Performance entry, and `powerprofilesctl` reported `balanced` with nothing behind it. Both trace to
the same device. Related: [power-posture.md](power-posture.md) (what performance mode can mean here),
[connectors.md](connectors.md) (RJ45/PRC3-PRC4 wiring), [../../firmware/FLASH-SPEC.md](../../firmware/FLASH-SPEC.md).

## 1. The EC

Live device tree (`sky1-evb.dtb`) describes `ec@76` on I²C bus 6 as `google,cros-ec-i2c` — the ITE
ChromeOS-EC-compatible part that owns power sequencing, fan policy and an GPIO expander
(`cix,cix-ec-gpio`, referenced as phandle `0x2c`).

`[MEASURED]` It does not answer:

```
cros-ec-i2c 6-0076: i2c transfer failed: -6          # ENXIO, no ACK
cros-ec-i2c 6-0076: Cannot identify the EC: error -6
cros-ec-i2c 6-0076: cannot register EC
```

- Bus 6 is a real adapter (`Cadence I2C at 04060000`), not a mux channel, and `6-0076` is instantiated.
- A manual rebind (`echo 6-0076 > /sys/bus/i2c/drivers/cros-ec-i2c/bind`) fails identically, so this
  is not a probe-order race.
- Direct reads at `0x76`, `0x77`, `0x18`, `0x19` on bus 6 all fail — the chip does not ACK any of the
  usual EC addresses.
- Consequences visible in Linux: no `cix-ec-gpio` gpiochip (only the four `cdns` chips register), no
  fan in any hwmon, `cix-fan-policy.service` inactive with no way to work.

Why this is plausible rather than a dead board: we boot a **CIX EVB** device tree on a **Minisforum
MS-R1**. The MS-R1's EC either sits elsewhere (different bus/address) or is not wired to a Linux-visible
master at all. Nothing here says the EC is broken; it says *our tree is looking in the wrong place*.
Settling that needs the vendor's own tree or a bus map, not a guess.

## 2. Symptom A — the second RTL8127 never probes

The two RJ45 ports are one PCIe Gen4 x1 each: `pcie@0a0e0000` (RC3/PX11) and `pcie@0a0d0000`
(RC4/PX10). Only RC3 ever enumerated. Chain of causation, each link measured:

1. `pcie@0a0d0000` carries `wlan-en-supply` → phandle `0x92` = the `wlan-poweren` node.
2. `wlan-poweren` is a `regulator-fixed` on `gpio = <0x2c 0x60 0x00>` — i.e. pin 96 of the EC expander.
3. The EC never registers, so that gpiochip never exists → `wlan-poweren` sits in
   `deferred probe pending` and no `WLAN_POWEREN_PCIE` regulator appears (only `regulator-dummy` and
   `VDD_3V3_PCIE` do).
4. Therefore `a0d0000.pcie` never probes: its only kernel line is
   `platform a0d0000.pcie: deferred probe pending` and its sysfs dir carries `waiting_for_supplier`.
   No bus is created for RC4 at all (`/sys/class/pci_bus` has only 0000:60, 0001:90, 0002:30).

The asymmetry is the proof: **the working RC3 node has no `wlan-en-supply`** (only `reset-gpios`),
and the driver prints `no wlan-en regulator found` for the other four controllers and works fine —
the supply is optional at runtime. It is EVB cruft bolted onto the NIC's node.

This is also why the vendor build had both ports and ours has one: under ACPI the controllers come
from the DSDT, which has no such phandle dependency.

## 3. The fix

`CONFIG_OF_OVERLAY` is **off** on this kernel (`/sys/kernel/config` exists but has no `device-tree`
dir), so a live overlay is not an option; the property has to go before boot. One line, no reboot-free
path exists.

```sh
dtc -q -I dtb -O dts /mnt/esp/SKY1-EVB.DTB -o /tmp/orig.dts
# delete exactly: wlan-en-supply = <0x92>;
dtc -q -I dts -O dtb /tmp/nicfix.dts -o /tmp/nicfix.dtb
diff <(dtc -q -I dtb -O dts /tmp/orig.dtb)  <(dtc -q -I dtb -O dts /tmp/nicfix.dtb)
#   2868d2867
#   <                       wlan-en-supply = <0x92>;
```

Verified before deploying: the diff is that single line; the `pcie@0a0d0000` node keeps `reg`,
`num-lanes = <0x01>`, `resets` and its `pcie_reset` name; the blob is 31 bytes smaller.

Deploy as a **new** DTB plus a new GRUB entry, never in place:

- `/SKY1-EVB-NICFIX.DTB` on the ESP, entry `'2 DT-nicfix'` cloned from entry 0 with
  `devicetree /sky1-evb-nicfix.dtb`.
- `set default=0` is left alone. GRUB is aimed at entry 2 once via a hand-written
  `GRUB/grubenv` (`next_entry=2`; `grub-editenv` is absent) — so if the patched tree ever failed to
  boot, the next power cycle returns to the known-good entry without anyone touching the board.

Rollback: delete the entry, the `.DTB` and `grubenv`. `SKY1-EVB.DTB` was never modified.

## 4. What the EC still costs us

Fixing the NIC does not resurrect the EC. Until the correct bus/address is known (or the vendor tree
is used), these stay unreachable from Linux: fan speed and its `mute/normal/performance` states,
battery/charge/lid/pwrkey, and the EC GPIO bank. The CPU frequency picture is a separate failure —
SCMI, not the EC — and is covered in [power-posture.md](power-posture.md).

## 5. Verified result — `[MEASURED 2026-12-22]`

`set default=2` is now persistent (the fix must survive a reboot, so this is deliberately **not** a
one-shot). Note for the record: `next_entry` **does not work on this board** — the vendor `GRUB.CFG`
is hand-written and contains no `load_env` block, so nothing ever reads that variable; a first attempt
using a hand-crafted `GRUB/grubenv` was silently ignored and `grubenv` has been removed.

After the reboot into `SKY1-EVB-NICFIX.DTB`:

| check | result |
|---|---|
| live tree property | `pcie@0a0d0000` now lists only `vcc-pcie-supply` — `wlan-en-supply` gone |
| PCI | **two** RTL8127: `0002:01:00.0` and `0003:31:00.0` |
| new port | `enP2p1s0` = `38:05:25:34:15:0f`, `NO-CARRIER` gone, `r8127: enP2p1s0: link up` at **9.4 s**, `2500Mb/s` full-duplex, link partner advertising |
| old port | `enP3p49s0` = `38:05:25:34:15:10` now `NO-CARRIER` — the cable really did move, as reported |
| addressing | no DHCP server on the moved port → static `10.255.0.2/24` never-default via `r1-lan` |
| reachability | X1 (`10.255.0.3`) → 4/4 replies `<1 ms`; SSH over `root@10.255.0.2` works; WiFi untouched |

**Side effect worth knowing:** giving RC4 a controller changed enumeration order. The old NIC moved
from `0002:31:00.0` to `0003:31:00.0` and its interface name changed `enP2p49s0` → `enP3p49s0`, and
the new one took `enP2p1s0`. Any profile or script pinning those names breaks; `r1-lan` was changed to
match `802-3-ethernet.mac-address = 38:05:25:34:15:0f` with `connection.interface-name` cleared.

Rollback (reverts the NIC fix — read the caveat): setting `set default=0` boots entry 0, the untouched
`SKY1-EVB.DTB`, which lacks the nicfix property and therefore **drops NIC #2 (the second RTL8127)**;
only do this if you mean to give up the second NIC. To keep both NICs, leave `set default=2` (see
[boot-chain.md](boot-chain.md) §5 / the R1 fleet card). If you do roll back, also delete
`/SKY1-EVB-NICFIX.DTB` and the '2 DT-nicfix' entry.
