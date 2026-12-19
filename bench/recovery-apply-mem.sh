#!/bin/sh
# recovery-apply-mem.sh — run over ssh ONCE: deploys bench scripts, arms single-line deadman, reboots.
# EDK2 rule: startup.nsh = single-line commands ONLY (no if-blocks).
set -eu
cd /root
# 1) bench scripts already at /root/b60 via scp step outside this script; chmod here
chmod +x /root/b60/gov-arm.sh /root/b60/mtpshape2.sh /root/b60/sve-read.sh /root/b60/gate-qwen4.sh /root/b60/f1gate-check.sh 2>/dev/null || true
# 2) deadman: two single-line nsh steps at ESP root
printf 'echo -off\nrm startup.nsh\nEFI\\UPD\\FU.efi -mem EFI\\UPD\\mem6400.bin\nreset\n' > /boot/efi/startup.nsh
sync
cat /boot/efi/startup.nsh
# 3) one-shot boot into Shell (0002), then reboot immediately
efibootmgr -n 0002 > /tmp/bootnext.txt
sync
echo ARMED-OK
sync
reboot
