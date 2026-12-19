echo -on
fs0:
cd \EFI\UPD
if exist ms-r1_2026Q3.bin (
  FU.efi -i > pre-flash-info.txt
  FU.efi -dump preflash.bin
  FU.efi -s ms-r1_2026Q3.bin 7 > flash-out.txt
  echo FU_EXIT > fs0:\flashdone.txt
) else (
  echo NO_IMAGE > fs0:\flashdone.txt
)
rm fs0:\startup.nsh
reset
