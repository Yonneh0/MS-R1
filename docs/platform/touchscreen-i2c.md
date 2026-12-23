# I2C touchscreen — device spec (MS-R1 / CIX Sky1)

Spec for the on-board I2C touch device, distinct from the USB touchscreen in the
Prechen monitor ([touchscreen.md](touchscreen.md), `27c0:0859`). Every claim carries a
`file:line` or the command that reads it. Open questions are listed at the end with the
command that settles each.

## 1. What the device is

The only I2C input device present in any source tree is the node `i2c-hid-dev@68`,
compatible `"hid-over-i2c"` — a generic HID-over-I2C placeholder, **not** a named
touch-controller. No `goodix`/`gt9xx`/`edt-ft5x06`/`himax`/`ilitek`/`ft5xx` node or driver
exists in `reference/`, `ref/`, `minisforum-docs/`, or the vendor DTS (searched; zero hits
outside the `hid-over-i2c` nodes). So the panel's identity is carried by its HID report
descriptor, read at runtime from the device, not by a static compatible.

| property | value | source |
|---|---|---|
| node | `i2c-hid-dev@68` | `reference/vendor-kernel/arch_arm64_boot_dts_cix_sky1-evb.dts:1820` |
| compatible | `"hid-over-i2c"` | same file `:1821` |
| reg (7-bit addr) | `0x68` | same file `:1822` |
| hid-descr-addr | `0x20` | same file `:1823` |
| interrupt-parent | `&s5_gpio0` | same file `:1826` |
| interrupts | `<9 IRQ_TYPE_LEVEL_LOW>` (S5_gpio0 pin 9 = GPIO010) | same file `:1827` |
| pinctrl | `&pinctrl_hiddev_68_irq` → `CIX_PAD_GPIO010_FUNC_GPIO010 (PULL_UP\|DS_LEVEL4)` | same file `:544-548`, `:1825` |

Sibling nodes on the same bus, for context: `i2c-hid-dev@15` (same IRQ pin GPIO010,
`status = "disabled"`, `sky1-evb.dts:550-554`, `:1831-1840`) and `keyboard@3a` on `&i2c5`
(`sky1-evb.dts:1890-1898`). Neither is a touch controller.

## 2. Bus / adapter

The node hangs off `i2c@04030000`, the third controller instance:

- SoC definition: `i2c2: i2c@04030000` — `reference/vendor-kernel/arch_arm64_boot_dts_cix_sky1.dtsi:961`.
- Board enable + child nodes: `&i2c2 { ... }` — `reference/vendor-kernel/arch_arm64_boot_dts_cix_sky1-evb.dts:1796`
  (the `@68` node is a child of this block, `:1820-1829`).
- MSR1 tree path: `i2c2 = "/soc@0/i2c@04030000"` — `dtb/sky1-msr1.dts:74`; node at `dtb/sky1-msr1.dts:1244-1253`.
- Linux adapter number: **2**. Evidence: `tools/msr1-dt-patch.py:144` ("No ACK at 0x68 on adapter 2")
  and the kernel log line it quotes, `i2c_hid_of 2-0068` (`tools/msr1-dt-patch.py:145`).

Confirm on the board:

```sh
i2cdetect -l                                  # adapter N ↔ controller
readlink -f /sys/bus/i2c/devices/i2c-2       # → .../i2c@04030000
cat /sys/class/i2c-dev/i2c-2/name
```

## 3. Enables — what powers / resets / interrupts it

**Interrupt:** GPIO010 (S5_gpio0 bank, pin 9), level-low, via `pinctrl_hiddev_68_irq`
(`sky1-evb.dts:544-548`, `:1826-1827`). Note `i2c-hid-dev@15` uses the *same* pin
(`sky1-evb.dts:550-554`) — the two HID slots share one IRQ line; only `@68` is enabled.

**Power / reset: nothing is described in DT.** The `@68` node carries no `vdd-supply`,
no `vddl-supply`, no `enable-gpios`, no `reset-gpios` — identical in all three trees
(vendor `sky1-evb.dts:1820-1829`, factory `dtb/factory/sky1-evb.dts:944-953`, MSR1
`dtb/sky1-msr1.dts:1244-1253`). Consequence, measured: the i2c-hid driver logs

```
i2c_hid_of 2-0068: supply vdd not found, using dummy regulator
... supply vddl not found ...
```

