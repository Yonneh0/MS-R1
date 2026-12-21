# Audit helper: print every surviving reference to the deleted 2026-12-19 flash
# event log, with line numbers, so live pointers can be separated from rows that
# merely record the deletion. The pattern is deliberately broad (FLASH-EVENT, the
# RESOLUTION heading, and the lowercase filename); the narrow pattern that matched
# only the filename undercounted the live references.
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root
$files = @(
    'README.md',
    'docs\firmware\firmware-menu-diff.md',
    'docs\v100\armbian-session-pack.md',
    'docs\v100\package-ready-checklist.md',
    'docs\v100\q3-kernel-paths.md',
    'docs\v100\q3-playbook.md',
    'firmware\MEM-6400.md'
)
foreach ($f in $files) {
    Write-Output ("########## " + $f)
    $n = 0
    foreach ($line in (Get-Content $f)) {
        $n++
        if ($line -match 'FLASH-EVENT|flash-event') {
            Write-Output ("  L" + $n + ": " + $line.Trim())
        }
    }
}
