#!/bin/sh
# msr1-lockdown.sh -- pillar-1 lockdown pass on R1: disable vendor surfaces that have no
# fleet function, stop unattended mutation of the system, and remove the empty-password
# allowance. Idempotent, backs up everything it touches, and READS BACK every change.
#
# Run:  ssh root@10.255.0.2 sh /usr/local/sbin/msr1-lockdown.sh
# Deliberately NOT done by this script (needs a human decision, see PROPOSED at the end):
#   - PasswordAuthentication no  (a live yonneh session exists; do not cut the operator off)
#   - iperf3.service             (port 5201 is open to both admin subnets for benching)
#   - cix_resume / cix_resume_prepare (vendor S2RAM path; not read yet, and we never suspend)
# Never touched by design: ssh.service itself, msr1-netwall, getty units, NetworkManager,
# the llama serve lane, anything under /opt/cix*.
set -u
BK=/root/backups/20261222-lockdown
mkdir -p "$BK"
log() { echo "lockdown: $*"; }

dis() { # disable --now with the prior state recorded
	for u in "$@"; do
		before="$(systemctl is-enabled "$u" 2>&1)"
		state="$(systemctl is-active "$u" 2>&1)"
		systemctl disable --now "$u" >/dev/null 2>&1
		after="$(systemctl is-enabled "$u" 2>&1)"
		log "unit $u: was $before/$state -> now $after"
	done
}

log "backup dir: $BK"

# 1. No unattended package mutation. Standing doctrine is "no apt upgrade"; the timers
#    disagreed (measured 2026-12-22 06:22 UTC: apt-daily-upgrade.timer enabled).
dis apt-daily-upgrade.timer apt-daily.timer packagekit.timer

# 2. Vendor daemons with no function on this box. ModemManager: no modem present (only
#    hci0 for BT, which is a different device class). cix-audio-switch: enabled but has
#    NO ExecStart at all, so it has failed every boot since the re-image.
dis ModemManager cix-audio-switch

# 3. mDNS. Answers both admin subnets on v4 (the v6 path is already DROPped by netwall).
#    Where-looked for dependents: C:\Projects\docs\*.md for '.local|avahi|mDNS',
#    query = Select-String, date 2026-12-22, scope = the fleet docs -> ZERO hits, so no
#    fleet name-resolution depends on it. Socket disabled too or it just respawns.
dis avahi-daemon avahi-daemon.socket

# 4. nftables.service is enabled and fails every boot: nf_tables is not in this kernel
#    (modprobe nf_tables fails; CONFIG_IP_NF_IPTABLES=y is the only realisable filter).
#    Leaving it enabled writes a failure into every boot log and hides the one that matters.
dis nftables

# 5. Empty-password allowance. `auth [success=1 default=ignore] pam_unix.so nullok` means
#    an account with an empty password authenticates. Root is locked (L) and yonneh has a
#    password (P), so removing it cannot lock anyone out -- it only closes the future hole.
if [ -f /etc/pam.d/common-auth ] && ! [ -f "$BK/common-auth.orig" ]; then
	cp -a /etc/pam.d/common-auth "$BK/common-auth.orig"
	n=$(grep -c nullok /etc/pam.d/common-auth)
	if [ "$n" = 1 ]; then
		sed -i -e s/nullok// /etc/pam.d/common-auth
		log "pam: removed nullok (occurrences before=$n)"
	else
		log "pam: EXPECTED one nullok, found $n -- NOT editing, manual review"
	fi
fi

log "--- read-back ---"
for u in apt-daily-upgrade.timer apt-daily.timer packagekit.timer ModemManager cix-audio-switch avahi-daemon avahi-daemon.socket nftables; do
	printf '  %-28s enabled=%s active=%s\n' "$u" "$(systemctl is-enabled "$u" 2>&1)" "$(systemctl is-active "$u" 2>&1)"
done
printf '  %-28s %s\n' "pam_unix line" "$(grep pam_unix.so /etc/pam.d/common-auth | head -1)"
printf '  %-28s %s\n' "auth posture" "$(sshd -T 2>/dev/null | grep -E 'passwordauthentication|permitrootlogin' | tr '\n' ' ')"
printf '  %-28s %s\n' "ssh still serving" "$(systemctl is-active ssh)"
printf '  %-28s %s\n' "firewall policy" "$(iptables-legacy -S INPUT | grep -m1 '^-P')"

echo "PROPOSED (not applied, needs operator):"
echo "  /etc/ssh/sshd_config.d/90-msr1-hardening.conf:"
echo "    PasswordAuthentication no"
echo "    KbdInteractiveAuthentication no"
echo "  Basis: passwordauthentication=yes with a password-bearing login account (yonneh P)"
echo "  reachable from 10.255.0.0/24 and 192.168.1.0/24; root is already key-only (L)."
echo "  Verify with a NEW key session before closing the old one; reload, never restart."
echo "LOCKDOWN-DONE"