(`tools/msr1-dt-patch.py:145-146`). So the driver runs on a **dummy regulator** — the panel
is never switched on by software.

**No PMIC/touch rail exists to gate.** The EVB's fixed regulators are all unrelated to touch:
`VDD_3V3_PCIE` (s5_gpio0 12), `WLAN_POWEREN_PCIE` (ec_gpio 96), `ETH_3V3_PCIE` (ec_gpio 90),
`cam-power-0-3v3` (fch_gpio1 16, disabled) — `sky1-evb.dts:269-322`. None references the
touch panel. There is therefore **no DT-described power sequence** for this device; whether a
rail physically exists is a board/schematic question, not a DT one (open question Q2).

## 4. Binding

`hid-over-i2c` (upstream `Documentation/devicetree/bindings/input/hid-over-i2c.txt` /
`hid/i2c-hid.yaml`). Required: `compatible`, `reg`, interrupt (`interrupt-parent` +
`interrupts`, or `irq-gpios`). Optional but driver-consumed: `hid-descr-addr` (descriptor
offset; default 0x00, here 0x20), and the supplies `vdd-supply` / `vddl-supply` — the i2c-hid
core requests these and falls back to a dummy regulator when absent (the exact fallback seen in
§3). `reset-gpios` / `vddio-supply` are honoured where the panel binding defines them.

## 5. Driver

An in-tree driver **does** match — no new driver is required for the generic case:

- Running kernel `6.6.10-cix-build-generic` (`reference/kernel-config-6.6.10-cix-build-generic`):
  `CONFIG_I2C_HID=y` (`:6221`), `CONFIG_I2C_HID_CORE=y` (`:6226`), `CONFIG_I2C_HID_OF=m` (`:6223`),
  `CONFIG_HID_MULTITOUCH=y` (`:6161`), `CONFIG_HID_GENERIC=y` (`:6089`).
  → binds `drivers/hid/i2c-hid/` (module `i2c-hid.ko`); if the descriptor reports a multitouch
  digitizer, `hid-multitouch` takes the input device.
- The **vendor** kernel config enables only the ACPI path: `CONFIG_I2C_HID_ACPI=y`
  (`reference/vendor-kernel/arch_arm64_configs_cix.config:439`) — not the DT/OF path. The OF path
  is present only in the running 6.6.10 build, as a module.
- The vendor kernel **mirror** (`reference/vendor-kernel/`) contains no `drivers/input/touchscreen/`
  or `drivers/hid/` source at all (partial mirror: dts + cpufreq/phy/fan/sysctl/typec/scmi only), so
  there is no vendor touch driver to mirror.

Binding mismatch to be aware of: `"hid-over-i2c"` carries **no device identity** — the core reads
the HID report descriptor at `hid-descr-addr` (0x20) to classify the device. If the descriptor turns
out to belong to a specific controller (Goodix / FT5x06 / etc.), the compatible must change to that
controller's and the matching upstream driver (`goodix-ts`, `edt-ft5x06`, …) is required; none of
those is evidenced in any source today. That case is "the spec of a driver to write," not a blocker
for bringing the generic node up.

## 6. Device-tree variants — is the node disabled?

**Yes — the MSR1 tree disables it, and the disable is deliberate.**

| tree | `@68` status | source |
|---|---|---|
| vendor source EVB dts | `okay` | `reference/vendor-kernel/...sky1-evb.dts:1828` |
| factory blob | `disabled` | `dtb/factory/sky1-evb.dts:952` |
| MSR1 master | `disabled` | `dtb/sky1-msr1.dts:1252` |

The MSR1 disable is codified in `tools/msr1-dt-patch.py:140-147`:

```python
dict(
    id="phantom-i2c-hid",
    path=("soc@0", "i2c@04030000", "i2c-hid-dev@68"),
    props={"status": '"disabled";'},
    why="No ACK at 0x68 on adapter 2. Source of the pair "
        "'i2c_hid_of 2-0068: supply vdd not found, using dummy regulator' / "
        "'supply vddl not found'.",
),
```

`dtb/derive.py` does **not** touch this node — it only re-derives cpu/domain/capacity/idle/cooling/OPP
variants from the master (`dtb/derive.py:1-13`); the `@68` status comes from `msr1-dt-patch.py` applied
to the factory blob.

