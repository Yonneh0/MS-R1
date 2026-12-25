# Touchscreen — Prechen portable monitor on MS-R1

Device: `27c0:0859` *"wch.cn TouchScreen"* inside the monitor (EDID `XYK`/`Display`/`demoset-1`),
behind a Terminus `1a40:0801` USB‑2 hub in the same enclosure, on `xhci-hcd.7` → Bus 009 at 12 M.
Chain read: `udevadm info -q path -n /dev/input/event4`.

## What is not the problem

- **Drivers.** Interface `:1.0` binds `hid-multitouch`; `:1.1`/`:1.2` bind `hid-generic`.
  `authorized=1` everywhere. Read: `for d in /sys/bus/hid/devices/*:0*; do echo $(basename $d) $(basename $(readlink -f $d/driver)); done`
- **libinput classification.** `event4` → `Capabilities: touch`. Read: `libinput list-devices`
  (needs `libinput-tools`, installed 2026‑12‑22).
- **The raw coordinates.** A 60 s capture of a four-corner + centre test
  ([evidence/touch/dec22-4corner-centre.txt](../../evidence/touch/dec22-4corner-centre.txt)) shows a
  clean MT stream: 15 slots, `ABS_MT_POSITION_X` `0..16383`, `..._Y` `0..9599`, `ABS_MT_TRACKING_ID`
  incrementing with correct `-1` releases, `BTN_TOUCH` (330) pairs. Centre read `8250, 4750` →
  normalized `0.503 / 0.494`, i.e. **0.5 % error**: no swap, no mirror, no offset, no scale drift.
- **libinput was not distorting anything**: it reported `Calibration: identity matrix` before the fix.

## The actual defect

mutter 43 assigns this touch device to the **whole logical stage** rather than to its monitor, so
normalized coords were multiplied by the union of both displays instead of the panel's rectangle:

```
DP-3  HP OMEN 27i    2560x1440 @ (0, 0)       stage = 4480 x 1440
DP-2  Prechen        1920x1080 @ (2560, 0)    <- touch belongs here, and is primary
```

Consequences, matching what the operator sees: the panel's left edge lands at `2560/4480 = 0.571` of
the stage (middle of the HP) and its bottom edge at `1080/1440 = 0.75` of the stage height, so the
bottom quarter of the stage is unreachable from the panel. `~/.config/monitors.xml` is the source of
those numbers.

### Fix installed (generator + watcher, board `/usr/msr1/touchmap/`)

The rule file `/etc/udev/rules.d/96-msr1-touchscreen.rules` is generated, never maintained. Its
matrix is `a = w/W_stage, c = x0/W_stage, e = h/H_stage, f = y0/H_stage` for the panel's rectangle
inside the stage — for the two-monitor layout of the table above that is
`0.428571 0 0.571429 0 0.75 0`; with only the panel connected it is identity. The live value is
read from the rule or `udevadm info -q property -n /dev/input/<touchnode>`.

[`tools/msr1-touchmap/`](../../tools/msr1-touchmap/) (`touchmap.py` + `watch.py`, deployed to
`/usr/msr1/touchmap/`):

* **Layout → matrix.** `touchmap.py` reads Mutter `GetCurrentState` (else `xrandr`, else
  `monitors.xml`, else a `--state` JSON — the test hook), places the panel's rectangle in the
  stage bounding box (negative origins normalised), composes in the output rotation (rotated
  monitors swap the logical W/H), and renders the rule.
* **Target identity is the EDID, not the connector.** `/etc/msr1/touchmap.conf` carries
  `edid=XYK` (the panel's EDID vendor string; `GetCurrentState` exposes it as
  `('DP-1','XYK','Display','demoset-1')`). Connector names on this board drift between boots
  (five DRM cards, probe-order dependent — `monitors.xml` has seen this panel as both `DP-1`
  and `DP-3`), so name matching is a fallback only. Unresolvable selector ⇒ the tool refuses to
  write; it never maps touch onto an arbitrary output.
