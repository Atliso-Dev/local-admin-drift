# Builds Install-LocalAdminDrift.ps1 from Install.template.ps1 and the three scripts it carries.
# Run after changing any of them: .\build\Build-Installer.ps1
$root = Split-Path $PSScriptRoot -Parent
$names = 'Detect-LocalAdminDrift.ps1', 'Remediate-LocalAdminDrift.ps1', 'Invoke-AtlisoRemediation.ps1'
$block = foreach ($n in $names) {
    $body = [IO.File]::ReadAllText((Join-Path $root $n)).TrimEnd()
    if ($body -match "(?m)^'@") { throw "$n has a line starting with '@, which would end the here-string" }
    "`$files['$n'] = @'`r`n$body`r`n'@`r`n"
}
$template = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Install.template.ps1'))
$out = $template.Replace('#FILES#', ($block -join "`r`n").TrimEnd())
[IO.File]::WriteAllText((Join-Path $root 'Install-LocalAdminDrift.ps1'), $out, (New-Object Text.UTF8Encoding $true))
Write-Output 'Built Install-LocalAdminDrift.ps1'
