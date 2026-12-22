#!/bin/bash
# MS-R1 display: put the DP combo-PHYs into PHY_MODE_DP, then re-init the DPUs
# so the DPTX probes while the PHY already reports DP mode.
#
# Why the rebind is required: trilin_dp_replay_deferred_hotplug()
# (trilin_dptx.c:2828, called from :3339) latches dp->force_hpd = connected only
# if phy_get_mode() == PHY_MODE_DP at probe time. trilin_dpsub probes during
# module load, before any of this can run, so without a rebind the connector
# stays disconnected. With the rebind, DP2 comes up connected with its EDID
# (measured: 256-byte EDID, 15 modes, 1920x1080 first) and DP1 trains
# ("main link training done! rate:270000 lanes:4").
#
# Why force_hpd is needed at all: for the USB-C sockets HPD is not a wire.
# trilin_dp_typec_dp_hpd_status() (:2782) reads phy_get_status(), but
# cix_dp_phy_ops (phy-cix-usbdp.c:1335) has no .get_status, so the call returns
# -EOPNOTSUPP and the value is ANDed with PHY_STATUS_HPD_HIGH (BIT(0)) as a
# bitmask. The only writer of real status is usbdp_set_dpphy_status() (:842),
# reachable only from the typec-mux .set at :889 with typec_displayport_data.
#
# target: substring of the DPTX consumer device name.
#   14064000.dp = DP1 (DPU 14010000)   140d4000.dp = DP2 (DPU 14080000)
#   141b4000.dp = DP3 = the HDMI socket (DPU 14160000)
# DP0 is eDP (dp@14140000, "edp-panel", no combo PHY) and needs nothing here.
# Forcing DP mode on a combo PHY also gives that socket's USB3 to the display.
set -u

TARGET="${MSR1_DP_TARGET:-140}"
DPUS="${MSR1_DPUS:-14010000.disp-controller 14080000.disp-controller}"
DRV=/sys/bus/platform/drivers/linlondp

rmmod msr1_dpforce 2>/dev/null
sleep 1
if ! modprobe msr1_dpforce target="$TARGET" power=1; then
	echo "msr1-dp-setup: modprobe msr1_dpforce target=$TARGET failed" >&2
	exit 1
fi

for d in $DPUS; do
	[ -e "$DRV/$d" ] || continue
	echo "$d" > "$DRV/unbind" || continue
	sleep 1
	echo "$d" > "$DRV/bind" || continue
	sleep 3
done

for c in /sys/class/drm/card[0-9]-[A-Za-z]*; do
	case "$c" in *Writeback*) continue ;; esac
	printf '%s status=%s enabled=%s edid=%s modes=%s\n' \
		"$(basename "$c")" "$(cat "$c/status" 2>/dev/null)" \
		"$(cat "$c/enabled" 2>/dev/null)" \
		"$(wc -c < "$c/edid" 2>/dev/null)" \
		"$(wc -l < "$c/modes" 2>/dev/null)"
done
