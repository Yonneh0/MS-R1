<#
.SYNOPSIS
    Stage the NVIDIA R580 (final Volta-supporting branch) aarch64 Linux driver for the
    MS-R1 / CIX CP8180 Tesla V100 project.

.DESCRIPTION
    Downloads pinned .run artifacts, verifies size + SHA256, and (optionally, board window
    only) pushes them to /root/b60/nvidia/ on the MS-R1 with remote checksum verification.

    !! DO NOT EXECUTE NOW !!
    The board is owned by a benchmark run. This script is staged for a later maintenance
    window. Running the download half from this workstation is safe but pointless until the
    board window opens; the -PushToBoard half requires board access.

    Facts baked in (verified 2026-12-19, see DRIVER-PLAN.md):
      - R580 is the FINAL driver branch for Maxwell/Pascal/Volta (Volta EOL: security updates
        nominally until Oct 2028; last-feature updates Oct 2025).
      - aarch64 .run builds exist for 580.65.06 / 580.82.07 / 580.95.05 / 580.105.08 /
        580.126.09 / 580.159.03 (HTTP 200 probes). 580.159.03 is the newest verified.
      - NVIDIA's debian12/sbsa apt repo carries ONLY 590-620 branches (no Volta) -> the .run
        route is the only official path for a V100 on this board.
      - Volta (GV100) requires the PROPRIETARY kernel module (open modules are Turing+ only).

.EXAMPLE
    pwsh -File download-drivers.ps1                     # download + verify locally (safe)
    pwsh -File download-drivers.ps1 -PushToBoard       # ALSO scp to board (later window only)
    pwsh -File download-drivers.ps1 -Force             # re-download even if present+verified
#>
[CmdletBinding()]
param(
    [string]$OutDir = 'C:\Projects\MS-R1\staging\nvidia\downloads',
    [switch]$Force,
    [switch]$PushToBoard,
    [string]$BoardHost = 'root@10.255.0.2',
    [string]$BoardDir = '/root/b60/nvidia'
)

$ErrorActionPreference = 'Stop'

# Pinned artifacts. Size = Content-Length observed at probe time (2026-12-19).
# Sha256 = $null on first run: the script computes it, writes a .sha256 sidecar, and
# verifies against that sidecar on every later run (pin-on-first-verified-download).
$Artifacts = @(
    [pscustomobject]@{
        Name   = 'NVIDIA-Linux-aarch64-580.159.03.run'
        Url    = 'https://us.download.nvidia.com/tesla/580.159.03/NVIDIA-Linux-aarch64-580.159.03.run'
        Size   = 314175977
        Sha256 = $null
    }
    # Fallbacks (same branch, older builds) — uncomment ONE at a time if the pin 404s:
    # [pscustomobject]@{ Name='NVIDIA-Linux-aarch64-580.126.09.run'; Url='https://us.download.nvidia.com/tesla/580.126.09/NVIDIA-Linux-aarch64-580.126.09.run'; Size=313588580; Sha256=$null }
    # [pscustomobject]@{ Name='NVIDIA-Linux-aarch64-580.105.08.run'; Url='https://us.download.nvidia.com/tesla/580.105.08/NVIDIA-Linux-aarch64-580.105.08.run'; Size=313374695; Sha256=$null }
)

