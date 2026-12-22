# MS-R1 video stack — sockets, PHYs, connectors

Labels: **[MEASURED]** read off this board, **[SOURCE]** `6.6.10-cix-build-generic` at
`/root/src/linux-cix-6.6` (also mirrored under `reference/`), **[VENDOR]** Minisforum
`MS-R1-Docs`. Every claim names the command that re-reads it.

## 1. Socket → controller map

Four combo PHYs (`cix,sky1-usbdp-phy`, vendor labels `usbc_phy0..3`) and five DPTX
transmitters (`CIXH502F`, labels `dp0..dp4`). Pairing from the `dp-port` child phandles in
the live tree, cross-checked against `sky1.dtsi` `phys = <&usbcN_dp_phy>` and against the
vendor block diagram (`evidence/minisforum/MS-R1-P1WSB-Block.png`):

| Socket (vendor) | DRM connector | card | DPU (`linlondp`) | DPTX (`trilin_dpsub`) | combo PHY | typec port |
|---|---|---|---|---|---|---|
| eDP (optional, not fitted) | `eDP-1` | card2 | `140f0000` | `dp2` `14144000` | none (internal, `edp-panel`) | — |
| Type-C (front) | `DP-1` | card0 | `14010000` | `dp0` `14064000` | `9030000` (`usbc0_dp_phy`) | RT5453 `i2c-7 0x30` → `port0` |
| Type-C (rear) | `DP-2` | card1 | `14080000` | `dp1` `140d4000` | `90A0000` (`usbc1_dp_phy`) | RT5453 `i2c-7 0x31` → `port1` |
| HDMI 2.0 | `DP-3` | card3 | `14160000` | `dp3` `141b4000` | `9110000` (`usbc2_dp_phy`) | **none** |
| Type-A `USB 3.2` (carries DP too) | `DP-4` | card4 | `141d0000` | `dp4` `14224000` | `9180000` (`usbc3_dp_phy`) | **none** |

Read: `for c in /sys/class/drm/card[0-9]-[A-Z]*; do echo $c $(cat $c/status) $(cat $c/enabled); done`
PHY pairing: `od -An -tx1 -N4 /sys/firmware/devicetree/base/soc@0/usb-phy@9110000/dp-port/phandle`
vs the same on each `dp@…/phys`.

Connector numbering is per-DRM-card and the numbers increment globally, so a card index
changes if a DPU is rebound — address outputs by `cardN-CONNECTOR`, never by number alone.

**It is all-transmit, no receive.** `drivers/gpu/drm/cix/` is `cix_display.c`, `cix_virtual.c`,
`dptx/`, `linlon-dp/`; there is no DPRX/capture path anywhere, so no DP socket on this board
can be an input. The HDMI socket is a fixed **DP→HDMI** converter whose input is the SoC's
`usbc2` lanes **[VENDOR]**, which is why it passes a monitor's EDID and trains as if it were a
DP sink. **[MEASURED]** HDMI reaches `connected`, 256-byte EDID, 35 modes, `2560x1440`,
trained `rate:540000 lanes:2`, and DRM debugfs shows `DP-3 → crtc-0`.

## 2. DP alt-mode on the Type-C sockets works

With a monitor attached to a Type-C socket the full handoff runs, unassisted, at boot:

```
rts5453h 7-0031: typec port(1): alt mode(Alt Mode:DP)
rts5453h 7-0031: typec port(1): register partner
cix-usbdp-phy 90a0000.usb-phy: typec orientation switch: 2
cix-usbdp-phy 90a0000.usb-phy: usbdp_typec_mux_set mode: 6
trilin-dptx-cix 140d4000.dp: dp hpd event received: Plugged
trilin-dptx-cix 140d4000.dp: [drm:trilin_dp_core_on] main link training done! rate:270000 lanes:4
```

Result: `card1-DP-2 connected enabled`, EDID 256 B, 15 modes, first `1920x1080`,
`DP-2 → crtc-0`. This needs no out-of-tree module and no DT edit.
Read: `dmesg | grep -aE "Alt Mode|mux_set|link training done"`.

## 3. The one real PHY defect, and it is not fatal

`phy-cix-usbdp.c:1595` applies `default_conf` to the PHY mode at probe **only if the node
lacks `mode-switch`**; otherwise the mode is left to the typec mux `.set` (`:857`).
`sky1-evb.dts` declares `mode-switch` on all four combo PHYs (lines 1452/1500/1548/1596) and
Minisforum's live tree inherits that, but on this board only `9030000`/`90A0000` have a typec
port to drive it. So `9110000` (HDMI) and `9180000` (Type-A) never receive a mode:

