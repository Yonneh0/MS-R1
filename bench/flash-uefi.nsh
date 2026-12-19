echo -off
rm startup.nsh
fs0:
cd EFI\UPD
FU.efi -s cix_flash_all2_MGP1WSB_20260429.bin 7
reset
