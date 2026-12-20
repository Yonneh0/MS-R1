# v100_flash_prep.ps1 — HeyMeco 2026Q3 verification + staging (X1 side; READ-only to board except ESP stage)
# VERIFIED 2026-12-19: sha256 C91950DC1DEF880A6CDECF3602DC8FB400B3960A8B3C6EAEAFC0D490CD31917E == community anchor; backup.bin md5 anchor OK.
$ErrorActionPreference = 'Stop'
$img = 'C:\Projects\b60-efficiency\ms-r1_2026Q3.bin'
Write-Output ('local size: ' + (Get-Item $img).Length)
Write-Output ('local sha256: ' + (Get-FileHash $img -Algorithm SHA256).Hash)
Write-Output ('local md5:    ' + (Get-FileHash $img -Algorithm MD5).Hash)
Write-Output '== board: ESP UPD contents + backup.bin md5 =='
ssh -i C:\Users\Yonneh\.ssh\id_ai root@10.255.0.2 'ls -la /boot/efi/EFI/UPD/; md5sum /boot/efi/EFI/UPD/backup.bin 2>/dev/null; df -h /boot/efi; pgrep -c llama'