**This is the bug the task suspected.** The disable rationale is "No ACK at 0x68" — but no-ACK is
equally consistent with *unpowered / held in reset*, and §3 shows software never powers it (dummy
regulator, no rail). "ACKs nothing" is therefore an unproven hypothesis, not a finding; the same
wording in `docs/platform/audio-msr1.md:15-18` should be reclassified from fact to hypothesis.

**Minimal DT change** to stop disabling it: flip the `phantom-i2c-hid` entry in
`tools/msr1-dt-patch.py:140-147` from `status "disabled"` to `"okay"` (or delete the entry **and**
carry `okay` in the source, since the factory blob is also `disabled` — deleting the patch alone
leaves it off). Note this only un-hides the node; it does not power the panel (§3, Q2).

## 7. DT node to ship

```dts
&i2c2 {                              /* i2c@04030000, Linux adapter 2 */
    touchscreen@68 {                /* unit-address must match reg */
        compatible = "hid-over-i2c";
        reg = <0x68>;
        hid-descr-addr = <0x20>;
        interrupt-parent = <&s5_gpio0>;
        interrupts = <9 IRQ_TYPE_LEVEL_LOW>;   /* GPIO010, level-low */
        pinctrl-names = "default";
        pinctrl-0 = <&pinctrl_hiddev_68_irq>;  /* sky1-evb.dts:544-548 */

        /* vdd-supply  = <&...>;   REQUIRED once the rail is identified (Q2); absent today */
        /* vddl-supply = <&...>;   if the panel has a separate IO rail */
        /* reset-gpios = <&... GPIO_ACTIVE_LOW>;  only if the panel has a reset/hold line (Q3) */

        status = "okay";
    };
};
```

**Driver that binds it:** `i2c-hid` (`drivers/hid/i2c-hid/`, `i2c-hid.ko`; `CONFIG_I2C_HID=y`,
`CONFIG_I2C_HID_OF=m` in the running kernel), then `hid-multitouch` / `hid-generic` per the
descriptor. No vendor-specific driver exists or is needed for the generic path.

## 8. Open questions — each with the command that answers it

| # | question | command / method |
|---|---|---|
| Q1 | Does the panel ACK once powered? (today: no-ACK, `msr1-dt-patch.py:144`) | `i2cdetect -y -r 2` after enabling the rail; also `ls /sys/bus/i2c/devices/ \| grep 2-0068` |
| Q2 | What rail / enable GPIO powers the panel? (none in DT, §3) | `cat /sys/kernel/debug/regulator/regulator_summary`; `grep -r . /sys/class/regulator/*/name`; measure panel VDD on the bench; consult the MGP1WSB schematic |
| Q3 | Is there a reset / power-hold GPIO? (none in DT) | `gpioinfo`; compare against the schematic; check `ec_gpio` / `fch_gpio` expander pins |
| Q4 | What is the device's real identity (touchscreen vs other HID)? | once Q1 passes: `dmesg \| grep -iE 'i2c-hid\|hid'` (report descriptor + product id), or read the descriptor at offset 0x20 on adapter 2 |
| Q5 | Does firmware leave the rail off by default? (lead's hypothesis) | enable the rail identified in Q2, re-run Q1; if it then ACKs, the "absent" reading was wrong |
| Q6 | Is `@68` populated at all on this board, or an EVB reference-design leftover? | bench/visual inspection of the touch connector; cross-check Q1/Q4 results |

## 9. Sources consulted

- `reference/vendor-kernel/arch_arm64_boot_dts_cix_sky1-evb.dts` (node, pinctrl, regulators, keyboard)
- `reference/vendor-kernel/arch_arm64_boot_dts_cix_sky1.dtsi:961` (i2c2 = i2c@04030000)
- `reference/vendor-kernel/arch_arm64_configs_cix.config:439` (vendor enables I2C_HID_ACPI only)
- `dtb/factory/sky1-evb.dts:944-953`, `dtb/sky1-msr1.dts:74,1244-1253`
- `tools/msr1-dt-patch.py:140-147` (phantom-i2c-hid), `dtb/derive.py:1-13`
- `reference/kernel-config-6.6.10-cix-build-generic` (I2C_HID / HID_MULTITOUCH)
- `docs/platform/audio-msr1.md:15-18` (the "ACK nothing" claim to reclassify)