* **The rule only lands after an HID re-probe.** mutter opens each libinput device once and
  never re-reads the calibration property — `udevadm trigger` alone does not reach it. The
  install step unbinds/rebinds every `0003:27C0:0859.*` HID instance, then reads the udev
  property back from the recreated event node and fails (`rc=5`) if it still disagrees.
* **Privilege split.** `watch.py` (user autostart, `/etc/xdg/autostart/msr1-touchmap.desktop`)
  subscribes to `org.gnome.Mutter.DisplayConfig MonitorChanged`, debounces with a **trailing**
  2 s timer, renders the rule as the session user (where the Mutter bus lives), and pipes it to
  the single sudoers verb `/usr/msr1/touchmap/apply` → `--install` (validate rendered rule,
  tmp+rename write, udev reload+trigger, HID re-probe, live read-back). Root never needs the
  session bus or `DISPLAY`.
* **Settling guard.** A hotplug fires a signal burst and mutter may still be re-applying the
  saved layout when it stops; after every apply the watcher re-reads the layout signature and
  re-applies (max 3 passes) if it moved again — so no matrix is left computed against a
  transient stage.

**Verified on the board** (27 unit tests, host + board): `--state` fake two-monitor layout ⇒
matrix `0.428571 0 0 0 0.75 0` written, HID re-probed (`hid-multitouch/0003:27C0:0859.0004` +
sibling interfaces), live udev read-back confirmed; restore to live layout ⇒ identity re-probed
and confirmed; synthetic `MonitorChanged` (`busctl --user emit`) ⇒ debounce → apply → correct
no-op on an unchanged layout. History is journalled: `journalctl -t msr1-touchmap`. The
regression cases in `test_touchmap.py` pin the documented matrices, the EDID/name precedence,
the refuses-on-empty behaviour, and the HID name matching.

Measured traps, encoded in the tool and its comments: rules are one-per-line (no backslash
continuation); `ATTRS{idVendor}`+`{idProduct}`+`{bInterfaceNumber}` does not match this device
although each matches alone (the `ID_USB_*` ENV keys do); hwdb is never consulted for this
device, so an `/etc/hwdb.d` entry silently does nothing; **sysfs HID instance names carry
uppercase hex (`0003:27C0:0859.0004`) and live under `drivers/<driver>/`** — an earlier
lowercase `drivers/*27c0:0859.*` pattern could match no path at all, leaving the re-probe dead
and stale matrices loaded forever; **an empty selector must be refused explicitly** —
`m.name.startswith("")` is True for every connector, so an unset config silently used to map
touch onto whichever output mutter listed first.

## Still open

1. **The compositor assignment itself is the real bug** — a per-monitor touch assignment is what
   should happen; the matrix compensates for one fixed layout. Worth re-testing after a mutter
   upgrade (`dpkg-query -W gnome-shell` = 43.9).
2. **A phantom pointer interface.** Interface `:1.2` appears as a separate libinput device with
   `Capabilities: pointer`. It emitted **zero events in 60 s** of touching, so it is inert today, but
   it is a second absolute "mouse" coming from the monitor. Not suppressed, to avoid breaking a
   working touch path on a guess.
3. **The HID descriptor lies about the panel**: udev `ID_INPUT_WIDTH_MM=215 / HEIGHT_MM=90`,
   libinput `Size: 216x91mm`, versus a 16384×9600 axis box (1.707) and a 1920×1080 panel (1.778).
   Harmless for normalized mapping; wrong for anything fitting by physical size.
4. **Possible Y-edge saturation.** Four distinct corner presses produced Y = `9440, 9600, 0, 9600`,
   which cannot come from four corners if Y were linear end to end — either the presses were not at
   the extremes or the sensor clamps near one Y edge. Needs a denser sweep (slow slide down one edge)
   to settle; the raw log format is in the evidence file.
5. **One real cable hotplug still to observe at the desk.** Every link except mutter's own
   emission of `MonitorChanged` is verified above (the synthetic signal replays the same
   subscription). When the second monitor is next plugged: `journalctl -t msr1-touchmap` should
   show the event, the new matrix, the re-probe line and `live read-back` — and touch should
   stay inside the panel across connect/disconnect/move/rotate/rescale without a session restart.
