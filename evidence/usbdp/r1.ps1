# Helper: run a multi-line bash script on R1 and return text.
# Usage:  & .\r1.ps1 (Get-Content -Raw script.sh)   |  or  Invoke-R1 $script
param([Parameter(ValueFromPipeline=$true)][string]$Script)
begin {
  $opts = @('-o','BatchMode=yes','-o','ConnectTimeout=15','-o','ServerAliveInterval=15','-i',"$HOME\.ssh\id_ai",'root@10.255.0.2')
}
process {
  $clean = $Script -replace "`r",""
  $b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($clean))
  # split into chunks that fit comfortably in one argv
  $chunkSize = 6000
  $parts = @()
  for ($i=0; $i -lt $b64.Length; $i += $chunkSize) { $parts += $b64.Substring($i, [Math]::Min($chunkSize, $b64.Length-$i)) }
  $remote = ('$b=' + ($parts -join '; $b=') + '; echo $b | base64 -d | bash -s')
  & ssh @opts $remote 2>&1
}