function Get-Sha256([string]$Path) {
    (Get-FileHash -Path $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

foreach ($a in $Artifacts) {
    $dest = Join-Path $OutDir $a.Name
    $sidecar = "$dest.sha256"

    if ((Test-Path $dest) -and -not $Force) {
        $localHash = Get-Sha256 $dest
        if (Test-Path $sidecar) {
            $pinned = (Get-Content $sidecar -Raw).Trim().ToLowerInvariant()
            if ($localHash -eq $pinned) {
                Write-Output ("[SKIP] {0} already present and matches pinned sha256 {1}" -f $a.Name, $pinned)
                continue
            }
            throw ("[FAIL] {0} sha256 MISMATCH: expected {1}, got {2}" -f $a.Name, $pinned, $localHash)
        }
        # No sidecar yet: file present but unverified. Treat as needing verification pass below.
        Write-Output ("[WARN] {0} present without sidecar; recomputing and pinning" -f $a.Name)
    }

    if (-not (Test-Path $dest) -or $Force) {
        Write-Output ("[GET ] {0}" -f $a.Url)
        Invoke-WebRequest -Uri $a.Url -OutFile $dest -UseBasicParsing -TimeoutSec 3600
        $fi = Get-Item $dest
        if ($a.Size -gt 0 -and $fi.Length -ne $a.Size) {
            throw ("[FAIL] {0} size mismatch: expected {1}, got {2}" -f $a.Name, $a.Size, $fi.Length)
        }
        $hash = Get-Sha256 $dest
        if ($a.Sha256) {
            if ($hash -ne $a.Sha256.ToLowerInvariant()) {
                throw ("[FAIL] {0} sha256 mismatch vs pinned value: expected {1}, got {2}" -f $a.Name, $a.Sha256, $hash)
            }
        }
        elseif (-not (Test-Path $sidecar)) {
            # First verified download: pin it.
            Set-Content -Path $sidecar -Value $hash -Encoding ascii -NoNewline
            Write-Output ("[PIN ] {0} sha256 pinned -> {1}" -f $a.Name, $hash)
        }
        Write-Output ("[OK  ] {0} ({1} bytes)" -f $a.Name, $fi.Length)
    }
}

if ($PushToBoard) {
    Write-Warning 'PushToBoard: this contacts the MS-R1. Only run during a board window.'
    foreach ($a in $Artifacts) {
        $dest = Join-Path $OutDir $a.Name
        if (-not (Test-Path $dest)) { throw ("[FAIL] missing local file {0}" -f $dest) }
        Write-Output ("[SCP ] {0} -> {1}:{2}/" -f $a.Name, $BoardHost, $BoardDir)
        ssh $BoardHost "mkdir -p '$BoardDir'"
        scp $dest ("{0}:{1}/{2}" -f $BoardHost, $BoardDir, $a.Name)
        scp (Join-Path $OutDir ($a.Name + '.sha256')) ("{0}:{1}/{2}.sha256" -f $BoardHost, $BoardDir, $a.Name)
        Write-Output "[VERIFY] remote sha256sum check:"
        ssh $BoardHost "cd '$BoardDir' && sha256sum -c '$($a.Name).sha256'"
        if ($LASTEXITCODE -ne 0) { throw "[FAIL] remote checksum verification failed for $($a.Name)" }
    }
    Write-Output 'Board staging complete. Install steps: see DRIVER-PLAN.md sections 5-7.'
}

Write-Output @'

--------------------------------------------------------------------------
BOARD-SIDE NOTES (for the later maintenance window; NOT executed here):
  Target dir on board: /root/b60/nvidia/   (work root on board is /root/b60)
  Prereqs on board:
    - vendor kernel headers for 6.6.10-cix-build-generic installed
    - gcc/make matching the kernel build toolchain
    - secure-boot state checked (mokutil --sb-state; dmesg lockdown lines)
  Install (proprietary module is FORCED for Volta; open modules are Turing+ only):
    sha256sum -c NVIDIA-Linux-aarch64-580.159.03.run.sha256
    sudo sh ./NVIDIA-Linux-aarch64-580.159.03.run
      -> first controlled install: plain (no --dkms); see DRIVER-PLAN.md sec.5
      -> if asked open-vs-proprietary: PROPRIETARY (Volta cannot use open)
  Verify after reboot:
    lspci -nn | grep -i nvidia        (expect vendor 10de Volta endpoint)
    nvidia-smi
    dmesg | grep -iE 'nvidia|NVRM'
  ROLLBACK: nvidia-uninstall; or unplug the OCuLink card (board boots clean without it).
--------------------------------------------------------------------------
'@