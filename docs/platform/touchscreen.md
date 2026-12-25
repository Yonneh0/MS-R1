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

### Fix installed

`/etc/udev/rules.d/96-msr1-touchscreen.rules` (repo copy:
[`etc/udev/rules.d/96-msr1-touchscreen.rules`](../../tools/etc/udev/rules.d/96-msr1-touchscreen.rules))
sets `LIBINPUT_CALIBRATION_MATRIX="0.428571 0 0.571429 0 0.75 0"` — that is
`a = 1920/4480`, `c = 2560/4480` (the top‑left X offset), `e = 1080/1440`, `f = 0`. Applied and
verified: `libinput` now prints `Calibration: 0.43 0.00 0.57 0.00 0.75 0.00` for `event4`, and the
`pointer` interface stays `identity matrix`.

**Those four numbers are a function of the layout, so they are generated, not maintained.**
[`tools/msr1-touchmap/`](../../tools/msr1-touchmap/) reads the live layout (Mutter
`GetCurrentState`, else `xrandr`, else `monitors.xml`), places the panel's own rectangle inside the
stage bounding box, composes in the output's rotation, and writes the rule — then re-probes the HID
interface so the compositor re-reads the property without unplugging the panel (`mutter` opens
libinput devices once; `udevadm trigger` alone does not reach it). `watch.py` subscribes to
`org.gnome.Mutter.DisplayConfig MonitorChanged` and re-applies on connect/disconnect/move/rotate.
Which connector the panel is on lives in `/etc/msr1/touchmap.conf`; with it unset the tool refuses
to write a rule rather than map touch onto an arbitrary output.

The regression case in `tools/msr1-touchmap/test_touchmap.py` asserts the generator reproduces the
matrix above for this exact layout, so the tool cannot silently drift from the verified result.
Runtime behaviour on the board is still to be confirmed; the geometry is unit-tested, the
`MonitorChanged` path is not yet observed on this machine.

Three udev traps were measured here and are written into the rule's comments: rules are one-per-line
(no backslash continuation), the `ATTRS{idVendor}`+`{idProduct}`+`{bInterfaceNumber}` combination does
not match this device although each matches alone (the `ID_USB_*` ENV keys do), and hwdb is never
consulted for this device so an `/etc/hwdb.d` entry silently does nothing.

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
