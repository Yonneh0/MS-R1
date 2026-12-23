#!/bin/sh
# Install the touch-layout calibration tool on the board. Run from the repo root copy on the
# target (the repo is the master; the board gets an install, not hand edits).
#
#   sudo ./install.sh            install and enable
#   sudo ./install.sh --print    show the matrix it would write, change nothing
set -eu

LIB=/usr/local/lib/msr1-touchmap
SBIN=/usr/local/sbin/msr1-touchmap-apply
CONF=/etc/msr1/touchmap.conf
RULE=/etc/udev/rules.d/96-msr1-touchscreen.rules
SVC=/etc/xdg/autostart/msr1-touchmap.desktop

here=$(cd "$(dirname "$0")" && pwd)

if [ "${1:-}" = "--print" ]; then
	python3 "$here/touchmap.py" --print || true
	exit 0
fi

[ "$(id -u)" -eq 0 ] || { echo "run as root (writes $RULE and $SBIN)"; exit 1; }

install -d -m 0755 "$LIB" /etc/msr1
install -m 0644 "$here/touchmap.py" "$LIB/touchmap.py"
install -m 0644 "$here/watch.py" "$LIB/watch.py"

# One narrow privileged entry: recompute + write the rule + re-probe the device.
cat > "$SBIN" <<'EOF'
#!/bin/sh
exec python3 /usr/local/lib/msr1-touchmap/touchmap.py --apply "$@"
EOF
chmod 0755 "$SBIN"

# A user service cannot write /etc/udev/rules.d, so it calls that one command through sudo.
if [ ! -f /etc/sudoers.d/msr1-touchmap ]; then
	printf 'ALL ALL=(root) NOPASSWD: %s\n' "$SBIN" > /etc/sudoers.d/msr1-touchmap
	chmod 0440 /etc/sudoers.d/msr1-touchmap
	visudo -cf /etc/sudoers.d/msr1-touchmap
fi

# Which connector the panel is on is a fact about the desk, not about the code. Do not guess it:
# leaving it unset makes the tool refuse to write a rule rather than map touch onto a random
# output. List the live names with:  python3 $LIB/touchmap.py --json --monitor __nope__
if [ ! -f "$CONF" ]; then
	cat > "$CONF" <<EOF
# Which output the touchscreen is built into. Required: the tool refuses to write a rule
# until this names a connector that exists in the live layout.
# Current names: run  python3 $LIB/touchmap.py --monitor __list__   (the error lists them)
monitor=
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
Exec=/usr/bin/env sudo -n $SBIN
Terminal=false
X-GNOME-Autostart-enabled=true
EOF

python3 "$here/touchmap.py" --out /tmp/msr1-touch-preview.rules || true
echo "--- preview (not yet applied) ---"
cat /tmp/msr1-touch-preview.rules 2>/dev/null || true
echo "installed. Apply now with:  sudo $SBIN"
echo "watcher starts at next login ($SVC); test it with: python3 $LIB/watch.py --once"
