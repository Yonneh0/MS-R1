echo -off
if exist fs0:\EFI\UPD\FU.efi then
  fs0:
else
  fs1:
endif
rm startup.nsh
cd EFI\UPD
FU.efi -s cix_flash_all2_MGP1WSB_20260429.bin 7
reset
