<#
  Invoke-AtlisoRemediation.ps1  (Atliso Local Admin Drift, v1.0.0)
  For devices without Windows Enterprise licensing: does what Intune Remediations does.
  Runs detection, runs the fix if detection exits 1, then detects again to confirm.
  Install-LocalAdminDrift.ps1 sets up a scheduled task that runs this as SYSTEM.
  https://atliso.com/blog/intune-remediations-recurring-issues  MIT licence.
#>
param([string]$Folder = (Join-Path $env:ProgramData 'Atliso\Remediations\LocalAdminDrift'))
$log = Join-Path $env:ProgramData 'Atliso\LocalAdminDrift.log'
$ps  = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
New-Item -ItemType Directory -Path (Split-Path $log) -Force | Out-Null

$pre = & $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Folder 'Detect-LocalAdminDrift.ps1')
$preCode = $LASTEXITCODE
$stamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
if ($preCode -eq 0) { Add-Content $log "$stamp CHECK $pre"; exit 0 }

Add-Content $log "$stamp DETECT $pre"
& $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Folder 'Remediate-LocalAdminDrift.ps1') | Out-Null
$post = & $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Folder 'Detect-LocalAdminDrift.ps1')
$postCode = $LASTEXITCODE
# STILL-FAILING is expected while the remediation is a dry run ($WhatIf = $true)
$state = if ($postCode -eq 0) { 'CONFIRMED' } else { 'STILL-FAILING' }
Add-Content $log "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $state $post"
exit $postCode
