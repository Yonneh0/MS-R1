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

Two operating rules learned the hard way on this machine:
  * mutter opens each libinput device once and never re-reads the calibration property, so a
    changed rule only lands after the HID interface is re-probed (rebind_hid). Writing the
    file alone changes nothing live.
  * connector names (DP-1/DP-2/DP-3) drift between boots on this board (five DRM cards probe in
    varying order); the EDID vendor string (this panel: "XYK") does not. Target resolution
    prefers the EDID identity: set `edid=XYK` in /etc/msr1/touchmap.conf.

Privilege split: --render runs as the session user (where the Mutter bus lives) and prints the
rule; --install runs as root, reads that rule on stdin, validates it, installs it, reloads udev
and re-probes the HID interface. Root never needs the session bus.

No display server is imported at module scope, so the maths is testable anywhere.
"""

from __future__ import annotations

import argparse
import glob
import json
import os
import re
import subprocess
import sys
import time
from dataclasses import dataclass, replace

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
    pnp: str = ""       # EDID vendor string ("XYK" for this panel); mutter reader only

    @property
    def logical(self) -> tuple[int, int]:
        """Size the compositor actually maps content into (mode size / scale).

        A 90/270-rotated output occupies the transposed box, and the calibration matrix
        scales the panel's native frame into that box - so the swap belongs here.
        """
        w, h = self.width, self.height
        if self.transform in _ROT90:
            w, h = h, w
        return (int(w / self.scale), int(h / self.scale))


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
_ROT90 = (1, 3, 5, 7)  # transforms whose logical box swaps axes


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


def normalize(monitors: list[Monitor]) -> list[Monitor]:
    """Shift a layout with a negative origin (possible under xrandr/X11) to start at 0,0."""
    dx = min(0, *(m.x for m in monitors))
    dy = min(0, *(m.y for m in monitors))
    if dx == 0 and dy == 0:
        return list(monitors)
    return [replace(m, x=m.x - dx, y=m.y - dy) for m in monitors]


def fmt_matrix(m: tuple[float, float, float, float, float, float], digits: int = 6) -> str:
    return " ".join(f"{v:.{digits}f}".rstrip("0").rstrip(".") if v else "0" for v in m)


# --------------------------------------------------------------------------- layout readers


def read_xrandr() -> list[Monitor]:
    """Layout from `xrandr --query --verbose` (X11 sessions; no EDID identity available)."""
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

            scale = float(text("scale", "1"))
            monitors.append(
                Monitor(
                    name=text("connector", "?"),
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
      monitors[i]         = (monitorspec, modes, props);  monitorspec = (connector, vendor,
                            product, serial) - on this build the vendor/product are the EDID
                            strings ("XYK", "Display", "demoset-1")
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
    pnp_of: dict[tuple, str] = {}
    for mon in monitors:
        spec = tuple(mon[0])
        pnp_of[spec] = str(spec[1]) if len(spec) > 1 else ""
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
                    pnp=pnp_of.get(spec, ""),
                )
            )
    return out


# --------------------------------------------------------------------------- target selection

CONF_PATH = "/etc/msr1/touchmap.conf"
RULE_PATH = "/etc/udev/rules.d/96-msr1-touchscreen.rules"


def read_conf() -> dict[str, str]:
    conf: dict[str, str] = {}
    try:
        with open(CONF_PATH, encoding="utf-8") as fh:
            for line in fh:
                line = line.strip()
                if line and not line.startswith("#") and "=" in line:
                    k, _, v = line.partition("=")
                    conf[k.strip()] = v.strip().strip('"').strip("'")
    except OSError:
        pass
    return conf


def pick_target(monitors: list[Monitor], wanted: str | None = None,
                edid: str | None = None) -> Monitor | None:
    """Resolve the output the panel is built into; None means refuse, never guess.

    The shipped version fell through to `m.name.startswith(want)` with want == "", which is
    True for every connector: an unset config silently mapped touch onto whichever output
    mutter happened to list first. Explicit connector wins; otherwise the EDID vendor string,
    which survives the connector renames this board does between boots.
    """
    if wanted:
        for m in monitors:
            if m.name == wanted or m.name.startswith(wanted):
                return m
        return None
    if edid:
        want = edid.lower()
        for m in monitors:
            if m.pnp.lower() == want:
                return m
        return None
    return None


# --------------------------------------------------------------------------- device side


def find_touch_devices(vendor: int, product: int) -> list[str]:
    """event nodes for a USB device id that has the multi-touch absolute axes."""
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
        prod = env.get("PRODUCT", "").lower()
        # PRODUCT is bus/vendor/product/version with unpadded hex (observed:
        # "3/27c0/859/110"); anchor the ids on separators so a sibling like
        # ".../127c0/8591/..." cannot substring-match.
        if not re.search(rf"(^|/){vendor:x}/{product:x}(/|$)", prod):
            continue
        # The touch interface reports the ABS_MT axes; pointer siblings do not.
        caps = os.path.join(dev, "capabilities", "abs")
        try:
            with open(caps, encoding="ascii") as fh:
                if int(fh.read().strip(), 16) & (1 << 0x35):  # ABS_MT_POSITION_X
                    nodes.append(os.path.basename(ev))
        except OSError:
            continue
    return nodes


def live_property_matches(vendor: int, product: int, matrix: str) -> bool:
    """True only if every attached touch interface already carries this udev property."""
    nodes = find_touch_devices(vendor, product)
    if not nodes:
        return False  # device absent: nothing to claim
    want = f"LIBINPUT_CALIBRATION_MATRIX={matrix}"
    for n in nodes:
        try:
            out = subprocess.run(
                ["udevadm", "info", "-q", "property", "-n", f"/dev/input/{n}"],
                capture_output=True, text=True, timeout=10,
            ).stdout
        except (OSError, subprocess.SubprocessError):
            return False
        if want not in out.splitlines():
            return False
    return True


def render_rule(vendor: int, product: int, matrix: str) -> str:
    return (
        "# Generated by tools/msr1-touchmap. Do not edit: rerun the tool.\n"
        "# Maps the panel's touch coordinates onto its own rectangle in the logical stage,\n"
        "# because the compositor assigns the device to the whole stage. Recomputed from the\n"
        "# live layout; the numbers here are an observation of one layout, not a constant.\n"
        "# ID_USB_INTERFACE_NUM=00 selects the hid-multitouch interface; the sibling pointer\n"
        "# interface must not receive a touch calibration.\n"
        f'SUBSYSTEM=="input", ENV{{ID_USB_VENDOR_ID}}=="{vendor:04x}", '
        f'ENV{{ID_USB_MODEL_ID}}=="{product:04x}", '
        f'ENV{{ID_USB_INTERFACE_NUM}}=="00", '
        f'ENV{{LIBINPUT_CALIBRATION_MATRIX}}="{matrix}"\n'
    )


def validate_rule(body: str, vendor: int, product: int) -> tuple[bool, str, str]:
    """Guard the privileged write: exactly our own single-line rule, nothing else.

    Measured traps encoded here: rules are one-per-line (no backslash continuation), and the
    rule must name both this USB id and interface 00 (the touch interface). Checking those as
    substrings is NOT enough: a crafted stdin could carry a RUN+= action on the same line, pass
    every keyword check, and execute as root via the udevadm trigger this very function runs.
    The final test is therefore byte-equality against the canonical render of the extracted
    matrix - the genuine --render output passes it unchanged, anything else cannot.
    """
    lines = [ln for ln in body.splitlines() if ln.strip()
             and not ln.lstrip().startswith("#")]
    if len(lines) != 1:
        return False, "", f"expected exactly one rule line, got {len(lines)}"
    rule = lines[0]
    if "\\" in rule:
        return False, "", "backslash continuation is not valid in udev rules files"
    if 'SUBSYSTEM=="input"' not in rule or "LIBINPUT_CALIBRATION_MATRIX" not in rule:
        return False, "", "line is not a libinput calibration rule"
    if 'ID_USB_INTERFACE_NUM}=="00"' not in rule:
        return False, "", "rule must select the touch interface (ID_USB_INTERFACE_NUM==00)"
    if f"{vendor:04x}" not in rule or f"{product:04x}" not in rule:
        return False, "", "rule does not name the expected USB ids"
    m = re.search(r'LIBINPUT_CALIBRATION_MATRIX\}="([^"]+)"', rule)
    if not m:
        return False, "", "no quoted matrix found"
    try:
        vals = [float(v) for v in m.group(1).split()]
    except ValueError:
        return False, "", "matrix is not six floats"
    if len(vals) != 6:
        return False, "", f"matrix has {len(vals)} values, expected 6"
    if rule != render_rule(vendor, product, m.group(1)).splitlines()[-1]:
        return False, "", "rule is not the canonical rendered form (stray keys/actions)"
    return True, m.group(1), ""


def hid_instance_names(entries: list[str], vendor: int, product: int) -> list[str]:
    """HID instance directory names for this USB id, case-insensitively.

    Measured trap: sysfs instance names carry UPPERCASE hex (0003:27C0:0859.0004), so the
    lower-case pattern shipped first matched nothing and the re-probe was dead code.
    """
    pat = re.compile(rf"^[0-9a-fA-F]+:{vendor:04X}:{product:04X}\.\d+$")
    return [n for n in entries if pat.match(n)]


def rebind_hid(vendor: int, product: int) -> list[str]:
    """Force the compositor to re-read the udev property by re-probing the HID interfaces.

    mutter opens libinput devices once and never re-reads the calibration property, and
    `udevadm trigger` alone does not reach it. Unbinding and rebinding the HID driver recreates
    the input device, so the new property is picked up without unplugging the monitor.
    """
    rebound: list[str] = []
    for drv_dir in sorted(glob.glob("/sys/bus/hid/drivers/*")):
        driver = os.path.basename(drv_dir)
        try:
            entries = os.listdir(drv_dir)
        except OSError:
            continue
        for name in hid_instance_names(entries, vendor, product):
            try:
                with open(os.path.join(drv_dir, "unbind"), "w", encoding="ascii") as fh:
                    fh.write(name + "\n")
                time.sleep(0.4)
                with open(os.path.join(drv_dir, "bind"), "w", encoding="ascii") as fh:
                    fh.write(name + "\n")
                rebound.append(f"{driver}/{name}")
            except OSError as exc:
                print(f"rebind {name} via {driver} failed: {exc}", file=sys.stderr)
    return rebound


# --------------------------------------------------------------------------- privileged install


def do_install(body: str, vendor: int, product: int, out: str = RULE_PATH) -> int:
    ok, matrix, why = validate_rule(body, vendor, product)
    if not ok:
        print(f"install refused: {why}", file=sys.stderr)
        return 4
    try:
        with open(out, encoding="utf-8") as fh:
            previous = fh.read()
    except OSError:
        previous = ""
    if previous.strip() == body.strip() and live_property_matches(vendor, product, matrix):
        print(f"rule current (matrix {matrix}); device already carries it - nothing to do")
        return 0
    tmp = f"{out}.tmp"
    try:
        with open(tmp, "w", encoding="utf-8") as fh:
            fh.write(body)
        os.replace(tmp, out)
    except OSError as exc:
        print(f"cannot write {out}: {exc}", file=sys.stderr)
        return 3
    print(f"wrote {out}: matrix {matrix}")
    for cmd in (["udevadm", "control", "--reload-rules"],
                ["udevadm", "trigger", "--subsystem-match=input"]):
        try:
            subprocess.run(cmd, check=True, capture_output=True, text=True, timeout=30)
        except (OSError, subprocess.SubprocessError) as exc:
            print(f"{' '.join(cmd)} failed: {exc}", file=sys.stderr)
    rebound = rebind_hid(vendor, product)
    print("re-probed HID interfaces: " + (", ".join(rebound) if rebound else "none"))
    time.sleep(1.0)
    if live_property_matches(vendor, product, matrix):
        print("live read-back: touch device now carries the new matrix")
        return 0
    if find_touch_devices(vendor, product):
        print("FAILED: touch device present but its udev property does not match; "
              "mutter keeps the old calibration", file=sys.stderr)
        return 5
    print("touch device not attached; the rule will take effect at the next plug-in")
    return 0


# --------------------------------------------------------------------------- entry points


def load_layout(args: argparse.Namespace) -> tuple[list[Monitor], str]:
    if args.state:
        with open(args.state, encoding="utf-8") as fh:
            monitors = []
            for i, m in enumerate(json.load(fh)):
                try:
                    mon = Monitor(**m)
                    if mon.scale <= 0 or not (0 <= mon.transform < len(TRANSFORMS)):
                        raise ValueError("scale must be > 0 and transform a known TRANSFORMS index")
                    monitors.append(mon)
                except (TypeError, ValueError) as exc:
                    print(f"--state entry {i} is not a valid Monitor: {exc}", file=sys.stderr)
                    return [], args.state
        return normalize(monitors), args.state
    if args.layout:
        return normalize(read_monitors_xml(args.layout)), args.layout
    for reader, label in ((read_mutter, "mutter"), (read_xrandr, "xrandr")):
        try:
            monitors = reader()
            if monitors:
                return normalize(monitors), label
        except Exception:  # noqa: BLE001 - fall through to the next source
            continue
    return [], "none"


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--vendor", type=lambda v: int(v, 16), default=0x27C0)
    ap.add_argument("--product", type=lambda v: int(v, 16), default=0x0859)
    ap.add_argument("--monitor", help="connector name of the monitor the panel is on")
    ap.add_argument("--edid", help='EDID vendor string of the panel\'s monitor (this panel: XYK)')
    ap.add_argument("--layout", help="monitors.xml path (default: auto-detect the session)")
    ap.add_argument("--state", help="test hook: JSON list of Monitor fields, instead of the live layout")
    ap.add_argument("--out", default=RULE_PATH, help="where to write the rule (preview mode)")
    ap.add_argument("--print", action="store_true", help="print the matrix, write nothing")
    ap.add_argument("--render", action="store_true",
                    help="print the full rule to stdout, write nothing (run as the session user)")
    ap.add_argument("--install", action="store_true",
                    help="read a rendered rule from stdin, install it, reload udev, re-probe the "
                         "HID (needs root)")
    ap.add_argument("--apply", action="store_true",
                    help="read the live layout, write the rule, reload udev, re-probe the HID "
                         "(needs root AND a session layout readable by root)")
    ap.add_argument("--json", action="store_true")
    args = ap.parse_args(argv)

    if args.install:
        return do_install(sys.stdin.read(), args.vendor, args.product, args.out)

    monitors, source = load_layout(args)
    if not monitors:
        print("no display layout from mutter, xrandr, --state or --layout; refusing to guess",
              file=sys.stderr)
        return 2

    conf = read_conf()
    wanted = args.monitor or conf.get("monitor") or None
    edid = args.edid or conf.get("edid") or None
    target = pick_target(monitors, wanted, edid)
    if target is None:
        names = ", ".join(f"{m.name}{'/' + m.pnp if m.pnp else ''}" for m in monitors)
        print(f"layout has ({names}); set monitor= or edid= in {CONF_PATH} "
              f"(or pass --monitor/--edid); refusing to map touch onto an arbitrary output",
              file=sys.stderr)
        return 2

    stage = stage_bounds(monitors)
    matrix = calibration_matrix(target, *stage)
    text = fmt_matrix(matrix)

    if args.json:
        print(json.dumps({"source": source, "monitor": target.name, "pnp": target.pnp,
                          "stage": list(stage), "rect": [target.x, target.y, *target.logical],
                          "transform": TRANSFORMS[target.transform], "matrix": text}))
        return 0

    body = render_rule(args.vendor, args.product, text)

    if args.print:
        print(text)
        return 0
    if args.render:
        sys.stdout.write(body)
        return 0
    if args.apply:
        return do_install(body, args.vendor, args.product, args.out)

    try:
        with open(args.out, "w", encoding="utf-8") as fh:
            fh.write(body)
    except PermissionError:
        print(f"cannot write {args.out} (needs root; or use --out /tmp/...)", file=sys.stderr)
        return 3
    print(f"preview written to {args.out}: monitor {target.name}{('/' + target.pnp) if target.pnp else ''} "
          f"rect {target.x},{target.y} {target.logical[0]}x{target.logical[1]} "
          f"in stage {stage[0]}x{stage[1]} transform {TRANSFORMS[target.transform]} -> {text}")
    print("this step wrote NO live rule; use --install (via stdin) or --apply to land it")
    return 0


if __name__ == "__main__":
    sys.exit(main())
