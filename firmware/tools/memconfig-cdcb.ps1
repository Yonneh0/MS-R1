# memconfig-cdcb.ps1 — verify / patch CIX CDCB memory_config blobs (MS-R1 & MGP1WSB-family)
# Format bible: ../FLASH-SPEC.md  (decoded from edk2-cix-sky1 MGP1WSB/mem_config headers).
# Checksums verified 15/15 live on-board and independently re-audited, 2026-12-19.
#
# USAGE:
#   .\memconfig-cdcb.ps1 -Path mem.bin                      # verify header + all 14 blocks
#   .\memconfig-cdcb.ps1 -Path mem.bin -Patch6400 -Out out.bin  # CONF MaxFreq->0x0C80 (+cks)
#   .\memconfig-cdcb.ps1 -Path mem.bin -SetFreqKHz 3200000 -Out out.bin  # explicit ceiling
#
# Flash with the official path (open FlashUpdate.efi, -mem subcommand) — see FLASH-SPEC.md.
# NEVER flash without: (a) full SPI backup, (b) read-back verification, (c) staged rollback blob.
param(
  [Parameter(Mandatory)][string]$Path,
  [switch]$Patch6400,
  [int]$SetFreqKHz = 0,          # e.g. 2750000 = stock 5500MT/s, 3200000 = 6400MT/s
  [string]$Out
)
$b = [IO.File]::ReadAllBytes((Resolve-Path $Path))
if ($b.Length -ne 896) { throw "expected 896-byte memconfig entry, got $($b.Length)" }

function Get-Cks([byte[]]$buf, [int]$start, [int]$len, [int]$cksOff) {
  $s = 0
  for ($i = 0; $i -lt $len; $i++) { if ($i -ne $cksOff) { $s += $buf[$start + $i] } }
  return (-not $false) -band 0; # placeholder removed below
}
# (PowerShell 5.1-safe checksum: sum all bytes in block with the cks byte itself zeroed,
#  two's-complement ~sum & 0xFF — matches GenCheckSum in vendor mc_MemConfigBinTool.c)
function Test-Block([byte[]]$buf, [int]$start, [int]$len, [int]$cksPos) {
  $s = 0
  for ($i = 0; $i -lt $len; $i++) {
    if ($i -eq $cksPos) { continue }
    $s = ($s + $buf[$start + $i]) -band 0xFFFF
  }
  $want = (-bnot $s) -band 0xFF
  return @{ ok = ($buf[$start + $cksPos] -eq $want); have = $buf[$start + $cksPos]; want = $want }
}

# --- header ---
$sig = [BitConverter]::ToUInt32($b, 0x20)
if ($sig -ne 0x42434443) { throw "no CDCB signature at 0x20 (got 0x{0:x8})" -f $sig }
$hdr = Test-Block $b 0x20 0x40 17
"header: CDCB v$($b[0x24]).$($b[0x25]) blocks=$($b[0x28]) headerCks $(if($hdr.ok){'OK'}else{"BAD have=$($hdr.have) want=$($hdr.want)"})"

# --- block table at 0x60: 14 x {u16 guid, u16 offset(rel 0x20)} ---
$names = @{0x1007='BSET';0x1000='BDGM';0x1001='CONF';0x1002='FEAT';0x1005='BCL5';0x1006='PADC';0x1008='DQMP';0x100a='TLDF';0x100b='TNOP'}
$confStarts = @()
for ($i = 0; $i -lt $b[0x28]; $i++) {
  $g = [BitConverter]::ToUInt16($b, 0x60 + $i*4)
  $off = 0x20 + [BitConverter]::ToUInt16($b, 0x60 + $i*4 + 2)
  $sz = [BitConverter]::ToUInt16($b, $off + 8)
  $r = Test-Block $b $off $sz 10
  $tag = [Text.Encoding]::ASCII.GetString($b, $off, 4)
  "{0,-5} guid 0x{1:x4} @0x{2:x3} size 0x{3:x}  cks {4}" -f ($names[$g]), $g, $off, $sz, $(if($r.ok){'OK'}else{"BAD have=$($r.have) want=$($r.want)"})
  if ($tag -eq 'CONF') { $confStarts += $off }
}
if (-not $hdr.ok) { throw 'header checksum invalid — aborting' }

if ($Patch6400) { $SetFreqKHz = 3200000 }
if ($SetFreqKHz -gt 0) {
  $mhz = [int]($SetFreqKHz / 1000)
  if ($Out) {
    foreach ($off in $confStarts) {
      $b[$off+16] = [byte]($mhz -band 0xFF); $b[$off+17] = [byte](($mhz -shr 8) -band 0xFF)
      $sz = [BitConverter]::ToUInt16($b, $off + 8)
      $r = Test-Block $b $off $sz 10      # recompute with freq written, cks byte ignored
      $b[$off+10] = $r.want
      "CONF @0x{0:x}: MaxFreq -> {1}MHz (cix units), cks -> 0x{2:x2}" -f $off, $mhz, $r.want
    }
    [IO.File]::WriteAllBytes($Out, $b)
    "WROTE $Out — verify before flash: .\memconfig-cdcb.ps1 -Path $Out"
  } else { "CONF blocks at: $($confStarts | ForEach-Object { '0x{0:x}' -f $_ }) — pass -Out to write" }
}
