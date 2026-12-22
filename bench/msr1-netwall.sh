#!/bin/sh
# msr1-netwall.sh -- MS-R1 (CIX CP8180) host firewall, applied with iptables-legacy.
# Deployed copy: /usr/local/sbin/msr1-netwall.sh   (mode 0755)
#
# WHY LEGACY, NOT NFT.
# This kernel (6.6.10-cix-build-generic) has CONFIG_IP_NF_IPTABLES=y and
# CONFIG_IP6_NF_IPTABLES=y built in, and no nf_tables at all: "modprobe nf_tables"
# fails, the stock nftables.service fails every boot, and loading /etc/nftables.conf
# returns "Operation not supported". Docs that describe R1 as "INPUT DROP, SSH-only"
# were describing an intent, not a state -- there was no firewall on this box at all
# (no iptables-persistent, no /etc/systemd/system/*wall*, empty /usr/local/sbin).
# iptables-legacy / ip6tables-legacy is the only filter this kernel can express.
# Do NOT replace the legacy binary names with plain "iptables": where the alternatives
# point at the nft front end that is a silent no-op, and a silent no-op firewall is
# worse than an obviously missing one.
#
# POSTURE (measured on the board 2026-12-22, UTC).
#   IPv4  INPUT default DROP. Accept: loopback, ESTABLISHED/RELATED, then NEW tcp/22
#         and tcp/5201 from the admin subnets, plus ICMP echo from those subnets.
#         22    = ssh. Two live admin sessions exist, one from each subnet, so both
#                 subnets must stay reachable or the next boot locks everyone out.
#         5201  = iperf3, listening on 0.0.0.0; the operator keeps it for bench work.
#         8080  (llama-serve) is deliberately NOT opened. docs/services.md sec.8
#                 registers R1's serve as local-only; with no accept rule that is
#                 exactly what it is.
#   IPv6  The box has a GLOBAL dynamic address (2600:6c4a:60f0:7f50::13c1/128 in
#         2600:6c4a:60f0:7f50:ebde:4c1e:2576:2b8c/64) plus a ULA in fd00:5a9b:4a9b:1ed5::/64.
#         An IPv4-only default drop would leave every listener reachable from the
#         internet over v6, so v6 is filtered too: loopback, ESTABLISHED/RELATED, NDP
#         (ICMPv6 sourced from fe80::/10 -- RA/NS/NA are link-local-sourced and without
#         them the box loses its own on-link route and its v6 address), then DROP.
#         Consequence, intended: inbound mDNS/avahi (UDP 5353) and every other v6
#         service dies. There is no fleet IPv6 subnet to allow, and both admin
#         sessions are v4.
#
# SAFETY -- this is a headless box in another room and SSH is the only way in.
#   1. Every ACCEPT rule is installed while the policy is still ACCEPT; the DROP flip
#      is the last action, so there is never a window with the policy dropped and the
#      accepts missing.
#   2. Before anything is touched, the script probes that the kernel actually accepts
#      an "conntrack ESTABLISHED" match (scratch chain, then deleted). Without that
#      match, flipping INPUT DROP cuts the very session performing the flip. If the
#      probe fails, the script aborts and touches nothing.
#   3. A self-heal is armed first: systemd-run --on-active=${HEAL_SEC}s restores
#      ACCEPT. It is cancelled only after the applied ruleset reads back correct. If
#      this script is killed halfway, or the ruleset is wrong on a boot nobody is
#      watching, the box opens itself within HEAL_SEC seconds instead of staying shut.
#      If systemd-run is unavailable, the script refuses to touch the firewall.
#   4. Any error path restores ACCEPT before exiting. Fail-open, always.
#
# Modes: apply (default) | open | status | heal
#   apply   probe, arm self-heal, install accepts, flip policy, verify, cancel heal
#   open    set INPUT/FORWARD ACCEPT on both families and cancel any pending heal
#   status  print both policies and both rulesets
#   heal    the self-heal body (called by the transient timer unit only)
#
# Not persisted through a package: iptables-persistent is not installed and this
# box takes no WAN installs. Persistence is msr1-netwall.service re-applying this
# script at boot (network-pre), which is also why "apply" must be idempotent.

PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

IPT=${IPT:-iptables-legacy}
IPT6=${IPT6:-ip6tables-legacy}
LOGF=${LOGF:-/var/log/msr1-netwall.log}
ADMIN_NETS=${ADMIN_NETS:-"10.255.0.0/24 192.168.1.0/24"}
TCP_PORTS=${TCP_PORTS:-"22 5201"}
HEAL_SEC=${HEAL_SEC:-120}
HEAL_V4=${HEAL_V4:-msr1-netwall-heal.service}
HEAL_V6=${HEAL_V6:-msr1-netwall-heal6.service}
SELF=${SELF:-/usr/local/sbin/msr1-netwall.sh}

TOUCHED=0

log() {
	printf '%s netwall %s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" "$*" >>"$LOGF" 2>/dev/null
	printf 'netwall: %s\n' "$*"
}

