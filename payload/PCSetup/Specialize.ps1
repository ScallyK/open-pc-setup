# Runs as SYSTEM during Windows setup, before any user exists.

. "$PSScriptRoot\lib\Common.ps1"
. "$PSScriptRoot\lib\Tweaks.ps1"
$ErrorActionPreference = 'Continue'

Write-Log 'Specialize started'
Set-WindowsBootFirst
Set-MachineTweaks
Remove-Bloat
Write-Log 'Apps removed'

foreach ($exe in "$env:SystemRoot\System32\OneDriveSetup.exe", "$env:SystemRoot\SysWOW64\OneDriveSetup.exe") {

    if (Test-Path $exe) {
        & takeown.exe /f $exe | Out-Null
        & icacls.exe $exe /grant 'SYSTEM:F' | Out-Null
        Remove-Item -LiteralPath $exe -Force -ErrorAction Continue
    }

}

Remove-Item 'C:\Users\Default\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\OneDrive.lnk' -Force -ErrorAction SilentlyContinue
Write-Log 'OneDrive installer removed'

& reg.exe load 'HKU\DefaultUser' 'C:\Users\Default\NTUSER.DAT' | Out-Null
Set-UserTweaks 'Registry::HKU\DefaultUser'
& reg.exe delete 'HKU\DefaultUser\Software\Microsoft\Windows\CurrentVersion\Run' /v OneDriveSetup /f 2>$null | Out-Null

[gc]::Collect()
Start-Sleep -Seconds 2

& reg.exe unload 'HKU\DefaultUser' | Out-Null
Write-Log 'Default user settings applied'

# Start pins: none. File Explorer is pinned to the taskbar instead (LayoutModification.xml), and every app is in the Start list.
$pins = '{"pinnedList":[]}'
$startPolicyKey = 'HKLM:\SOFTWARE\Microsoft\PolicyManager\current\device\Start'

New-Item -Path $startPolicyKey -Force | Out-Null
Set-ItemProperty -LiteralPath $startPolicyKey -Name 'ConfigureStartPins' -Value $pins -Type String

# Chrome and Steam go in now so the first login can pin them and accept the default-app file.
$usb = Split-Path -Parent $PSScriptRoot
$chrome = Join-Path $usb 'Installers\googlechromestandaloneenterprise64.msi'

if (Test-Path $chrome) {
    [void](Invoke-Installer -File 'msiexec.exe' -Arguments "/i `"$chrome`" /qn /norestart" -TimeoutMinutes 10)
}

# Optional offline copies (Installers\ on the USB); without them, Chrome and Steam install from winget later.
$steam = Join-Path $usb 'Installers\SteamSetup.exe'

if (Test-Path $steam) {
    [void](Invoke-Installer -File $steam -Arguments '/S' -TimeoutMinutes 5)
}

$shell = 'C:\Users\Default\AppData\Local\Microsoft\Windows\Shell'

New-Item -ItemType Directory -Path $shell -Force | Out-Null
Copy-Item "$PSScriptRoot\config\LayoutModification.xml" $shell -Force
& dism.exe /Online /Import-DefaultAppAssociations:"$PSScriptRoot\config\default-apps.xml" | Out-Null
Write-Log "Default apps import exit $LASTEXITCODE"

# Errors here only flash past on screen before Windows restarts, so they go into the log too.
foreach ($setupError in @($Error)[($Error.Count - 1)..0]) {
    if ($setupError) {
        Write-Log ("Specialize error: {0} [{1}]" -f $setupError, ($setupError.InvocationInfo.PositionMessage -split "`n")[0]) 'WARN'
    }
}

Write-Log 'Specialize finished'