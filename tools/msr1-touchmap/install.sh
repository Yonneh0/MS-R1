#!/bin/sh
# Install the touch-layout calibration tool on the board. Run from the repo root copy on the
# target (the repo is the master; the board gets an install, not hand edits).
#
#   sudo ./install.sh            install and enable
#   sudo ./install.sh --print    show the matrix it would write, change nothing
set -eu

LIB=/usr/msr1/touchmap
SBIN=/usr/msr1/touchmap/apply
CONF=/etc/msr1/touchmap.conf
RULE=/etc/udev/rules.d/96-msr1-touchscreen.rules
SVC=/etc/xdg/autostart/msr1-touchmap.desktop

here=$(cd "$(dirname "$0")" && pwd)

if [ "${1:-}" = "--print" ]; then
	# --print reads the live layout (Mutter session bus): as root there is no bus to read,
	# and swallowing that failure would show nothing while exiting 0. Run as the session user.
	if [ "$(id -u)" -eq 0 ]; then
		echo "--print must run as the session user (it reads the Mutter display layout); rerun without sudo" >&2
		exit 1
	fi
	python3 "$here/touchmap.py" --print
	exit $?
fi

[ "$(id -u)" -eq 0 ] || { echo "run as root (writes $RULE and $SBIN)"; exit 1; }

install -d -m 0755 "$LIB" /etc/msr1
install -m 0644 "$here/touchmap.py" "$LIB/touchmap.py"
install -m 0644 "$here/watch.py" "$LIB/watch.py"

# One narrow privileged entry: recompute + write the rule + re-probe the device.
cat > "$SBIN" <<'EOF'
#!/bin/sh
# Privileged half of msr1-touchmap. The watcher renders the rule as the session user and pipes
# it here on stdin (--install validates + writes + reloads udev + re-probes the HID). Run from
# a tty it recomputes from the live layout instead (--apply; needs a readable session layout).
if [ -t 0 ]; then exec python3 /usr/msr1/touchmap/touchmap.py --apply "$@"; fi
exec python3 /usr/msr1/touchmap/touchmap.py --install "$@"
EOF
chmod 0755 "$SBIN"

# A user service cannot write /etc/udev/rules.d, so it calls that one command through sudo.
# Written unconditionally: a stale drop-in from an earlier install must not silently persist.
printf 'ALL ALL=(root) NOPASSWD: %s\n' "$SBIN" > /etc/sudoers.d/msr1-touchmap
chmod 0440 /etc/sudoers.d/msr1-touchmap
visudo -cf /etc/sudoers.d/msr1-touchmap

# Which display the panel is on is a fact about the desk, not about the code. Do not guess it:
# an unset selector makes the tool refuse to write a rule rather than map touch onto a random
# output. Prefer edid= (the EDID vendor string): connector names DP-1/DP-2/DP-3 drift between
# boots on this board (five DRM cards probe in varying order). List live values with:
#   python3 $LIB/touchmap.py --json --monitor __nope__   (the error lists names and EDIDs)
if [ ! -f "$CONF" ]; then
	cat > "$CONF" <<EOF
# Which display the touchscreen is built into. One selector wins:
#   monitor=  connector-name prefix (drifts between boots on this board: DP-1 vs DP-3)
#   edid=     EDID vendor string from the live layout - stable; this panel is XYK.
# The tool refuses to write a rule until a selector resolves; it never maps to a random output.
# List live values:  python3 /usr/msr1/touchmap/touchmap.py --json --monitor __nope__
monitor=
edid=
EOF
	echo "wrote $CONF with monitor= EMPTY on purpose - set it to the panel's connector."
	ls /sys/class/drm/ | grep -E '^(DP|HDMI|eDP)' | sed 's/^/  available: /' || true
fi

# Autostart in the graphical session (needs the session bus for Mutter's MonitorChanged).
mkdir -p /etc/xdg/autostart
cat > "$SVC" <<EOF
[Desktop Entry]
Type=Application
Name=MS-R1 touchscreen layout map
Comment=Recompute touch calibration when the display layout changes
Exec=/usr/bin/env python3 $LIB/watch.py
Terminal=false
X-GNOME-Autostart-enabled=true
EOF

python3 "$here/touchmap.py" --out /tmp/msr1-touch-preview.rules || true
echo "--- preview (not yet applied) ---"
cat /tmp/msr1-touch-preview.rules 2>/dev/null || true
echo "installed. Apply now with:  sudo $SBIN"
echo "watcher starts at next login ($SVC); test it with: python3 $LIB/watch.py --once"
