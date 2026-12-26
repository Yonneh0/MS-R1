# Capture R1's kernel log over UDP so panics survive at all.
#
# Why this exists: pstore is broken on this machine. Both backends register (`ramoops`, and
# `efi_pstore` once the vendor DT stops claiming the store first) and neither ever produces a
# record - not after a real sysrq-c panic with the full oops in the journal, and not even after a
# userspace write to /dev/pmsg0 on the same boot. UEFI variable writes themselves succeed, so the
# fault is the pstore front-end/write path in the 6.6 vendor kernel, not retention and not
# firmware. Until that is nailed down, the only sink that proves it caught a panic is a second
# machine: netconsole ships the live log off the box before anything can reset it.
#
#   powershell -File tools/netconsole-listen.ps1 [-Port 6666] [-Out evidence/r1-panic]
#
# R1 side (installed by ops/netconsole/install-netconsole.sh): netconsole targets this host on the
# wired fleet network. Kernel messages appear here as they are printed, including the panic lines
# that never reach any on-board store.
param(
    [int]$Port = 6666,
    [string]$Out = "evidence/r1-panic",
    [switch]$Verbose
)

$stamp = (Get-Date).ToUniversalTime().ToString("yyyyMMddTHHmmssZ")
New-Item -ItemType Directory -Force -Path $Out | Out-Null
$path = Join-Path $Out "netconsole-$stamp.log"
"listening on UDP $Port -> $path"

$udp = [System.Net.Sockets.UdpClient]::new($Port)
$udp.Client.ReceiveTimeout = 0
$ep = [System.Net.IPEndPoint]::new([System.Net.IPAddress]::Any, 0)
$prev = $Host.UI.RawUI.WindowTitle
$Host.UI.RawUI.WindowTitle = "netconsole $Port"

try {
    while ($true) {
        $data = $udp.Receive([ref]$ep)
        $line = [System.Text.Encoding]::UTF8.GetString($data)
        $line = $line.TrimEnd()
        $ts = (Get-Date).ToUniversalTime().ToString("HH:mm:ss.fff")
        Add-Content -Path $path -Value "$ts $line"
        if ($Verbose) { "$ts $line" }
        # Panic lines are the reason this exists; surface them even when quiet.
        if ($line -match 'Kernel panic|Oops|BUG:|Unable to handle|Call trace|sysrq') {
            "$ts >>> $line"
        }
    }
} finally {
    $udp.Dispose()
    $Host.UI.RawUI.WindowTitle = $prev
}
