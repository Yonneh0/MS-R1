# rearm-flash.ps1 — run when poller reports BOARD BACK.
# Sequence: fix boot vars -> verify nsH byte-exact -> arm one-shot -> reboot. Every step gated on measured output.
$ErrorActionPreference = "Stop"
$key = "C:\Users\Yonneh\.ssh\id_ai"; $host_ = "10.255.0.2"
# 1) NVRAM fix: NVMe-only order, NO shell in order (this is what makes BootNext one-shot safe)
cmd /c "ssh -i $key root@$host_ ""/usr/bin/efibootmgr -o 0001 | tail -1; /usr/bin/efibootmgr"""
"--- CHECK OUTPUT: BootOrder must be 0001 ONLY; 0002 present but NOT in order ---"
pause
# 2) push byte-exact nsh, cat it back, compare md5 to local
scp -i $key C:\Projects\MS-R1\bench\flash-uefi.nsh root@${host_}:/tmp/flash.nsh
cmd /c "ssh -i $key root@$host_ ""tr -d '\r' < /tmp/flash.nsh > /tmp/fn.sh; md5sum /tmp/fn.sh; mount -o remount,rw /boot/efi; cp /tmp/fn.sh /boot/efi/startup.nsh; sync; md5sum /boot/efi/startup.nsh; cat /boot/efi/startup.nsh"""
"--- CHECK: cd line reads exactly: cd EFI\UPD (NOT 'FI\UPD'); md5 stable across /tmp and ESP ---"
pause
# 3) local md5 of same content for the triple-check
(Get-FileHash -Algorithm MD5 (Get-Content C:\Projects\MS-R1\bench\flash-uefi.nsh -Raw).Replace("`r`n","`n")).Hash
# 4) ARM + REBOOT atomically
cmd /c "ssh -i $key root@$host_ ""/usr/bin/efibootmgr -b 0002 -a > /dev/null; /usr/bin/efibootmgr -n 0002 > /dev/null; sync; echo RE-ARMED-FLASH; reboot"""
