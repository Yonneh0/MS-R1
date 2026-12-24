#!/usr/bin/env python3
"""Derive the libinput calibration matrix for a touchscreen from the live display layout.

The problem this replaces: a hand-computed matrix baked into
/etc/udev/rules.d/96-msr1-touchscreen.rules for one frozen two-monitor layout. mutter assigns
a touch device to the whole logical stage instead of to its monitor, so the matrix has to carry
the target monitor's rectangle inside the stage's bounding box. Every number in it is therefore
a function of the layout, and none of them may be written by hand.

    output_norm = M . (x, y, 1)          # x, y normalized over the touch panel
    M = T(rect_in_stage) . R(transform)  # rotate into the logical frame, then place the rect

    a = w / W_stage      b = 0           c = x0 / W_stage
    d = 0                e = h / H_stage f = y0 / H_stage

with (a,b,c,d,e,f) emitted in the order libinput's Calibration Matrix property expects
(row-major 3x2). Rotations replace the identity R with the matrix for that transform.

No display server is imported at module scope, so the maths is testable anywhere.
"""

from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
from dataclasses import dataclass

# --------------------------------------------------------------------------- data model


@dataclass(frozen=True)
class Monitor:
    """One logical output, in the stage's coordinate space (pixels, top-left origin)."""

    name: str
    x: int
    y: int
    width: int
    height: int
    scale: float = 1.0
    transform: int = 0  # mutter DisplayConfig enum, see TRANSFORMS

    @property
    def logical(self) -> tuple[int, int]:
        """Size the compositor actually maps content into (mode size / scale)."""
        return (int(self.width / self.scale), int(self.height / self.scale))


TRANSFORMS = (
    "normal",
    "90",
    "180",
    "270",
    "flipped",
    "flipped_90",
    "flipped_180",
    "flipped_270",
)


# --------------------------------------------------------------------------- matrices


def rotate_matrix(transform: int) -> tuple[float, float, float, float, float, float]:
    """Map the panel's native unit square into the logical unit square for `transform`.

    A touch panel reports its own physical frame; when the compositor rotates the output, the
    logical stage rect that output occupies is rotated too, so the coordinates must be rotated
    through the centre of the unit square before the rect is applied.
    """
    if transform < 0 or transform >= len(TRANSFORMS):
        raise ValueError(f"unknown transform index {transform}")
    # Rotations of the unit square about (0.5, 0.5), expressed as (a,b,c,d,e,f).
    table = {
        "normal": (1, 0, 0, 0, 1, 0),
        "90": (0, -1, 1, 1, 0, 0),
        "180": (-1, 0, 1, 0, -1, 1),
        "270": (0, 1, 0, -1, 0, 1),
        # Flipped variants: mirror about the vertical axis, then rotate.
        "flipped": (-1, 0, 1, 0, 1, 0),
        "flipped_90": (0, 1, 0, 1, 0, 0),
        "flipped_180": (1, 0, 0, 0, -1, 1),
        "flipped_270": (0, -1, 1, -1, 0, 1),
    }
    return tuple(float(v) for v in table[TRANSFORMS[transform]])  # type: ignore[return-value]


def mat_mul(
    m1: tuple[float, float, float, float, float, float],
    m2: tuple[float, float, float, float, float, float],
) -> tuple[float, float, float, float, float, float]:
    """Compose two affine matrices stored as (a,b,c,d,e,f) rows of a 3x3."""
    a1, b1, c1, d1, e1, f1 = m1
    a2, b2, c2, d2, e2, f2 = m2
    return (
        a1 * a2 + b1 * d2,
        a1 * b2 + b1 * e2,
        a1 * c2 + b1 * f2 + c1,
        d1 * a2 + e1 * d2,
        d1 * b2 + e1 * e2,
        d1 * c2 + e1 * f2 + f1,
    )


def calibration_matrix(target: Monitor, stage_w: int, stage_h: int):
    """Matrix placing `target` inside a stage of stage_w x stage_h, honouring rotation.

    A rotated monitor's *logical* size swaps relative to its mode size: mutter reports the
    bounding box in logical pixels, so the rect we scale into must be the logical one.
    """
    lw, lh = target.logical
    place = (
        lw / stage_w,
        0.0,
        target.x / stage_w,
        0.0,
        lh / stage_h,
        target.y / stage_h,
    )
    return mat_mul(place, rotate_matrix(target.transform))


def stage_bounds(monitors: list[Monitor]) -> tuple[int, int]:
    """Bounding box of the logical stage: max extent, not sum of widths."""
    right = max(m.x + m.logical[0] for m in monitors)
    bottom = max(m.y + m.logical[1] for m in monitors)
    return right, bottom


