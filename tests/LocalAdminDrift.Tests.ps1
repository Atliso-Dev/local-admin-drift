# Pester 5. Needs an elevated session (GitHub's windows-latest runners are): it creates a throwaway
# local user, adds it to Administrators, and checks detect, dry run, fix, confirm and the repeat warning.

BeforeAll {
    $root = Split-Path $PSScriptRoot -Parent
    $ps = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"

    function New-ConfiguredCopy {
        param([string]$Name, [string[]]$Allowed, [string]$Log, [bool]$WhatIf = $true)
        $text = [IO.File]::ReadAllText((Join-Path $root $Name))
        $list = ($Allowed | ForEach-Object { "'$_'" }) -join ', '
        $text = $text -replace '(?m)^\$AllowedMembers\s*=.*$', ('$AllowedMembers = @(' + $list + ')').Replace('$', '$$')
        $text = $text -replace '(?m)^\$LogPath\s*=.*$', ("`$LogPath = '$Log'").Replace('$', '$$')
        $text = $text -replace '(?m)^\$WhatIf\s*=.*$', ('$WhatIf = $' + $WhatIf.ToString().ToLower()).Replace('$', '$$')
        $path = Join-Path $TestDrive ("{0}-{1}" -f [guid]::NewGuid().ToString('N').Substring(0, 6), $Name)
        [IO.File]::WriteAllText($path, $text, (New-Object Text.UTF8Encoding $true))
        $path
    }
    function Invoke-Script([string]$Path) {
        $out = & $ps -NoProfile -ExecutionPolicy Bypass -File $Path
        [pscustomobject]@{ Output = ($out -join "`n"); Code = $LASTEXITCODE }
    }
    function Test-IsAdminMember([string]$User) {
        $group = [ADSI]"WinNT://./Administrators,group"
        [bool]@($group.Invoke('Members') | Where-Object {
            ($_.GetType().InvokeMember('ADsPath', 'GetProperty', $null, $_, $null)) -match "/$User$"
        }).Count
    }
}

Describe 'Scripts parse' {
    It '<_> has no syntax errors' -ForEach @('Detect-LocalAdminDrift.ps1', 'Remediate-LocalAdminDrift.ps1', 'Invoke-AtlisoRemediation.ps1', 'Install-LocalAdminDrift.ps1') {
        $errors = $null
        [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $root $_), [ref]$null, [ref]$errors) | Out-Null
        $errors | Should -BeNullOrEmpty
    }

    It 'the remediation ships as a dry run' {
        (Get-Content (Join-Path $root 'Remediate-LocalAdminDrift.ps1')) -match '^\$WhatIf\s*=\s*\$true' | Should -Not -BeNullOrEmpty
    }
}

Describe 'Installer is in sync with the scripts it carries' {
    It 'carries the current copy of <_>' -ForEach @('Detect-LocalAdminDrift.ps1', 'Remediate-LocalAdminDrift.ps1', 'Invoke-AtlisoRemediation.ps1') {
        $installer = [IO.File]::ReadAllText((Join-Path $root 'Install-LocalAdminDrift.ps1'))
        $source = [IO.File]::ReadAllText((Join-Path $root $_)).TrimEnd() -replace "`r`n", "`n"
        $pattern = "\`$files\['" + [regex]::Escape($_) + "'\] = @'\r?\n([\s\S]*?)\r?\n'@"
        $installer -match $pattern | Should -BeTrue
        ($Matches[1] -replace "`r`n", "`n") | Should -BeExactly $source
    }
}

Describe 'Detect, dry run, fix and confirm' {
    BeforeAll {
        $log = Join-Path $TestDrive 'LocalAdminDrift.log'
        # Everyone already in Administrators is allowed, so only our test user counts as drift
        $group = [ADSI]"WinNT://./Administrators,group"
        $existing = @($group.Invoke('Members') | ForEach-Object {
            ($_.GetType().InvokeMember('ADsPath', 'GetProperty', $null, $_, $null) -split '/')[-1]
        })
        $user = 'atliso-t' + (Get-Random -Maximum 99999)
        $pw = ConvertTo-SecureString ('Aa1!' + [guid]::NewGuid().ToString('N')) -AsPlainText -Force
        New-LocalUser -Name $user -Password $pw | Out-Null
        Add-LocalGroupMember -Group 'Administrators' -Member $user

        $detect  = New-ConfiguredCopy 'Detect-LocalAdminDrift.ps1' $existing $log
        $dryRun  = New-ConfiguredCopy 'Remediate-LocalAdminDrift.ps1' $existing $log $true
        $fix     = New-ConfiguredCopy 'Remediate-LocalAdminDrift.ps1' $existing $log $false
    }
    AfterAll {
        Remove-LocalUser -Name $user -ErrorAction SilentlyContinue
    }

    It 'detection exits 1 and names the extra admin' {
        $r = Invoke-Script $detect
        $r.Code | Should -Be 1
        $r.Output | Should -Match ([regex]::Escape($user))
        $r.Output | Should -Match 'Last added by'
    }

    It 'the dry run logs WHATIF and leaves the account in place' {
        (Invoke-Script $dryRun).Code | Should -Be 0
        Test-IsAdminMember $user | Should -BeTrue
        @(Get-Content $log)[-1] | Should -Match "WHATIF would remove .*$([regex]::Escape($user))"
    }

    It 'the fix removes the account and logs FIXED' {
        (Invoke-Script $fix).Code | Should -Be 0
        Test-IsAdminMember $user | Should -BeFalse
        @(Get-Content $log)[-1] | Should -Match "FIXED removed .*$([regex]::Escape($user))"
    }

    It 'detection is clean afterwards and counts the fix' {
        $r = Invoke-Script $detect
        $r.Code | Should -Be 0
        $r.Output | Should -Match 'Fixed 1 time\(s\)'
    }

    It 'warns when the same fix keeps coming back' {
        $stamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
        Add-Content $log "$stamp FIXED removed test", "$stamp FIXED removed test"
        Add-LocalGroupMember -Group 'Administrators' -Member $user
        $r = Invoke-Script $detect
        $r.Code | Should -Be 1
        $r.Output | Should -Match 'Keeps coming back'
    }

    It 'ignores fixes older than the look-back window' {
        $old = (Get-Date).AddDays(-30).ToString('yyyy-MM-dd HH:mm:ss')
        Set-Content $log "$old FIXED removed test"
        $r = Invoke-Script $detect
        $r.Output | Should -Match 'Fixed 0 time\(s\)'
    }
}
