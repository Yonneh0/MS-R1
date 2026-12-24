#!/usr/bin/env python3
"""Re-apply the touch calibration whenever the display layout changes.

The matrix is a function of the layout, so something has to notice the layout changing. Mutter
emits MonitorChanged on the session bus when a monitor is connected, disconnected, moved or
rotated; this subscribes, debounces, and runs the privileged apply step.

Run as a user service (it needs the session bus). The write to /etc/udev/rules.d and the HID
rebind need root, so they go through one narrow sudoers command installed by install.sh.
"""

from __future__ import annotations

import os
import subprocess
import sys
import time

APPLY_CMD = ["sudo", "-n", "/usr/msr1/touchmap/apply"]
DEBOUNCE_S = 2.0

IFACE = "org.gnome.Mutter.DisplayConfig"
PATH = "/org/gnome/Mutter/DisplayConfig"


def apply_once(reason: str) -> int:
    argv = list(APPLY_CMD)
    mon = os.environ.get("MSR1_TOUCH_MONITOR")
    if mon:
        argv += ["--monitor", mon]
    print(f"[{time.strftime('%H:%M:%S')}] {reason}: applying", flush=True)
    try:
        out = subprocess.run(argv, capture_output=True, text=True, timeout=30)
    except (OSError, subprocess.TimeoutExpired) as exc:
        print(f"apply failed: {exc}", flush=True)
        return 1
    for line in (out.stdout + out.stderr).splitlines():
        print("   ", line, flush=True)
    return out.returncode


def watch() -> int:
    from gi.repository import Gio, GLib  # noqa: PLC0415 - session bus only

    bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)
    pending = {"last": 0.0, "id": None}
    loop = GLib.MainLoop()

    def flush(_data=None):
        pending["id"] = None
        apply_once("layout changed")
        return False

    def on_change(conn, sender, obj, iface, signal, params, _data):
        # Mutter fires several signals in quick succession for one physical change.
        pending["last"] = time.monotonic()
        if pending["id"] is None:
            pending["id"] = GLib.timeout_add(int(DEBOUNCE_S * 1000), flush)

    bus.signal_subscribe(None, IFACE, "MonitorChanged", PATH, None,
                         Gio.DBusSignalFlags.NONE, on_change, None)
    # Start from the current truth rather than whatever the last boot recorded.
    if apply_once("session start") != 0:
        print("initial apply failed; still watching for changes", flush=True)
    try:
        loop.run()
    except KeyboardInterrupt:
        pass
    return 0


if __name__ == "__main__":
    sys.exit(watch() if "--once" not in sys.argv else apply_once("oneshot"))