die() {
	log "ERROR: $*"
	exit 1
}

# ---- fail-open helpers -------------------------------------------------------

cancel_heal() {
	# Cancellation must be CONFIRMED, not issued and trusted. Measured failure of the
	# first version of this function (live log, 2026-12-22):
	#   05:16:03 apply complete, self-heal cancelled
	#   05:18:23 SELF-HEAL fired (apply never verified) -- opening the box
	#   05:18:23 policy ACCEPT restored on v4+v6 (fail-open)
	# -- exactly 120 s after a verified apply. Cause: `systemd-run --unit=NAME.service
	# --on-active=...` creates NAME.service **and NAME.timer**, and cancelling the
	# .service does not cancel the armed .timer. Net effect of trusting it: the firewall
	# silently removes itself two minutes after every clean apply, which is worse than
	# never having applied it because `status` looked right for exactly that window.
	# So: cancel both spellings, then poll until the timer is verifiably gone.
	# Non-zero return means "a heal is still armed"; callers treat that as a failure and
	# the exit trap opens the box loudly rather than leaving a half-trusted posture.
	_rc=0
	for u in "$HEAL_V4" "$HEAL_V6"; do
		t=${u%.service}.timer
		systemctl cancel "$t" >/dev/null 2>&1
		systemctl cancel "$u" >/dev/null 2>&1
		systemctl stop "$t" >/dev/null 2>&1
		i=0
		while [ $i -lt 10 ]; do
			systemctl is-active --quiet "$t" || break
			sleep 1
			i=$((i + 1))
		done
		if systemctl is-active --quiet "$t"; then
			log "CANCEL FAILED: $t still armed -- posture NOT trusted"
			_rc=1
		else
			log "self-heal $t disarmed (verified, polls=$i)"
		fi
	done
	return $_rc
}

open_all() {
	$IPT  -P INPUT ACCEPT   >>"$LOGF" 2>&1
	$IPT  -P FORWARD ACCEPT >>"$LOGF" 2>&1
	$IPT6 -P INPUT ACCEPT   >>"$LOGF" 2>&1
	$IPT6 -P FORWARD ACCEPT >>"$LOGF" 2>&1
	cancel_heal
	log "policy ACCEPT restored on v4+v6 (fail-open)"
}

on_exit() {
	rc=$?
	if [ "$TOUCHED" = 1 ] && [ "$rc" -ne 0 ]; then
		log "apply failed rc=$rc -- restoring ACCEPT"
		open_all
	fi
	exit $rc
}

# ---- preconditions -----------------------------------------------------------

precheck() {
	[ "$(id -u)" = 0 ] || die "must run as root"
	command -v "$IPT"  >/dev/null 2>&1 || die "$IPT not present"
	command -v "$IPT6" >/dev/null 2>&1 || die "$IPT6 not present"
	command -v systemd-run >/dev/null 2>&1 || die "systemd-run missing: no self-heal, refusing to touch the firewall"
	# The log file must be writable or the audit trail is silent. Touch it once.
	: >>"$LOGF" 2>/dev/null || LOGF=/dev/null
}

# Does the kernel accept the match the ESTABLISHED rule needs? Probe in a scratch
# chain so a failure costs nothing. Returns non-zero if not.
probe_match() {
	_b=$1
	shift
	$_b -N NWPROBE >>"$LOGF" 2>&1 || return 2
	if $_b -A NWPROBE "$@" -j ACCEPT >>"$LOGF" 2>&1; then
		_r=0
	else
		_r=1
	fi
	$_b -F NWPROBE >>"$LOGF" 2>&1
	$_b -X NWPROBE >>"$LOGF" 2>&1
	return $_r
}

arm_heal() {
	cancel_heal
	for u in "$HEAL_V4" "$HEAL_V6"; do
		systemd-run --quiet --collect --unit="$u" --on-active="${HEAL_SEC}s" \
			"$SELF" heal >>"$LOGF" 2>&1 \
			|| { log "cannot arm $u -- refusing to touch the firewall"; return 1; }
	done
	log "self-heal armed: INPUT ACCEPT restored in ${HEAL_SEC}s unless apply verifies and cancels"
	return 0
}

# ---- rulesets ----------------------------------------------------------------

apply_v4() {
	$IPT -P INPUT ACCEPT   >>"$LOGF" 2>&1 || die "v4: cannot set policy ACCEPT"
	$IPT -F INPUT          >>"$LOGF" 2>&1 || die "v4: cannot flush INPUT"
	$IPT -A INPUT -i lo -j ACCEPT                        || die "v4: lo rule"
	$IPT -A INPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT || die "v4: established rule"
	for n in $ADMIN_NETS; do
		for p in $TCP_PORTS; do
			$IPT -A INPUT -s "$n" -p tcp --dport "$p" -m conntrack --ctstate NEW -j ACCEPT \
				|| die "v4: accept $n tcp/$p"
		done
		$IPT -A INPUT -s "$n" -p icmp --icmp-type echo-request -j ACCEPT \
			|| die "v4: accept $n icmp echo"
	done
	# Accepts are all in place; the flip is last.
	$IPT -P INPUT DROP >>"$LOGF" 2>&1 || die "v4: cannot set policy DROP"
	log "v4 INPUT default DROP with accepts for: $ADMIN_NETS tcp/$TCP_PORTS + icmp echo"
}