def fmt_matrix(m: tuple[float, float, float, float, float, float], digits: int = 6) -> str:
    return " ".join(f"{v:.{digits}f}".rstrip("0").rstrip(".") if v else "0" for v in m)


# --------------------------------------------------------------------------- layout readers


def read_xrandr() -> list[Monitor]:
    """Layout from `xrandr --query --verbose` (X11 sessions)."""
    out = subprocess.run(
        ["xrandr", "--query", "--verbose"], capture_output=True, text=True, check=True
    ).stdout
    monitors: list[Monitor] = []
    cur: dict | None = None
    for raw in out.splitlines():
        line = raw.rstrip()
        m = re.match(r"^(\S+) connected (?:primary |connected )?"
                     r"(?:(\d+)x(\d+)\+(\-?\d+)\+(\-?\d+))?", line)
        if m and " connected" in line:
            if cur:
                monitors.append(_finish(cur))
            cur = {"name": m.group(1), "x": int(m.group(4) or 0), "y": int(m.group(5) or 0),
                   "width": int(m.group(2) or 0), "height": int(m.group(3) or 0),
                   "scale": 1.0, "transform": 0}
            continue
        if cur is None:
            continue
        s = line.strip()
        if s.startswith("Transform:"):
            cur["transform"] = _transform_from_xrandr_matrix(s.split(":", 1)[1])
        elif "x" in s and "scale" in s:
            mm = re.search(r"(\d+)x(\d+)\+(\d+)\+(\d+)", s)
            if mm:
                cur["width"], cur["height"] = int(mm.group(1)), int(mm.group(2))
                cur["x"], cur["y"] = int(mm.group(3)), int(mm.group(4))
    if cur:
        monitors.append(_finish(cur))
    return monitors


def _finish(cur: dict) -> Monitor:
    return Monitor(cur["name"], cur["x"], cur["y"], cur["width"], cur["height"],
                   cur.get("scale", 1.0), cur.get("transform", 0))


def _transform_from_xrandr_matrix(text: str) -> int:
    vals = [float(v) for v in re.findall(r"-?[\d.]+", text)]
    if len(vals) != 9:
        return 0
    a, b, _c, d, e, _f = vals[0], vals[1], vals[3], vals[4]
    for idx, (ra, rb, rd, re_) in enumerate(
        [(1, 0, 0, 1), (0, -1, 1, 0), (-1, 0, 0, -1), (0, 1, -1, 0),
         (-1, 0, 0, 1), (0, 1, 1, 0), (1, 0, 0, -1), (0, -1, -1, 0)]
    ):
        if abs(a - ra) < 0.01 and abs(b - rb) < 0.01 and abs(d - rd) < 0.01 and abs(e - re_) < 0.01:
            return idx
    return 0


def read_monitors_xml(path: str) -> list[Monitor]:
    """Layout from GNOME's persisted ~/.config/monitors.xml."""
    import xml.etree.ElementTree as ET

    root = ET.parse(path).getroot()
    monitors: list[Monitor] = []
    for cfg in root.findall("./configuration"):
        for mon in cfg.findall("./monitor"):
            def text(tag: str, default: str = "0") -> str:
                el = mon.find(tag)
                return el.text.strip() if el is not None and el.text else default

            name = f"{text('connector', '?')}"
            scale = float(text("scale", "1"))
            monitors.append(
                Monitor(
                    name=name,
                    x=int(text("x")),
                    y=int(text("y")),
                    width=int(text("width")),
                    height=int(text("height")),
                    scale=scale,
                    transform=TRANSFORMS.index(text("transform", "normal"))
                    if text("transform", "normal") in TRANSFORMS
                    else 0,
                )
            )
        if monitors:
            break
    return monitors


