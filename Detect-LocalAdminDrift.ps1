<#
  Detect-LocalAdminDrift.ps1  (Atliso Local Admin Drift, v1.0.0)
  Detection script: is anyone in the local Administrators group who shouldn't be?
  exit 0 = clean, exit 1 = drift found (Intune then runs the remediation script).
  Read-only. Safe to run by hand.
  https://atliso.com/blog/intune-remediations-recurring-issues  MIT licence.
#>
# ===== CONFIG =====
$AllowedMembers = @('it-admin')   # local or domain accounts that may stay (names, not SIDs). Keep in sync with the remediation script.
$LogPath        = Join-Path $env:ProgramData 'Atliso\LocalAdminDrift.log'
$RecurDays      = 7               # look back this far when counting repeat fixes
# ==================
# Always allowed: the built-in Administrator (RID 500), Domain Admins (RID 512),
# and Entra roles and groups added at join (S-1-12-1-*).

function Get-AdminMembers {
    # ADSI rather than Get-LocalGroupMember, which can throw on unresolvable SIDs
    $group = [ADSI]"WinNT://./Administrators,group"
    foreach ($m in @($group.Invoke('Members'))) {
        $path = $m.GetType().InvokeMember('ADsPath', 'GetProperty', $null, $m, $null)
        $sid  = (New-Object Security.Principal.SecurityIdentifier($m.GetType().InvokeMember('objectSid', 'GetProperty', $null, $m, $null), 0)).Value
        $name = $path -replace '^WinNT://', '' -replace '/', '\'
        [pscustomobject]@{ Name = $name; Short = ($name -split '\\')[-1]; Sid = $sid; Path = $path }
    }
}

$unexpected = @(Get-AdminMembers | Where-Object {
    $_.Sid -notmatch '^S-1-5-21-.+-500$' -and      # built-in Administrator
    $_.Sid -notmatch '^S-1-12-1-' -and             # Entra roles and groups added at join
    $_.Sid -notmatch '^S-1-5-21-.+-512$' -and      # Domain Admins
    $AllowedMembers -notcontains $_.Short
})

$fixes = 0
if (Test-Path $LogPath) {
    $since = (Get-Date).AddDays(-$RecurDays)
    $fixes = @(Get-Content $LogPath | Where-Object {
        $_ -match '^(\S+ \S+) FIXED' -and [datetime]$Matches[1] -ge $since
    }).Count
}

if ($unexpected.Count -eq 0) {
    Write-Output "Clean. Fixed $fixes time(s) in the last $RecurDays days."
    exit 0
}

# Who added them? Event 4732, if Security Group Management auditing is on (it is by default)
$addedBy = Get-WinEvent -FilterHashtable @{ LogName = 'Security'; Id = 4732 } -MaxEvents 50 -ErrorAction SilentlyContinue |
    Where-Object { $_.Properties[4].Value.Value -eq 'S-1-5-32-544' } |   # target group = Administrators
    Select-Object -First 1 |
    ForEach-Object {
        $who = if ($_.Properties[5].Value.Value -eq 'S-1-5-18') { 'SYSTEM (a service, scheduled task or installer)' }
               else { '{0}\{1}' -f $_.Properties[7].Value, $_.Properties[6].Value }
        '{0} at {1:yyyy-MM-dd HH:mm}' -f $who, $_.TimeCreated
    }
if (-not $addedBy) { $addedBy = 'unknown (no event 4732 found)' }

$msg = "Unexpected admin(s): $(($unexpected.Name) -join ', '). Last added by $addedBy. Fixed $fixes time(s) in the last $RecurDays days."
if ($fixes -ge 3) { $msg += ' Keeps coming back: find the cause or move this to a policy.' }
Write-Output $msg
exit 1