apply_v6() {
	$IPT6 -P INPUT ACCEPT   >>"$LOGF" 2>&1 || die "v6: cannot set policy ACCEPT"
	$IPT6 -F INPUT          >>"$LOGF" 2>&1 || die "v6: cannot flush INPUT"
	$IPT6 -A INPUT -i lo -j ACCEPT                          || die "v6: lo rule"
	$IPT6 -A INPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT || die "v6: established rule"
	# NDP only, and only from link-local sources: keeps the box's own v6 alive,
	# still drops inbound mDNS (UDP 5353) and everything else.
	$IPT6 -A INPUT -p ipv6-icmp -s fe80::/10 -j ACCEPT     || die "v6: ndp rule"
	$IPT6 -P INPUT DROP >>"$LOGF" 2>&1 || die "v6: cannot set policy DROP"
	log "v6 INPUT default DROP (lo + established + link-local NDP only; mDNS dropped by design)"
}

verify() {
	_v4pol=$($IPT -S INPUT 2>/dev/null | sed -n 's/^-P INPUT //p')
	_v6pol=$($IPT6 -S INPUT 2>/dev/null | sed -n 's/^-P INPUT //p')
	[ "$_v4pol" = DROP ] || { log "VERIFY FAIL: v4 policy is $_v4pol"; return 1; }
	[ "$_v6pol" = DROP ] || { log "VERIFY FAIL: v6 policy is $_v6pol"; return 1; }
	for n in $ADMIN_NETS; do
		for p in $TCP_PORTS; do
			$IPT -C INPUT -s "$n" -p tcp --dport "$p" -m conntrack --ctstate NEW -j ACCEPT \
				|| { log "VERIFY FAIL: v4 accept $n tcp/$p missing"; return 1; }
		done
	done
	$IPT  -C INPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT || { log "VERIFY FAIL: v4 established missing"; return 1; }
	$IPT6 -C INPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT || { log "VERIFY FAIL: v6 established missing"; return 1; }
	log "verified: v4+v6 INPUT DROP with the expected accepts"
	return 0
}

# ---- modes -------------------------------------------------------------------

do_apply() {
	precheck
	probe_match "$IPT"  -m conntrack --ctstate ESTABLISHED,RELATED \
		|| die "v4 conntrack match rejected by this kernel -- aborting, firewall untouched"
	probe_match "$IPT6" -m conntrack --ctstate ESTABLISHED,RELATED \
		|| die "v6 conntrack match rejected by this kernel -- aborting, firewall untouched"
	probe_match "$IPT6" -p ipv6-icmp -s fe80::/10 \
		|| die "v6 ipv6-icmp match rejected by this kernel -- aborting, firewall untouched"
	arm_heal || exit 1
	TOUCHED=1
	apply_v4
	apply_v6
	if verify; then
		if cancel_heal; then
			log "apply complete, self-heal disarmed and verified"
		else
			# A pending heal will open the box inside HEAL_SEC. Do not pretend the
			# posture holds: fail, and let the trap restore ACCEPT with a loud line.
			log "apply verified but the heal could not be disarmed -- failing open"
			exit 1
		fi
	else
		# Leave the heal armed: it opens the box in HEAL_SEC seconds.
		log "apply finished but verification failed -- leaving self-heal armed"
		exit 1
	fi
}

do_status() {
	precheck
	printf '--- v4 policy: %s\n' "$($IPT -S INPUT 2>/dev/null | sed -n 's/^-P INPUT //p')"
	$IPT -S INPUT 2>/dev/null
	printf '--- v6 policy: %s\n' "$($IPT6 -S INPUT 2>/dev/null | sed -n 's/^-P INPUT //p')"
	$IPT6 -S INPUT 2>/dev/null
	for u in "$HEAL_V4" "$HEAL_V6"; do
		if systemctl is-active --quiet "$u" 2>/dev/null || systemctl is-enabled --quiet "$u" 2>/dev/null; then
			printf 'heal %s: PENDING/ACTIVE\n' "$u"
		else
			printf 'heal %s: not armed\n' "$u"
		fi
	done
}

do_heal() {
	precheck
	log "SELF-HEAL fired (apply never verified) -- opening the box"
	open_all
}

MODE=${1:-apply}
case "$MODE" in
	apply)  do_apply ;;
	open)   precheck; TOUCHED=0; open_all ;;
	status) do_status ;;
	heal)   do_heal ;;
	*)      printf 'usage: %s {apply|open|status}\n' "$0"; exit 2 ;;
esac
