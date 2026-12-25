#!/usr/bin/env python3
"""Re-apply the touch calibration whenever the display layout changes.

The matrix is a function of the layout, so something has to notice the layout changing. Mutter
emits MonitorChanged on the session bus when a monitor is connected, disconnected, moved,
rescaled or rotated; this subscribes, debounces (trailing), and applies.

Two measured facts shape the design:
  * mutter reads the libinput calibration once, when it opens the device, so every changed
    matrix must be followed by an HID re-probe - touchmap.py --install does that; writing the
    rule alone changes nothing live.
  * a hotplug fires a burst of signals and mutter may still be re-applying the saved layout
    when they stop. After every apply the layout signature is re-read; if it moved again, the
    apply is repeated (bounded), so a matrix is never left computed against a transient stage.

Privilege split: the layout is rendered HERE, as the session user where the Mutter bus lives,
and piped through one narrow sudoers verb (--install) that only validates the rule, writes it,
reloads udev and re-probes the HID interface. Root never needs the session bus or DISPLAY.

Logging goes to syslog (`journalctl -t msr1-touchmap`); an autostart process's stdout reaches
nobody, and this tool's failures must leave a trail.
"""

from __future__ import annotations

import json
import logging
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
if HERE not in sys.path:
    sys.path.insert(0, HERE)

RENDER = [sys.executable, os.path.join(HERE, "touchmap.py"), "--render"]
APPLY_CMD = ["sudo", "-n", "/usr/msr1/touchmap/apply"]
DEBOUNCE_S = 2.0
VERIFY_S = 8.0
MAX_VERIFY = 3

IFACE = "org.gnome.Mutter.DisplayConfig"
PATH = "/org/gnome/Mutter/DisplayConfig"

log = logging.getLogger("msr1-touchmap")


def setup_logging() -> None:
    log.setLevel(logging.INFO)
    try:
        from logging.handlers import SysLogHandler
        handler: logging.Handler = SysLogHandler(address="/dev/log")
    except OSError:
        handler = logging.StreamHandler()
    handler.setFormatter(logging.Formatter("%(name)s: %(message)s"))
    log.addHandler(handler)


def run(argv: list[str], stdin_text: str | None = None, timeout: int = 30,
        echo: bool = True) -> subprocess.CompletedProcess | None:
    try:
        p = subprocess.run(argv, input=stdin_text, capture_output=True, text=True,
                           timeout=timeout)
    except (OSError, subprocess.SubprocessError) as exc:
        log.warning("run %s failed: %s", " ".join(argv), exc)
        return None
    # stdout is payload (a rendered rule) unless it is the privileged step, or something failed.
    if echo or p.returncode != 0:
        for line in p.stdout.splitlines():
            log.info(line)
    for line in p.stderr.splitlines():
        log.info(line)
    if p.returncode != 0:
        log.warning("%s rc=%d", " ".join(argv), p.returncode)
    return p


def layout_signature() -> str | None:
    """Cheap identity of the current layout, read as the session user."""
    try:
        import touchmap
        mons = touchmap.normalize(touchmap.read_mutter())
        return json.dumps(sorted((m.name, m.x, m.y, m.logical[0], m.logical[1], m.transform)
                                 for m in mons))
    except Exception as exc:  # noqa: BLE001 - the session bus may simply not be up yet
        log.info("layout unreadable: %s", exc)
        return None


def watch() -> int:
    from gi.repository import Gio, GLib  # noqa: PLC0415 - session bus only

    bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)
    state = {"debounce": None, "verify": None, "applied": None, "tries": 0}

    def schedule(delay_s: float, fn) -> None:
        # One pending timer per kind: re-scheduling without removing the previous source would
        # leave overlapping passes running (each burning a sudo apply).
        key = "verify" if fn is verify else "debounce"
        if state[key] is not None:
            GLib.source_remove(state[key])
        state[key] = GLib.timeout_add(int(delay_s * 1000), fn)

    def do_apply(reason: str) -> bool:
        target_sig = layout_signature()
        if target_sig is None:
            schedule(VERIFY_S, verify)  # bus not ready; re-check later
            return False
        render = run(RENDER, timeout=20, echo=False)
        if render is None or render.returncode != 0:
            log.warning("%s: render failed; will retry via verify", reason)
            schedule(VERIFY_S, verify)
            return False
        inst = run(APPLY_CMD, stdin_text=render.stdout, timeout=60)
        if inst is not None and inst.returncode == 0:
            state["applied"] = target_sig
        schedule(VERIFY_S, verify)
        return False

    def flush() -> bool:
        state["debounce"] = None
        state["tries"] = 0
        log.info("layout changed event settled; applying")
        return do_apply("event")

    def verify() -> bool:
        state["verify"] = None
        sig = layout_signature()
        if sig is None:
            return False
        if state["applied"] == sig:
            return False
        if state["tries"] >= MAX_VERIFY:
            log.warning("layout moved again after %d verify passes; waiting for the next event",
                        MAX_VERIFY)
            return False
        state["tries"] += 1
        log.info("layout still settling; re-apply pass %d/%d", state["tries"], MAX_VERIFY)
        return do_apply("re-apply")

    def on_change(conn, sender, obj, iface, signal, params, _data) -> None:
        # Mutter fires several signals in quick succession for one physical change:
        # re-arm the trailing debounce on each so we act once, after the layout settles.
        # A pending verify pass is stale the moment the layout moves again - cancel it; the
        # debounced apply replaces it.
        if state["verify"] is not None:
            GLib.source_remove(state["verify"])
            state["verify"] = None
        if state["debounce"] is not None:
            GLib.source_remove(state["debounce"])
            state["debounce"] = None
        state["debounce"] = GLib.timeout_add(int(DEBOUNCE_S * 1000), flush)

    # Measured binding on this board's PyGObject (Debian 12): signal_subscribe exposes
    # (sender, interface, member, object_path, arg0, flags, callback, user_data) - no arg1 slot.
    # The C-signature spelling with arg0=arg1=None raises TypeError "Argument 6 does not allow
    # None as a value" here; this form is ACCEPTED and the callback demonstrably fires
    # (synthetic MonitorChanged via `busctl --user emit` reaches flush()). Do not "fix" it.
    bus.signal_subscribe(None, IFACE, "MonitorChanged", PATH, None,
                         Gio.DBusSignalFlags.NONE, on_change, None)
    # Start from the current truth rather than whatever the last boot recorded.
    do_apply("session start")
    try:
        GLib.MainLoop().run()
    except KeyboardInterrupt:
        pass
    return 0


if __name__ == "__main__":
    setup_logging()
    if "--once" in sys.argv:
        r = run(RENDER, timeout=20)
        if r is not None and r.returncode == 0:
            r = run(APPLY_CMD, stdin_text=r.stdout, timeout=60)
        sys.exit(getattr(r, "returncode", 1) or 0)
    sys.exit(watch())