def read_mutter() -> list[Monitor]:
    """Layout from the running Mutter DisplayConfig API (Wayland and Xorg both expose it).

    GetCurrentState returns (serial, monitors, logical_monitors, props):
      monitors[i]         = (monitorspec, modes, props);  monitorspec = (connector, vendor, product, serial)
      logical_monitors[i] = (x, y, scale, transform, primary, [monitorspec], props)
    The stage rectangle lives in logical_monitors; the mode size (width/height) lives in the
    monitor's current mode. They are joined on the monitorspec.
    """
    from gi.repository import Gio  # noqa: PLC0415 - display stack only needed on the live path

    bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)
    res = bus.call_sync(
        "org.gnome.Mutter.DisplayConfig",
        "/org/gnome/Mutter/DisplayConfig",
        "org.gnome.Mutter.DisplayConfig",
        "GetCurrentState",
        None,
        None,
        Gio.DBusCallFlags.NONE,
        2000,
        None,
    )
    _serial, monitors, logical_monitors, _props = res.unpack()

    # Current mode size per monitorspec, so each logical monitor gets a width/height.
    mode_size: dict[tuple, tuple[int, int]] = {}
    for mon in monitors:
        spec = tuple(mon[0])
        for mode in mon[1]:
            mprops = mode[-1] if mode and isinstance(mode[-1], dict) else {}
            if mprops.get("is-current"):
                mode_size[spec] = (int(mode[1]), int(mode[2]))
                break

    out: list[Monitor] = []
    for lm in logical_monitors:
        x, y, scale, transform, _primary, specs, _lprops = lm
        for spec in specs:
            spec = tuple(spec)
            width, height = mode_size.get(spec, (0, 0))
            out.append(
                Monitor(
                    name=spec[0],
                    x=int(x),
                    y=int(y),
                    width=width,
                    height=height,
                    scale=float(scale),
                    transform=int(transform),
                )
            )
    return out


# --------------------------------------------------------------------------- device side


def find_touch_devices(vendor: int, product: int) -> list[str]:
    """event nodes for a USB device id that libinput classifies as touch."""
    import glob
    import os

    nodes: list[str] = []
    for ev in sorted(glob.glob("/sys/class/input/event*")):
        dev = os.path.realpath(os.path.join(ev, "device"))
        uev = os.path.join(dev, "uevent")
        if not os.path.exists(uev):
            continue
        env = {}
        with open(uev, encoding="utf-8", errors="replace") as fh:
            for line in fh:
                if "=" in line:
                    k, _, v = line.strip().partition("=")
                    env[k] = v
        if env.get("PRODUCT") == f"{vendor:x}/{product:x}/0":
            # The touch interface reports the ABS_MT axes; pointer siblings do not.
            caps = os.path.join(dev, "capabilities")
            try:
                with open(os.path.join(caps, "abs"), encoding="ascii") as fh:
                    if int(fh.read().strip(), 16) & (1 << 0x35):  # ABS_MT_POSITION_X
                        nodes.append(os.path.basename(ev))
            except OSError:
                continue
    return nodes


RULE_PATH = "/etc/udev/rules.d/96-msr1-touchscreen.rules"


def render_rule(vendor: int, product: int, matrix: str) -> str:
    return (
        "# Generated by tools/msr1-touchmap. Do not edit: rerun the tool.\n"
        "# Maps the panel's touch coordinates onto its own rectangle in the logical stage,\n"
        "# because the compositor assigns the device to the whole stage. Recomputed from the\n"
        "# live layout; the numbers here are an observation of one layout, not a constant.\n"
        "# ID_USB_INTERFACE_NUM=00 selects the hid-multitouch interface; the sibling pointer\n"
        "# interface (:1.2) must not receive a touch calibration.\n"
        f'SUBSYSTEM=="input", ENV{{ID_USB_VENDOR_ID}}=="{vendor:04x}", '
        f'ENV{{ID_USB_MODEL_ID}}=="{product:04x}", '
        f'ENV{{ID_USB_INTERFACE_NUM}}=="00", '
        f'ENV{libinput_key()}="{matrix}"\n'
    )


def libinput_key() -> str:
    return "{LIBINPUT_CALIBRATION_MATRIX}"


def rebind_hid(vendor: int, product: int) -> list[str]:
    """Force the compositor to re-read the udev property by re-probing the HID interface.

    mutter opens libinput devices once and never re-reads the calibration property, and
    `udevadm trigger` alone does not make it. Unbinding and rebinding the HID driver recreates
    the input device, so the new property is picked up without unplugging the monitor.
    """
    import glob
    import time

    rebound: list[str] = []
    pat = f"/sys/bus/hid/drivers/*{vendor:04x}:{product:04x}.*"
    for dev in sorted(glob.glob(pat)):
        name = dev.rsplit("/", 1)[-1]
        driver = dev.rsplit("/", 2)[-2]
        try:
            with open(f"/sys/bus/hid/drivers/{driver}/unbind", "w", encoding="ascii") as fh:
                fh.write(name + "\n")
            time.sleep(0.4)
            with open(f"/sys/bus/hid/drivers/{driver}/bind", "w", encoding="ascii") as fh:
                fh.write(name + "\n")
            rebound.append(f"{driver}/{name}")
        except OSError as exc:
            print(f"rebind {name} via {driver} failed: {exc}", file=sys.stderr)
    return rebound


