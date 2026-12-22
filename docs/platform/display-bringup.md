# Display bring-up — CIX Sky1 / MS-R1

Configured facts and the command that reads them live. No narrative, no state counts.

## Output topology
Five DPU instances, driver `linlondp`, each its own DRM card; connector numbers increment across cards:

| card | disp-controller | connector | notes |
|---|---|---|---|
| card0 | `14010000` | DP-1 | seat0 "master" |
| card1 | `14080000` | DP-2 | |
| card2 | `140f0000` | — | eDP path (`eDP-1`) |
| card3 | `14160000` | **DP-3** | the live monitor: 256 B EDID, 2560x1440 (144/120/60 Hz) |
| card4 | `141d0000` | DP-4 | |

`card3` DPTX = node `dp@141b0000`, device `141b4000.dp`, driver module `trilin_dpsub`.

Read: `for c in /sys/class/drm/card[0-4]; do echo $c $(basename $(readlink -f $c/device)); done`
Monitor/EDID: `cat /sys/class/drm/card3-DP-3/modes | head -1; wc -c < /sys/class/drm/card3-DP-3/edid`

## Combo-PHY mode gate (why the connector used to stay `enabled=disabled`)
`usb-phy@9110000` (USBC2) is the PHY behind `dp@141b0000` (`phy-names="dp_phy"`).
`phy-cix-usbdp.c` applies `default_conf` to `attrs.mode` only at probe **when the node lacks
`mode-switch`** (`:1595`); with `mode-switch` present the write is deferred to the Type-C mux
`.set` callback (`:857`), and no Type-C port is bound to that mux — `port0`/`port1` (RT5453,
i2c-7 `0x30`/`0x31`) drive `9030000`/`90a0000` only. So `phy_get_mode()` never returns
`PHY_MODE_DP` and `trilin_dptx.c:2864` rejects every HPD.

Board fix: `drivers/msr1-dpforce` module + `msr1-dpforce.service` (ordered `Before=gdm.service
graphical.target`), installed to `/usr/lib/modules/$(uname -r)/extra/`.
Read: `dmesg | grep -a "mode after"` (expect `mode after=19`, `PHY_MODE_DP=19` in this fork),
`ls /sys/class/typec_mux/`, `systemctl is-enabled msr1-dpforce.service`

## GL: Wayland is the only correct path
The kernel DPU driver is named `linlondp`, so X/mesa look for `linlondp_dri.so`, which does not
exist → **GLX can never work**: `(EE) AIGLX error: unable to load driver linlondp`.
The Mali (**`Mali-G720-Immortalis`**) works over EGL/GBM — that is the only working GL:
`grep -a "glamor X acceleration" /var/log/Xorg.0.log`.
Consequence: GNOME on X11 artifacts and eventually dies (`failed to load driver: zink` →
`drisw` → `gnome-session-failed`); run the **Wayland** session. `NVRM: ... RmInitAdapter failed`
during a session is `gsd-xsettings` merely enumerating `/dev/nvidia*`; the V100 is not in the
display/GL path.
Read: `loginctl show-session $(loginctl -no-legend | awk '$3=="root"{print $1; exit}') -p Type`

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
Board therefore runs **LightDM**, autologin root, `user-session=gnome-wayland`,
greeter `lightdm-gtk-greeter`, X pinned to card3 by `/etc/X11/xorg.conf.d/10-msr1-dp.conf`.
Read: `readlink -f /etc/systemd/system/display-manager.service`,
`grep -E '^user-session|^greeter-session|^autologin-user=' /etc/lightdm/lightdm.conf`
