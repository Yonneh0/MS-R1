# burn-armbian-usb.ps1 — raw-burn an ISO to a physical disk and carve a FAT32 helper partition
# AFTER it for the UEFI shell + firmware backup (so ONE stick carries both Armbian and the
# rollback kit). Usage (elevated): .\burn-armbian-usb.ps1 -IsoPath <iso> -DiskNumber 2
# DANGER: erases the whole target disk. Verify DiskNumber against Get-Disk first.
param(
  [Parameter(Mandatory=$true)][string]$IsoPath,
  [Parameter(Mandatory=$true)][int]$DiskNumber
)
$ErrorActionPreference = 'Stop'
$iso = Get-Item $IsoPath
if (-not (Test-Path "\\.\PhysicalDrive$DiskNumber")) { throw "PhysicalDrive$DiskNumber not found" }
Write-Host "Target: PhysicalDrive$DiskNumber  <-  $($iso.Name) ($([math]::Round($iso.Length/1GB,2)) GB)"

# 1) wipe partition table (also dismounts volumes on the disk)
$dp = @"
select disk $DiskNumber
clean
convert mbr
create partition primary size=$([int][math]::Ceiling($iso.Length/1MB))
set id=00 active
exit
"@
$dp | diskpart | Out-Null
Write-Host "diskpart clean+created ISO-sized partition"

# 2) raw write ISO bytes
$dst = [IO.File]::Open("\\.\PhysicalDrive$DiskNumber", [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
try {
  $dst.Seek(0, [IO.SeekOrigin]::Begin) | Out-Null
  $src = [IO.File]::OpenRead($iso.FullName)
  try { $src.CopyTo($dst, 4MB); $dst.Flush() } finally { $src.Dispose() }
  # verify: SHA256 over exactly ISO-length bytes from offset 0
  $dst.Seek(0, [IO.SeekOrigin]::Begin) | Out-Null
  $sha = [Security.Cryptography.SHA256]::Create()
  $buf = New-Object byte[] 4MB
  $left = $iso.Length
  while ($left -gt 0) {
    $n = $dst.Read($buf, 0, [int][Math]::Min($buf.Length, $left))
    if ($n -le 0) { throw "short read during verify at offset $($iso.Length - $left)" }
    $sha.TransformBlock($buf, 0, $n, $null, 0) | Out-Null
    $left -= $n
  }
  $null = $sha.TransformFinalBlock((New-Object byte[] 0), 0, 0)
  $h = [BitConverter]::ToString($sha.Hash).Replace('-','')
} finally { $dst.Dispose() }
$want = (Get-FileHash $iso.FullName -Algorithm SHA256).Hash
if ($h -ne $want) { throw "BURN VERIFY FAILED: written-head hash $h != iso $want" }
Write-Host "raw burn verified: $h"

# 3) helper FAT32 partition in the remaining space (for shellaa64.efi + backup.bin)
$helperSizeMB = 4096
$dp2 = @"
select disk $DiskNumber
create partition primary size=$helperSizeMB
format quick fs=fat32 label=RECOVERY
assign
exit
"@
$dp2 | diskpart
Write-Host "helper partition created; assign letter above, then copy shellaa64.efi -> <letter>:\EFI\BOOT\BOOTAA64.EFI"