```
141b4000.dp: mode is not PHY_MODE_DP     ×100  (DP_HPD_MAX_TRIES)
141b4000.dp: [ERROR] Wait too long for phy ready!
```

**A/B measured on one build** (this documented state vs. an out-of-tree module writing
`PHY_MODE_DP` + `systemctl disable --now` and reboot): the bail is real and the connector is
unaffected — HDMI still reaches `connected`/`enabled`/256-byte EDID/35 modes and scans out.
`14224000.dp` logs nothing at all (no HPD event ever, nothing on the other end). So the
`Wait too long` line is noise from an unconfigured port, not a lost display. **[MEASURED]**

Correct fix, in the tree, not in a module: MS-R1's copy of the EVB tree should not declare
`mode-switch`/`orientation-switch` on `usbc_phy2` and `usbc_phy3`, because no typec port is
bound to them there; then `:1595` applies `default_conf` itself. Verify:
`dmesg | grep -ac "Wait too long"` → 0, and `card3-DP-3/{status,modes}` unchanged.

Second, independent bug found in the same chain **[SOURCE]**: `cix_dp_phy_ops`
(`phy-cix-usbdp.c:1335`) has no `.get_status`, so `phy_get_status()` returns `-EOPNOTSUPP`,
and `trilin_dp_typec_dp_hpd_status()` (`trilin_dptx.c:2789`) evaluates
`!!(phy_get_status(...) & PHY_STATUS_HPD_HIGH)` with `PHY_STATUS_HPD_HIGH = DP_STATUS_HPD_STATE
= BIT(0)` — i.e. it ANDs an errno as a bitmask and reports HPD **high**. Anything gated on that
function (e.g. `trilin_dp_replay_deferred_hotplug`, `:2828`, which latches `dp->force_hpd`)
therefore sees a phantom connect. Detection itself is `trilin_dp_connector_detect`
(`trilin_drm.c:81`) → `trilin_dp_get_hpd_state` (`trilin_dptx.c:2662`), which ORs the
hardware HPD input bit with `force_hpd`.

## 4. Removing the old blockers (what actually fixed video)

Two things, neither of them a PHY problem:

1. **`plymouthd` started in the initramfs** survives `switch_root`
   (`cgroup=/init.scope`, `exe=/usr/sbin/plymouthd (deleted)`), so `plymouth --ping` always
   answered and `plymouth-quit-wait.service` deadlocked `multi-user`/`graphical` forever; the
   display manager never reached the point of starting a server. Masking `plymouth-start` does
   not help — the running daemon is outside the unit set.
   Read: `systemctl is-system-running` (must be `running`), `pgrep -x plymouthd` (empty).
2. **GNOME must run on Wayland.** The kernel driver is named `linlondp`, so mesa looks for
   `linlondp_dri.so`; it does not exist, so GLX can never work:
   `(EE) AIGLX error: unable to load driver linlondp`. On X11 mutter falls through to
   zink→`drisw`, mis-composites, then dies (`failed to load driver: zink` →
   `gnome-session-failed`). The Mali (**`Mali-G720-Immortalis`**) works over EGL/GBM, which is
   the Wayland path. Read: `grep -a "glamor X acceleration" /var/log/Xorg.0.log`,
   `grep -a AIGLX /var/log/Xorg.0.log`.

## 5. Module reload hazard — keep this rule

`rmmod linlon_dp` **oopses the kernel** (pstore-verbatim: `__clk_put` ← `devm_clk_release` ←
`release_nodes` ← `component_master_del` ← `linlondp_platform_remove`, then a forced CIX
reset). Do not unload it.
**[MEASURED]** Re-initialising a port is safe via the platform device instead:
`echo 14080000.disp-controller > /sys/bus/platform/drivers/linlondp/{unbind,bind}` ran clean
repeatedly (rc=0, system up, card re-created). That is how a DPTX is made to re-probe.

`enable_fb=N` remains the driver default, so the DPUs create no framebuffer and `/dev/fb0` is
the EFI VGA only; this is irrelevant to Wayland and left as-is.

## 6. Open items

- `9180000` / `DP-4` (the `USB 3.2` Type-A that also carries DP): never gets a mode, and no
  monitor has been tested on it. Applying the §3 DT change should make it usable; unverified.
- `genirq: Flags mismatch irq … rts5453h` — one line, still present; the RT5453 role-switch
  IRQ sharing is wrong. It does **not** prevent alt-mode working (§2 proves that), so it is
  noise-and-correctness, not a blocker.
