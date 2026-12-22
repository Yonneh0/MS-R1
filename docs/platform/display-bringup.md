# Display bring-up — CIX Sky1 / MS-R1

Configured facts and the command that reads them live. No narrative, no state counts.
Socket↔controller pairing is in [video-stack.md](video-stack.md) §1 — not repeated here.

## Output topology

Five DPU instances, driver `linlondp`, each its own DRM card; connector numbers increment across cards.

| card | disp-controller | connector | socket | live today |
|---|---|---|---|---|
| card0 | `14010000` | DP-1 | front Type-C | no monitor attached |
| card1 | `14080000` | DP-2 | rear Type-C | **Prechen** (`XYK`/`Display`), 256 B EDID, 1920x1080 |
| card2 | `140f0000` | eDP-1 | eDP (panel not fitted) | disconnected |
| card3 | `14160000` | **DP-3** | **HDMI** | **HP OMEN 27i**, 256 B EDID, 2560x1440 (144/120/60 Hz) |
| card4 | `141d0000` | DP-4 | `USB 3.2` Type-A (carries DP) | nothing attached; PHY never configured |

`card3` DPTX = node `dp@141b0000`, device `141b4000.dp`, driver module `trilin_dpsub`.
Card *numbers* shift if a DPU is rebound — address outputs by `cardN-CONNECTOR`.

Read: `for c in /sys/class/drm/card[0-9]-[A-Z]*; do echo $c $(cat $c/status) $(cat $c/enabled); done`
EDID identity as the compositor saw it (connector + vendor + product + serial + mode + scale):
`cat ~/.config/monitors.xml`. Raw EDID length: `wc -c < /sys/class/drm/card1-DP-2/edid`

## Combo-PHY mode gate — real, but not fatal, and no module needed

`usb-phy@9110000` (`usbc_phy2`) is the PHY behind `dp@141b0000` (`phy-names="dp_phy"`).
`phy-cix-usbdp.c` applies `default_conf` to `attrs.mode` at probe **only when the node lacks
`mode-switch`** (`:1595`); with `mode-switch` present the write is deferred to the Type-C mux `.set`
(`:857`), and no typec port is bound on `9110000`/`9180000` — `port0`/`port1` (RT5453, i2c adapter 7
`0x30`/`0x31`) drive `9030000`/`90a0000` only. The inherited `sky1-evb.dts` declares `mode-switch` on
all four PHYs regardless.

A/B measured on one build, module absent: `141b4000.dp` logs `mode is not PHY_MODE_DP` ×100 then
`Wait too long for phy ready!` — **and the HDMI connector still reaches `connected`/`enabled`, 256 B
EDID, 35 modes, and scans out** (hardware HPD + the fixed DP→HDMI bridge). So the bail costs nothing
but 101 dmesg lines; `drivers/msr1-dpforce` only silences them and **takes that socket's USB 3 away**,
so `msr1-dpforce.service` is installed **disabled** and the module is diagnostic-only.

Correct in-tree fix: drop `mode-switch`/`orientation-switch` from `usbc_phy2`/`usbc_phy3` in MS-R1's
copy of the EVB tree, so `:1595` applies `default_conf` itself.
Verify: `dmesg | grep -ac "Wait too long"` → 0 with `card3-DP-3/{status,modes}` unchanged.
Read: `ls /sys/class/typec_mux/`, `systemctl is-enabled msr1-dpforce.service`,
`ls /sys/firmware/devicetree/base/soc@0/usb-phy@9110000/mode-switch`

Separate source bug, unrelated to whether the gate bites: `cix_dp_phy_ops` (`phy-cix-usbdp.c:1335`)
has no `.get_status`, so `phy_get_status()` returns `-EOPNOTSUPP`, and `trilin_dp_typec_dp_hpd_status()`
(`trilin_dptx.c:2789`) ANDs that errno with `PHY_STATUS_HPD_HIGH = BIT(0)` → reports HPD **high**
spuriously. Details in [video-stack.md](video-stack.md) §3.

## GL: Wayland is the only correct path

The kernel DPU driver is named `linlondp`, so X/mesa look for `linlondp_dri.so`, which does not
exist → **GLX can never work**: `(EE) AIGLX error: unable to load driver linlondp`.
The Mali (**`Mali-G720-Immortalis`**) works over EGL/GBM — that is the only working GL.
Consequence: GNOME on X11 artifacts and eventually dies (`failed to load driver: zink` →
`drisw` → `gnome-session-failed`); run the **Wayland** session. `NVRM: ... RmInitAdapter failed`
during a session is `gsd-xsettings` merely enumerating `/dev/nvidia*`; the V100 is not in the
display/GL path. Nothing needs the V100 — that is what the Mali is for.
Read: `grep -a "glamor X acceleration" /var/log/Xorg.0.log`, `loginctl` then
`loginctl show-session <ID> -p Type -p User`

## Boot path: initramfs plymouthd

`splash` is on the kernel cmdline, and `plymouthd` is started **inside the initramfs** — it
survives `switch_root` (`cgroup=/init.scope`, `exe=/usr/sbin/plymouthd (deleted)`), so masking
`plymouth-start.service` does not stop it and `plymouth --ping` keeps answering. That single
condition deadlocked `plymouth-quit-wait` → `multi-user.target`/`graphical.target` never
reached, and made the DM defer its server forever.

Board fix: mask `plymouth-start.service` + `plymouth-quit-wait.service`, and
`msr1-no-splash.service` (`plymouth quit` then `pkill plymouthd`, `Before=gdm.service
lightdm.service graphical.target getty.target`).
Read: `systemctl is-system-running` (must be `running`), `pgrep -x plymouthd` (must be empty)

## Display manager

The image's GDM has `XorgEnable=false` and, for a cause not yet identified, starts no server at
all (`journalctl` shows only systemd's Start/Stopped lines; 0 `/dev/dri` opens; no children).
Board therefore runs **LightDM** with `autologin-user=yonneh` (uid 1000; root autologin removed),
`autologin-user-timeout=0`, `user-session=gnome-wayland`, greeter `lightdm-gtk-greeter`.
`/etc/X11/xorg.conf.d/10-msr1-dp.conf` pins `kmsdev=/dev/dri/card3` and matters only if an X session
is ever started. `/etc/gdm3/daemon.conf` still carries a leftover `EnableDebug=true` to revert.
Read: `readlink -f /etc/systemd/system/display-manager.service`,
`grep -E '^user-session|^greeter-session|^autologin-user' /etc/lightdm/lightdm.conf`
