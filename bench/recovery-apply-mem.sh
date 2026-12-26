#!/bin/sh
# STATUS 2026-12-26 (lead): RETIRED - DO NOT RUN IN AN INCIDENT. The five scripts this chmods
# (gov-arm, mtpshape2, sve-read, gate-qwen4, f1gate-check) do not exist on the board, and the line
# ends in `|| true`, so it exits 0 having applied nothing. For a recovery helper that is the worst
# possible property: it manufactures false confidence at the worst moment. The live recovery
# procedure is docs/platform/recovery-runbook.md. Kept for provenance, not for use.
# recovery-apply-mem.sh — run over ssh ONCE: deploys bench scripts, arms single-line deadman, reboots.
# EDK2 rule: startup.nsh = single-line commands ONLY (no if-blocks).
set -eu
cd /root
# 1) bench scripts already at /root/msr1 via scp step outside this script; chmod here
chmod +x /root/msr1/gov-arm.sh /root/msr1/mtpshape2.sh /root/msr1/sve-read.sh /root/msr1/gate-qwen4.sh /root/msr1/f1gate-check.sh 2>/dev/null || true
# 2) deadman: two single-line nsh steps at ESP root
printf 'echo -off\nrm startup.nsh\nEFI\\UPD\\FU.efi -mem EFI\\UPD\\mem6400.bin\nreset\n' > /boot/efi/startup.nsh
sync
cat /boot/efi/startup.nsh
# 3) one-shot boot into Shell (0002), then reboot immediately
# NOTE 2026-12-22: efibootmgr is ABSENT on the running image and efivars is empty under the
# default efi=noruntime cmdline, so this arm cannot work as written. Use the recorded flow in
# firmware/APPLY-ONE-SHOT-UEFI-SHELL.md (GRUB efi=runtime entry -> efivarfs BootNext -> shell).
command -v efibootmgr >/dev/null 2>&1 || { echo "SKIP: no efibootmgr on this image - see firmware/APPLY-ONE-SHOT-UEFI-SHELL.md"; exit 1; }
efibootmgr -n 0002 > /tmp/bootnext.txt
sync
echo ARMED-OK
sync
reboot
