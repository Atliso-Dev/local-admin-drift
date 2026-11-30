<#
  Remediate-LocalAdminDrift.ps1  (Atliso Local Admin Drift, v1.0.0)
  Remediation script: removes anyone from local Administrators who isn't allowed.
  Runs as SYSTEM. Logs every removal so the detection script can count repeats.
  Starts as a dry run: set $WhatIf = $false once the log shows only accounts you want gone.
  https://atliso.com/blog/intune-remediations-recurring-issues  MIT licence.
#>
# ===== CONFIG =====
$AllowedMembers = @('it-admin')   # keep in sync with the detection script
$LogPath        = Join-Path $env:ProgramData 'Atliso\LocalAdminDrift.log'
$WhatIf         = $true           # $true = log what would be removed, change nothing. $false = remove.
# ==================

New-Item -ItemType Directory -Path (Split-Path $LogPath) -Force | Out-Null

$group = [ADSI]"WinNT://./Administrators,group"
$removed = @()
foreach ($m in @($group.Invoke('Members'))) {
    $path = $m.GetType().InvokeMember('ADsPath', 'GetProperty', $null, $m, $null)
    $sid  = (New-Object Security.Principal.SecurityIdentifier($m.GetType().InvokeMember('objectSid', 'GetProperty', $null, $m, $null), 0)).Value
    $name = $path -replace '^WinNT://', '' -replace '/', '\'
    $short = ($name -split '\\')[-1]
    if ($sid -match '^S-1-5-21-.+-(500|512)$' -or $sid -match '^S-1-12-1-' -or $AllowedMembers -contains $short) { continue }
    if (-not $WhatIf) { $group.Remove($path) }
    $removed += $name
}

$stamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
if ($removed.Count -eq 0) {
    Write-Output 'Nothing to remove.'
    exit 0
}

if ($WhatIf) {
    Add-Content -Path $LogPath -Value "$stamp WHATIF would remove $($removed -join ', ')"
    Write-Output "Dry run. Would remove: $($removed -join ', ')"
    exit 0
}

Add-Content -Path $LogPath -Value "$stamp FIXED removed $($removed -join ', ')"
if (-not [Diagnostics.EventLog]::SourceExists('Atliso')) { New-EventLog -LogName Application -Source 'Atliso' }
Write-EventLog -LogName Application -Source 'Atliso' -EventId 1001 -EntryType Warning `
    -Message "Removed from local Administrators: $($removed -join ', ')"
Write-Output "Removed: $($removed -join ', ')"
exit 0
