# memconfig-cdcb.ps1 - verify / patch CIX CDCB memory_config blobs (MS-R1 & MGP1WSB family)
# Format bible: ../FLASH-SPEC.md   Apply procedure: ../APPLY-ONE-SHOT-UEFI-SHELL.md
#
# Vendor rule (MemConfigBinTool.c GenCheckSum): cks = ~sum(block bytes), cks byte excluded,
# computed over BlockSize bytes from the block start (mod 256).
#
# CDCB header lives at 0x20 (offset 0x00-0x1F is QuickConfigBlock):
#   u32 Signature 'CDCB' @0x20, u16 MajorVer @0x28, u16 MinorVer @0x2A,
#   u16 BlockTbOffset @0x2C, u8 BlockCount @0x2E, u8 HeaderSize @0x30,
#   u8 HeaderCheckSum @0x31, u16 TotalSize @0x32
# Block table entries are {u16 Guid, u16 Offset} and Offset is relative to the CDCB HEADER,
# i.e. abs = 0x20 + Offset.  (A previous revision of this script added the table offset too,
#  which silently validated the wrong bytes -- see FLASH-HISTORY.md section 8.)
# Block header: sig[4] @0, reserved[4] @4, u16 BlockSize @8, u8 BlockChecksum @10.
#
# IMAGE SIZE IS FIRMWARE-GENERATION DEPENDENT. Both 896 B / 14 blocks and 976 B / 16 blocks have
# been measured live on this board. Never assume a size: read the live entry (FUQ.efi -r 3) and
# patch that file.
#
# USAGE:
#   .\memconfig-cdcb.ps1 -Path mem.bin                             verify header + every block
#   .\memconfig-cdcb.ps1 -Path mem.bin -Patch6400 -Out out.bin     CONF MaxFreq -> 3200 MHz (+cks)
#   .\memconfig-cdcb.ps1 -Path mem.bin -SetFreqKHz 2750000 -Out out.bin
#
# This file is ASCII-only on purpose: Windows PowerShell 5.1 mis-parses non-ASCII literals.
param(
  [Parameter(Mandatory)][string]$Path,
  [switch]$Patch6400,
  [int]$SetFreqKHz = 0,
  [string]$Out
)

$b = [IO.File]::ReadAllBytes((Resolve-Path $Path))
$H = 0x20
if ([BitConverter]::ToUInt32($b, $H) -ne 0x42434443) { throw "no CDCB signature at 0x20" }

function Want([byte[]]$buf, [int]$st, [int]$len, [int]$ck) {
  $s = 0
  for ($i = 0; $i -lt $len; $i++) { if ($i -eq $ck) { continue }; $s = ($s + $buf[$st + $i]) -band 0xFF }
  return (-bnot $s) -band 0xFF
}

$tb   = $H + [BitConverter]::ToUInt16($b, 0x2C)
$cnt  = [int]$b[0x2E]
$hsz  = [int]$b[0x30]
$tot  = [BitConverter]::ToUInt16($b, 0x32)
$bad  = 0

"file {0}  len 0x{1:X}  blocks {2}  TotalSize 0x{3:X}  (0x20+TotalSize = 0x{4:X})" -f (Split-Path $Path -Leaf), $b.Length, $cnt, $tot, ($H + $tot)
if ($b.Length -lt ($H + $tot)) { throw "file shorter than declared TotalSize" }

$hw = Want $b $H $hsz 17
if ($b[0x31] -ne $hw) { $bad++; "header: cks BAD have=0x{0:X2} want=0x{1:X2}" -f $b[0x31], $hw } else { "header: cks ok" }

$confs = @()
for ($i = 0; $i -lt $cnt; $i++) {
  $g   = [BitConverter]::ToUInt16($b, $tb + $i * 4)
  $off = $H + [BitConverter]::ToUInt16($b, $tb + $i * 4 + 2)
  if ($off + 11 -ge $b.Length) { $bad++; "entry {0}: block @0x{1:X} outside file" -f $i, $off; continue }
  $sz  = [int][BitConverter]::ToUInt16($b, $off + 8)
  $tag = [Text.Encoding]::ASCII.GetString($b, $off, 4)
  if ($off + $sz -gt $b.Length) { $bad++; "{0} @0x{1:X}: size 0x{2:X} runs past EOF" -f $tag, $off, $sz; continue }
  $w   = Want $b $off $sz 10
  $cur = [int]$b[$off + 10]
  $note = ''
  if ($tag -eq 'CONF') { $note = '  MaxFreq=' + [BitConverter]::ToUInt16($b, $off + 16) + 'MHz'; $confs += $off }
  if ($cur -ne $w) {
    $bad++
    "{0,-5} guid 0x{1:X4} @0x{2:X} size 0x{3:X}  cks BAD have=0x{4:X2} want=0x{5:X2}{6}" -f $tag, $g, $off, $sz, $cur, $w, $note
  } else {
    "{0,-5} guid 0x{1:X4} @0x{2:X} size 0x{3:X}  cks ok{4}" -f $tag, $g, $off, $sz, $note
  }
}
"checked {0} blocks, problems {1}" -f $cnt, $bad
if ($bad) { throw "checksum problems - DO NOT flash this file" }

if ($Patch6400) { $SetFreqKHz = 3200000 }
if ($SetFreqKHz -gt 0) {
  if (-not $Out)      { throw "-Out is required with -Patch6400 / -SetFreqKHz" }
  if (-not $confs)    { throw "no CONF blocks found - is this a memconfig entry at all?" }
  $mhz = [int]($SetFreqKHz / 1000)
  foreach ($off in $confs) {
    $sz  = [int][BitConverter]::ToUInt16($b, $off + 8)
    $old = [BitConverter]::ToUInt16($b, $off + 16)
    $b[$off + 16] = [byte]($mhz -band 0xFF)
    $b[$off + 17] = [byte](($mhz -shr 8) -band 0xFF)
    $b[$off + 10] = 0
    $w = Want $b $off $sz 10
    $b[$off + 10] = $w
    "CONF @0x{0:X}: MaxFreq {1} -> {2} MHz, cks -> 0x{3:X2}" -f $off, $old, $mhz, $w
  }
  [IO.File]::WriteAllBytes($Out, $b)
  "WROTE $Out   verify: .\memconfig-cdcb.ps1 -Path $Out"
  "REMINDER: flash with the Q3 build (FUQ.efi -mem), read the region back afterwards,"
  "          and confirm rate from BOTH dmidecode and ddrc*_dficlk."
}