# --------------------------------------------------------------------------- entry points


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--vendor", type=lambda v: int(v, 16), default=0x27C0)
    ap.add_argument("--product", type=lambda v: int(v, 16), default=0x0859)
    ap.add_argument("--monitor", help="connector name of the monitor the panel is on")
    ap.add_argument("--layout", help="monitors.xml path (default: auto-detect the session)")
    ap.add_argument("--out", default=RULE_PATH, help="where to write the rule")
    ap.add_argument("--print", action="store_true", help="print the matrix, write nothing")
    ap.add_argument("--apply", action="store_true",
                    help="write the rule, reload udev, and re-probe the HID interface")
    ap.add_argument("--json", action="store_true")
    ap.add_argument("--render", action="store_true",
                    help="print the rendered rule to stdout; write nothing (run as the session user)")
    ap.add_argument("--install", action="store_true",
                    help="read a rendered rule from stdin, install it, reload udev, re-probe the HID (needs root)")
    args = ap.parse_args(argv)

    if args.install:
        return install_rule(sys.stdin.read())

    if args.layout:
        monitors, source = read_monitors_xml(args.layout), args.layout
    else:
        monitors, source = [], "none"
        for reader, label in ((read_mutter, "mutter"), (read_xrandr, "xrandr")):
            try:
                monitors = reader()
                if monitors:
                    source = label
                    break
            except Exception:  # noqa: BLE001 - fall through to the next source
                continue
    if not monitors:
        print("no display layout from mutter, xrandr or --layout; refusing to guess",
              file=sys.stderr)
        return 2

    stage = stage_bounds(monitors)
    target = pick_target(monitors, args.monitor)
    if target is None:
        names = ", ".join(m.name for m in monitors)
        print(f"--monitor {args.monitor!r} not in layout ({names})", file=sys.stderr)
        return 2

    matrix = calibration_matrix(target, *stage)
    text = fmt_matrix(matrix)

    if args.json:
        print(json.dumps({"source": source, "monitor": target.name,
                          "stage": list(stage), "rect": [target.x, target.y, *target.logical],
                          "transform": TRANSFORMS[target.transform], "matrix": text}))
        return 0

    if args.print:
        print(text)
        return 0

    body = render_rule(args.vendor, args.product, text)
    try:
        previous = ""
        try:
            with open(args.out, encoding="utf-8") as fh:
                previous = fh.read()
        except OSError:
            pass
        unchanged = f'"{text}"' in previous
        with open(args.out, "w", encoding="utf-8") as fh:
            fh.write(body)
    except PermissionError:
        print(f"cannot write {args.out} (needs root; or use --out)", file=sys.stderr)
        return 3
    print(f"wrote {args.out}: monitor {target.name} rect "
          f"{target.x},{target.y} {target.logical[0]}x{target.logical[1]} "
          f"in stage {stage[0]}x{stage[1]} transform {TRANSFORMS[target.transform]} -> {text}")

    if not args.apply:
        return 0
    if unchanged:
        print("rule already had this matrix; not re-probing the device")
        return 0
    for cmd in (["udevadm", "control", "--reload-rules"],
                ["udevadm", "trigger", "--subsystem-match=input"]):
        try:
            subprocess.run(cmd, check=True, capture_output=True, text=True, timeout=30)
        except (OSError, subprocess.SubprocessError) as exc:
            print(f"{' '.join(cmd)} failed: {exc}", file=sys.stderr)
    rebound = rebind_hid(args.vendor, args.product)
    print("re-probed HID interfaces: " + (", ".join(rebound) if rebound else "none found"))
    print("mutter reads the property on device open; if the pointer still drifts, the session "
          "has the old device - replug the panel's USB or restart the session.")
    return 0


def pick_target(monitors: list[Monitor], wanted: str | None) -> Monitor | None:
    """The monitor whose EDID belongs to the touchscreen. Explicit name wins; otherwise the
    connector recorded in the config, never 'the first one'."""
    if wanted:
        for m in monitors:
            if m.name == wanted or m.name.startswith(wanted):
                return m
        return None
    try:
        with open("/etc/msr1/touchmap.conf", encoding="utf-8") as fh:
            for line in fh:
                line = line.strip()
                if line.startswith("monitor="):
                    want = line.split("=", 1)[1].strip()
                    for m in monitors:
                        if m.name == want or m.name.startswith(want):
                            return m
    except OSError:
        pass
    return None


if __name__ == "__main__":
    sys.exit(main())
