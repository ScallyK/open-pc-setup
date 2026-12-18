# PC Setup orchestrator. Runs from an elevated logon task and resumes after restarts.

$ErrorActionPreference = 'Continue'

# A fatal error anywhere is shown on screen and logged instead of the hidden task just stopping.
trap {
    
    try {
        Write-Log "FATAL: $_ $($_.InvocationInfo.PositionMessage)" 'FAIL'
    }
    catch {}

    try {
        Set-Status -Stage 'EXIT' -Step ''
    }
    catch {}

    # The libraries may not have loaded yet, and then there is nothing to lay the error out with.
    $fatalText = "PC Setup stopped because of an error it could not recover from.`n`n$_`n$($_.InvocationInfo.PositionMessage)`n`nSign out and back in to try again. Log: C:\ProgramData\PCSetup\logs\setup.log"

    if (Get-Command Format-Problem -ErrorAction SilentlyContinue) {
        $fatalText = Format-Problem -What 'PC Setup stopped because of an error it could not recover from.' -ErrorRecord $_ -Stage $script:StageTitle -Fix 'Plug in the setup drive, then sign out of Windows and back in. Setup carries on from the step it was on.', 'If it stops again at the same place, open the log below. Its last lines show what setup was doing.'
    }

    try {
        Add-Type -AssemblyName PresentationFramework
        [void][System.Windows.MessageBox]::Show($fatalText, 'PC Setup', 'OK', 'Error')
    }
    catch {}
    
    exit 1

}

foreach ($libraryName in 'Common', 'Hardware', 'Drivers', 'Apps', 'Tweaks', 'Build', 'Bench', 'Gui') {
    . "$PSScriptRoot\lib\$libraryName.ps1"
}

$state = Get-State
$usb = Find-UsbRoot
$settings = Read-Config 'settings.json'
# The app list, plus any installers copied into Library\Apps\Extra on the drive.
$apps = @(Set-ShopAppChoices (@(Read-Config 'apps.json') + @(Get-ExtraInstallerApps $usb)) (Get-ShopSettings))
$sevenZip = Get-SevenZip $usb
$timeout = [int]$settings.installerTimeoutMinutes
$downloads = Join-Path ([Environment]::GetFolderPath('UserProfile')) 'Downloads\Drivers'

# A PC that already had Windows keeps the Wi-Fi networks it had before setup. Only the ones joined during setup, such as the shop's, are forgotten at the end.
# The list is made once, on the first run, so networks joined later are not on it. It is saved as text, one network per line.
if ((Test-ExistingPC) -and -not $state.PSObject.Properties['wifiToKeep']) {
    $state | Add-Member -NotePropertyName 'wifiToKeep' -NotePropertyValue (@(Get-WifiProfileNames) -join "`n")
    Save-State $state
}

$script:HasWinget = $false
$script:Version = [string](Get-Content -LiteralPath (Join-Path $script:Bin 'version.txt') -ErrorAction SilentlyContinue | Select-Object -First 1)

if (-not $script:Version) {
    $script:Version = 'unknown'
}

# Overwrite any 'finished' status left from an earlier run, or the new progress window would close itself.
Set-Status -Stage 'Starting' -Step 'Loading setup'
Start-Process powershell.exe -WindowStyle Hidden -ArgumentList "-STA -NoProfile -ExecutionPolicy Bypass -File `"$script:Bin\Show-Progress.ps1`""
& powercfg.exe /change standby-timeout-ac 0
& powercfg.exe /change monitor-timeout-ac 0

function Get-Selection {

    $state.selection

}

# State loaded from JSON is a fixed-shape object, so new fields are added this way.
function Set-StateValue { 

    param([string]$Name, $Value) $state | Add-Member -NotePropertyName $Name -NotePropertyValue $Value -Force 
}

function Get-BoardPath {

    $selection = Get-Selection

    if (-not $selection.board -or -not $usb) {
        return $null
    }

    return (Join-Path (Get-LibraryFolder $usb) ($selection.board -replace '/', '\'))
}

# Puts an app or driver on the "Your turn" checklist, along with what setup already tried, which the checklist shows.
function Add-ManualItem {

    param([string]$Id)

    $state.manual = @($state.manual) + $Id

    if (@($script:InstallAttempts).Count) {
        $otherNotes = @($state.manualNotes | Where-Object { $_ -and $_.id -ne $Id })

        # Added empty and then filled in, because Windows PowerShell 5.1 can save a list passed through a function as something that is not a list.
        Set-StateValue 'manualNotes' $null
        $state.manualNotes = $otherNotes + [pscustomobject]@{ id = $Id; text = ($script:InstallAttempts -join "`n") }
    }

    Save-State $state

}

# What setup tried for a checklist item, ready to add to the end of its text. Empty when there is nothing to say.
function Get-ManualNote {

    param([string]$Id)

    $note = @($state.manualNotes | Where-Object { $_ -and $_.id -eq $Id }) | Select-Object -Last 1

    if (-not $note) {
        return ''
    }

    return "`n`nWhat setup tried:`n$($note.text)"

}

function Install-Group {

    param([string[]]$Ids)

    $skip = @((Get-Selection).skipApps)

    foreach ($id in $Ids) {

        $app = $apps | Where-Object { $_.id -eq $id }

        if ($skip -contains $id) {
            Write-Log "Skipped by choice: $($app.name)"
            continue
        }

        Set-Status -Stage $script:StageTitle -Step "Installing $($app.name)"

        $installResult = Install-App -App $app -UsbRoot $usb -HasWinget $script:HasWinget -TimeoutMinutes $timeout -BoardPath ([string](Get-BoardPath))

        if ($installResult -eq 'manual') {
            Add-ManualItem $id
        }

        if ($installResult -eq 'failed') {
            Add-Failure $state "App not installed: $($app.name)" -Why $script:InstallAttempts -Fix "Install $($app.name) yourself, from its maker's site or the Microsoft Store.", "For the next PC, put its installer in Library\Apps\$id on the setup drive, so it installs without a download."
        }

    }

    Close-InstalledAppWindows

}

# Some installers open their app when they finish, often full screen (Spotify, EA app, G HUB, PowerToys, Opera, Camera Hub). The install is complete by then, so the window is closed the way its X button would close it. apps.json names the program as "closeWindow".
function Close-InstalledAppWindows {

    foreach ($appWithWindow in @($apps | Where-Object { $_.closeWindow })) {

        foreach ($processName in ([string]$appWithWindow.closeWindow -split '\|')) {
            Get-Process -Name $processName -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne [IntPtr]::Zero } | ForEach-Object { [void]$_.CloseMainWindow() }
        }
    }

}

function Get-KeepRegex {

    $keep = @('SecurityHealth', 'RtkAud', 'Realtek')

    $selection = Get-Selection

    # The selected RGB apps, and every other selected app that has a "keep" rule (Fan Control, Riot Vanguard and the EA app).
    foreach ($app in @($apps | Where-Object { $_.keep })) {

        $isSelected = if ($app.group -eq 'rgb') {
            @($selection.rgb) -contains $app.id
        }
        else {
            @($selection.skipApps) -notcontains $app.id
        }

        if ($isSelected) {
            $keep += $app.keep
        }
    }

    return ($keep -join '|')
}

function Restart-Explorer {

    Get-Process explorer -ErrorAction SilentlyContinue | Stop-Process -Force

}

function Step-Collect {

    if (-not $usb) {
        # Without the drive, setup cannot start, so it stops opening at sign-in (a PC that left the shop mid-setup would show this at every sign-in).
        Unregister-ScheduledTask -TaskName 'PCSetup' -Confirm:$false -ErrorAction SilentlyContinue
        throw 'The setup drive was not found. Setup reads its apps and drivers from the USB drive, and no drive with a PCSetup folder is plugged in. Setup will not open at sign-in again. To set this PC up, plug the setup drive in (try another USB port if it is already plugged in) and run PC Setup.cmd on it.'
    }

    $hw = Get-HardwareReport
    # The board list comes from the folders on the drive, so boards added to or removed from the drive since it was built are already included.
    $catalog = @(Get-BoardCatalog $usb)
    $best = Get-BoardBest $hw.boardMaker $hw.boardName $catalog
    $vendorKey = Get-VendorKey $hw.boardMaker
    $rules = Read-Config 'rgb-detect.json'
    $rgb = Get-RgbSuggestions $hw.usbIds $vendorKey $hw.ramParts $rules
    $why = Get-RgbReasons $hw.usbIds $vendorKey $hw.ramParts $rules

    foreach ($rgbApp in $why.Keys) {
        Write-Log "RGB suggested: $rgbApp ($($why[$rgbApp]))"
    }
    $platform = Get-PlatformWarnings $hw

    $wifiFile = Join-Path $usb 'PCSetup\config\wifi.json'

    Connect-BeforeSetup -MatchedBoard (Get-BoardMatch $hw.boardMaker $hw.boardName $catalog) -WifiFile $wifiFile

    $sel = Show-SetupForm -Hw $hw -Catalog $catalog -Apps $apps -RgbSuggested $rgb -RgbReasons $why -BoardBest $best -Customer $env:USERNAME -UsbRoot $usb -Platform $platform
    
    if (-not $sel) {
        throw 'The setup window was closed before Start setup was clicked, so nothing was installed or changed. To start again, sign out of Windows and back in, or run PC Setup.cmd on the setup drive.'
    }
    
    if ($sel.remember) {
        Save-ConnectedWifi $wifiFile
    }
    else {
        Remove-Item -LiteralPath $wifiFile -Force -ErrorAction SilentlyContinue
    }

    Set-StateValue 'productKey' $sel.productKey
    
    $sel.productKey = ''
    $state.selection = $sel
    
    Save-State $state
    
    if ($sel.timeZone -and $sel.timeZone -ne (Get-TimeZone).Id) {
        try {
            Set-TimeZone -Id $sel.timeZone -ErrorAction Stop
            Write-Log "Time zone set to $($sel.timeZone)"
        }
        catch {
            Add-Failure $state "Time zone not set to $($sel.timeZone)" -ErrorRecord $_ -Why 'Windows refused the change, so the clock may show the wrong time.' -Fix 'Set it in Settings > Time & language > Date & time.'
        }
    }

}

# Before the setup window: with no internet, installs network drivers and joins the Wi-Fi network remembered on the USB, so the technician can connect in Windows if that was not enough.
function Connect-BeforeSetup {

    param($MatchedBoard, [string]$WifiFile)

    if (Test-Internet) {
        return
    }

    Set-Status -Stage 'Starting' -Step 'Installing network drivers'

    # The universal pack is loose INFs that need no extracting, so it goes first.
    $universalFolder = Join-Path $usb 'Installers\Universal'

    if (Test-Path -LiteralPath $universalFolder) {
        Write-Log "Early network drivers: $(Install-NetworkDrivers $universalFolder)"
        Wait-WifiAdapter
    }

    # Setup cannot start without internet when the chosen apps need it, so the board's own drivers are tried too. They are unpacked to a temporary folder because the technician may still pick another board.
    if ($MatchedBoard -and -not (Get-WifiAdapters) -and -not (Test-Internet)) {

        $earlyFolder = Join-Path $script:Work 'early-network'

        [void](Copy-BoardDrivers -BoardPath @((Join-Path (Get-LibraryFolder $usb) ($MatchedBoard.folder -replace '/', '\')), (Join-Path (Join-Path $usb 'Installers\Boards') ($MatchedBoard.folder -replace '/', '\'))) -Dest $earlyFolder -SevenZip $sevenZip)
        Write-Log "Early network drivers from the board's folder: $(Install-NetworkDrivers $earlyFolder)"
        Remove-Item -LiteralPath $earlyFolder -Recurse -Force -ErrorAction SilentlyContinue
        Wait-WifiAdapter
    }

    # A driver can be missed when only the ones that name this PC's hardware are installed, so with still no network, every one in the pack is tried. This takes 4 to 9 minutes.
    if ((Test-Path -LiteralPath $universalFolder) -and -not (Get-WifiAdapters) -and -not (Test-Internet)) {
        Set-Status -Stage 'Starting' -Step 'Trying every network driver on the drive (up to 9 minutes)'
        Write-Log "Early network drivers, all of them: $(Install-NetworkDrivers $universalFolder -All)"
        Wait-WifiAdapter
    }

    Write-Log "Network adapters: $((Get-NetAdapter -ErrorAction SilentlyContinue | ForEach-Object { "$($_.InterfaceDescription) ($($_.Status))" }) -join ', ')"
    Write-Log "Wi-Fi adapter present: $([bool](Get-WifiAdapters))"

    if ((Test-Path -LiteralPath $WifiFile) -and (Get-WifiAdapters) -and -not (Test-Internet)) {

        Set-Status -Stage 'Starting' -Step 'Connecting to the remembered Wi-Fi network'

        try {
            [void](Connect-SavedWifi (Read-Json $WifiFile))
        }
        catch {
            Write-Log "Remembered Wi-Fi network could not be used: $($_.Exception.Message)" 'WARN'
        }
    }

}

# A new driver's adapter takes a few seconds to appear.
function Wait-WifiAdapter {

    for ($attempt = 0; $attempt -lt 20; $attempt++) {
        if (Get-WifiAdapters) {
            return
        }

        Start-Sleep -Seconds 1
    }

}

function Step-Network {

    $selection = Get-Selection
    $board = Get-BoardPath

    if ($board) {

        Set-Status -Stage $script:StageTitle -Step 'Copying and extracting newest motherboard drivers'

        # Extra drivers downloaded from the vendor for boards whose Library folder is incomplete.
        $extra = Join-Path (Join-Path $usb 'Installers\Boards') (($selection.board) -replace '/', '\')
        [void](Copy-BoardDrivers -BoardPath @($board, $extra) -Dest $downloads -SevenZip $sevenZip)

        Set-Status -Stage $script:StageTitle -Step 'Installing network drivers'
        Write-Log "Network drivers found: $(Install-NetworkDrivers $downloads)"

        Start-Sleep -Seconds 10

    }

    # Boards without a folder (or whose folder lacks the right network driver) get the universal pack: the newest Intel, Realtek, MediaTek and Qualcomm network drivers from every board in the library.
    $uni = if ($usb) {
        Join-Path $usb 'Installers\Universal'
    }
    else {
        $null
    }

    if ($uni -and (Test-Path -LiteralPath $uni) -and -not (Test-Internet)) {
        Set-Status -Stage $script:StageTitle -Step 'Installing universal network drivers'
        Write-Log "Universal network drivers found: $(Install-NetworkDrivers $uni)"
        Start-Sleep -Seconds 10
    }

    if (Test-Internet) {
        Write-Log 'Internet already available'
        return
    }

    # Installing a network driver can drop the connection; Windows reconnects by itself within a minute.
    while ($selection.needsInternet) {

        Set-Status -Stage $script:StageTitle -Step 'Waiting for the internet connection'

        for ($attempt = 0; $attempt -lt 12; $attempt++) {
            if (Test-Internet) {
                return
            }

            Start-Sleep -Seconds 5
        }

        if ([System.Windows.MessageBox]::Show("The internet connection was lost.`n`nSetup waited one minute and still could not reach the internet. Installing a network driver can cut the connection, and it does not always come back by itself.`n`nTo reconnect: plug in an Ethernet cable, or join Wi-Fi from the taskbar. Then click Yes to carry on.`n`nClick No to continue offline. Apps with no installer on the setup drive and Windows updates are then skipped, and listed at the end.", 'Internet needed', 'YesNo', 'Warning') -ne 'Yes') {
            break
        }
    }

    Add-Failure $state 'Setup continued without internet' -Why 'This PC could not reach the internet, so apps with no installer on the setup drive and the newest Windows updates were skipped.' -Fix 'Connect this PC with an Ethernet cable or Wi-Fi. If Windows shows no networks, its network driver is missing: see the devices without a driver at the end of the report.', 'Then run Windows Update, and install the missing apps listed in the report.'

}

function Step-Debloat {

    Set-Status -Stage $script:StageTitle -Step 'Removing unwanted Windows apps'
    Set-MachineTweaks
    Set-UserTweaks
    Remove-Bloat
    Remove-OneDrive

}

function Step-CoreApps {

    $script:HasWinget = (Test-Internet) -and (Initialize-Winget)
    Install-Group @($apps | Where-Object { $_.group -eq 'core' } | ForEach-Object { $_.id })
}

function Step-Drivers {
    
    $folders = if (Test-Path $downloads) {
        @(Get-ChildItem -LiteralPath $downloads -Directory)
    }
    else {
        @()
    }

    $chip = Get-GenericChipset $usb

    $skip = if ($chip) {
        @($chip.skip)
    }
    else {
        @()
    }

    $folderNumber = 0

    foreach ($driverFolder in $folders) {

        $folderNumber++

        # Folder count goes in the text; the bar keeps showing overall setup progress.
        Set-Status -Stage $script:StageTitle -Step "Driver $folderNumber of $($folders.Count): $($driverFolder.Name)"

        [void](Install-InfFolder $driverFolder.FullName)

        Install-VendorInstallers -Folder $driverFolder.FullName -TimeoutMinutes $timeout -Skip $skip

    }

    if ($chip) {

        Set-Status -Stage $script:StageTitle -Step "$($chip.vendor) chipset $($chip.version)"
        $code = Invoke-Installer -File $chip.file -Arguments $chip.args -TimeoutMinutes $timeout

        if ($code -ne 0 -and $code -ne 3010) {

            # AMD's installer returned 2 on a real build while installing fine; check what is actually installed.
            $inst = @(Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue |
                Where-Object { $_.DisplayName -match "^$($chip.vendor) Chipset" } | Select-Object -First 1)

            if ($inst.Count) {
                Write-Log "$($chip.vendor) chipset installer exit $code, but $($inst[0].DisplayName) $($inst[0].DisplayVersion) is installed" 'WARN'
            }

            else {
                Add-Failure $state "$($chip.vendor) chipset software $($chip.version) did not install" -Why $script:LastRunResult, 'It is also not in Windows'' list of installed programs.' -Fix "Run $($chip.file) yourself, or download the chipset software from $($chip.vendor)'s site."
            }
        }

    }

    # Any device still without a driver (or no board folder at all): the universal pack. Windows only installs a driver where one of its device IDs matches, so the rest are just staged.
    $uni = if ($usb) {
        Join-Path $usb 'Installers\Universal'
    }
    else {
        $null
    }

    $missing = @(Get-ProblemDevices)

    if ($uni -and (Test-Path -LiteralPath $uni) -and (-not (Get-BoardPath) -or $missing.Count)) {

        Set-Status -Stage $script:StageTitle -Step "Universal drivers ($($missing.Count) device(s) without a driver)"

        [void](Install-InfFolder $uni)

        Write-Log "Universal pack applied; devices still without a driver: $(@(Get-ProblemDevices).Count)"
    }

}

function Step-Gpu {

    $selection = Get-Selection
    Set-Status -Stage $script:StageTitle -Step "$($selection.gpu) driver"

    $gpuResult = Install-GpuPackage -Vendor $selection.gpu -UsbRoot $usb -Settings $settings -SevenZip $sevenZip -TempDir (Join-Path $script:Work 'gpu')
    Remove-Item (Join-Path $script:Work 'gpu') -Recurse -Force -ErrorAction SilentlyContinue

    if ($gpuResult -eq 'manual') {
        Add-ManualItem 'gpu'
    }

    # A failed driver also goes on the "Your turn" checklist, so it is seen during setup and not only in the report at the end.
    if ($gpuResult -eq 'failed') {
        Add-Failure $state "GPU driver did not install: $($selection.gpu)" -Why $script:InstallAttempts -Fix 'Check Device Manager > Display adapters first, since Windows Update may have installed a driver since.', "If it hasn't, install the right driver from the maker's site.", 'GTX 900 and 10 series cards need a 580-series driver. Put one in Installers\NVIDIA-Legacy on the setup drive and setup uses it by itself.'
        Add-ManualItem 'gpu'
    }
}

function Step-OtherApps {

    $selection = Get-Selection

    if (-not $script:HasWinget) {
        $script:HasWinget = (Test-Internet) -and (Initialize-Winget)
    }

    $ids = @($apps | Where-Object { $_.group -in 'gaming', 'utility' } | ForEach-Object { $_.id })

    if ($selection.ryzen) {
        $ids += 'ryzenmaster'
    }

    if ($selection.xtu) {
        $ids += 'xtu'
    }

    if ($selection.samsung) {
        $ids += 'magician'
    }

    Install-Group ($ids + @($selection.rgb))
    Disable-BonjourWarning

}

function Step-Personalize {

    $selection = Get-Selection

    Set-Status -Stage $script:StageTitle -Step 'Theme, Start folders, startup apps'

    Set-DarkTheme

    # Windows that opened after the last app finished installing.
    Close-InstalledAppWindows

    Write-Log (Set-BestDisplayMode)

    New-StartFolders

    Clear-Desktops

    Disable-StartupApps (Get-KeepRegex)

    Set-Status -Stage $script:StageTitle -Step 'Formatting blank drives'

    if (@($selection.disks).Count) {
        foreach ($failedDisk in @(Format-BlankDisks @($selection.disks))) {
            Add-Failure $state "Disk $($failedDisk.number) could not be formatted" -ErrorRecord $failedDisk.error -Fix "Right-click the Start button, open Disk Management and look for Disk $($failedDisk.number). Check that it really is empty, then create a partition on it there.", 'If it is not listed, check its cables or that it is fully seated in its slot.'
        }
    }
    
    Set-Status -Stage $script:StageTitle -Step 'Game Mode, power mode, PC name'

    Set-BestPerformance

    try {
        Rename-Computer -NewName $selection.pcName -Force -WarningAction SilentlyContinue -ErrorAction Stop
    }
    catch {
        Add-Failure $state "PC name not changed to $($selection.pcName)" -ErrorRecord $_ -Why "Windows refused the new name, so the PC is still called $env:COMPUTERNAME." -Fix 'Rename it in Settings > System > About > Rename this PC.'
    }

    & w32tm.exe /resync /force 2>&1 | Out-Null
    
    if ($state.productKey) {

        Set-Status -Stage $script:StageTitle -Step 'Activating Windows'
        $ok = Set-WindowsKey $state.productKey

        Set-StateValue 'productKey' ''
        # The report shows whether the key the PC builder entered actually activated Windows.
        $activationResult = if ($ok) {
            'activated with the key you entered'
        }
        else {
            'FAILED with the key you entered'
        }

        Set-StateValue 'activation' $activationResult

        if (-not $ok) {
            $script:InstallAttempts = @("Windows' answer: $script:LastActivationError")
            Add-ManualItem 'activation'
        }

        Save-State $state

    }

    Restart-Explorer

}

function Invoke-Updates {

    $limit = if ($settings.updatePassTimeoutMinutes) {
        [int]$settings.updatePassTimeoutMinutes
    }
    else {
        90
    }

    return (Install-AllUpdates -MaxPasses ([int]$settings.updatePasses) -PassTimeoutMinutes $limit `
            -OnProgress {
                param($message)
                Set-Status -Stage $script:StageTitle -Step $message
            } -OnFailure {
                param($message, $reasons, $fixes)
                Add-Failure $state $message -Why $reasons -Fix $fixes
            })

}

function Step-Updates {

    [void](Invoke-Updates)

}

# Final process step. Tasks that require manual intervention are handled by the user.
function Step-Manual {

    param([switch]$Late)

    $selection = Get-Selection
    $skip = @($selection.skipApps)
    $items = New-Object System.Collections.ArrayList

    # Which built-in checklist steps are shown (settings.json "checklist"; the Shop settings window can turn them off). A step that is not listed is shown.
    $checklist = $settings.checklist

    if (-not $checklist) {
        $checklist = [pscustomobject]@{}
    }

    if ($skip -notcontains 'malwarebytes' -and $checklist.malwarebytes -ne $false) {
        [void]$items.Add(@{ title = 'Malwarebytes'; text = "Start the free trial, then open Settings and turn off Usage and threat statistics. Under Notifications, have them close after 10 seconds and turn off Trusted Advisor recommendations, New features and changes, and promotions. Then run the first scan."; buttons = @(@{ label = 'Open Malwarebytes'; action = { Start-Process "$env:ProgramFiles\Malwarebytes\Anti-Malware\Malwarebytes.exe" } }) })
    }
    
    if ($checklist.defenderScan -ne $false) {
        [void]$items.Add(@{ title = 'Windows Defender periodic scanning'; text = "Status now: $(Enable-DefenderPeriodicScan)`nIf it isn't on, go to Virus and threat protection > Microsoft Defender Antivirus options and turn on Periodic scanning. Turning off 'Always register Malwarebytes in the Windows Security Center' keeps Defender fully on."; buttons = @(@{ label = 'Open Windows Security'; action = { Start-Process 'windowsdefender://threat' } }) })
    }
    
    # Optional: a text file in the Library holding your 3DMark key (settings.json: threeDMarkKeyFile). Without it there is no copy button.
    # The path may hold wildcards (for example Benchmarks/*/3DM-*.txt), so a key kept in the file's name never has to be typed into the settings.
    $keyFile = if ($usb -and $settings.threeDMarkKeyFile) {
        Get-Item -Path (Join-Path (Get-LibraryFolder $usb) (([string]$settings.threeDMarkKeyFile) -replace '/', '\')) -ErrorAction SilentlyContinue | Select-Object -First 1
    }

    $copyKey = {
        $licenseKey = (Get-Content -LiteralPath $keyFile.FullName -Raw).Trim()

        if (-not $licenseKey) {
            $licenseKey = $keyFile.BaseName
        }

        Set-Clipboard -Value $licenseKey
    }.GetNewClosure()
    $mark3 = @(@{ label = 'Open 3DMark'; action = { Start-Process "$env:ProgramFiles\UL\3DMark\3DMark.exe" } })
    
    if ($keyFile) {
        $mark3 = @(@{ label = 'Copy license key'; action = $copyKey }) + $mark3
    }

    if ($skip -notcontains '3dmark' -and $checklist.threeDMark -ne $false) {
        [void]$items.Add(@{ title = '3DMark'; text = 'Paste the license key and install Steel Nomad from the DLC list. Run the Steel Nomad benchmark, then its Stress Test, which passes at 97% frame rate stability or more. Both results go on the build sheet. When you''re done, unregister the key on 3DMark''s options page so your licence doesn''t ship with the PC.'; buttons = $mark3 })
    }
    
    $pct = if ($null -ne $selection.opPercent) {
        [int]$selection.opPercent
    }
    else {
        10
    }
    
    # Over-provisioning is still set when the shop turns this checklist step off; only the step is left out.
    $showOverProvisioning = $checklist.samsungOverProvisioning -ne $false

    if ($selection.samsung -and $pct -eq 0) {
        if ($showOverProvisioning) {
            [void]$items.Add(@{ title = 'Samsung over-provisioning'; text = 'Over-provisioning was left off, as chosen in the setup window.'; buttons = @() })
        }
    }
    elseif ($selection.samsung) {
        
        $op = Set-SamsungOverProvisioning -Fraction ($pct / 100)

        $opText = if ($op.ok) {
            "Over-provisioning was set by setup:`n$($op.lines -join "`n")`nOpen Magician only if you want to confirm it."
        }
        else {
            "Setup could not finish over-provisioning:`n$($op.lines -join "`n")`nTurn it on in Magician under Over Provisioning > Set."
        }

        if ($showOverProvisioning) {
            [void]$items.Add(@{ title = 'Samsung over-provisioning'; text = $opText; buttons = @(@{ label = 'Open Magician'; action = { Start-Process "$env:ProgramFiles\Samsung\Samsung Magician\SamsungMagician.exe" } }) })
        }
    }
    
    $zen = Find-Tool $usb 'ZenTimings' 'ZenTimings.exe'
    if ($zen -and $checklist.zenTimings -ne $false -and (Get-CimInstance Win32_Processor | Select-Object -First 1).Manufacturer -match 'AMD') {
        $parts = (@(Get-CimInstance Win32_PhysicalMemory | ForEach-Object { ([string]$_.PartNumber).Trim() }) | Select-Object -Unique) -join ', '
        $runZen = { Start-Process $zen.FullName }.GetNewClosure()
        [void]$items.Add(@{ title = 'RAM timings (ZenTimings)'; text = "Check the memory runs at its rated EXPO speed and timings. Kit: $parts. On G.Skill parts the number after J or C is the CAS latency (F5-6000J3038... = 6000 MT/s, CL30). If ZenTimings shows a slower speed or looser timings, turn on EXPO in the BIOS."; buttons = @(@{ label = 'Open ZenTimings'; action = $runZen }) })
    }
    
    if ($checklist.chromeDefault -ne $false -and $skip -notcontains 'chrome' -and -not (Test-ChromeDefault)) {
        [void]$items.Add(@{ title = 'Chrome default apps'; text = 'Could not confirm Chrome as default. Click Set default, and set .pdf to Chrome.'; buttons = @(@{ label = 'Open default apps'; action = { Start-Process 'ms-settings:defaultapps?registeredAppUser=Google%20Chrome' } }) })
    }
    
    foreach ($id in @($state.manual | Select-Object -Unique)) {

        if ($id -eq 'activation') {
            [void]$items.Add(@{ title = 'Windows activation'; text = ('The Windows key from the setup window was not accepted. Enter it in Settings > Activation > Change product key. If it''s a Pro key, that also upgrades Windows.' + (Get-ManualNote $id)); buttons = @(@{ label = 'Open activation'; action = { Start-Process 'ms-settings:activation' } }) })
            continue
        }

        if ($id -eq 'gpu') {
            $gp = if ($selection.gpu -eq 'INTEL') {
                $settings.gpu.intel
            }
            else {
                $settings.gpu.amd
            }

            $url = if ($selection.gpu -eq 'INTEL') {
                'https://www.intel.com/content/www/us/en/download/785597/intel-arc-iris-xe-graphics-windows.html'
            }
            elseif ($selection.gpu -eq 'NVIDIA') {
                'https://www.nvidia.com/en-us/drivers/'
            }
            else {
                'https://www.amd.com/en/support/download/drivers.html'
            }

            $gpuInstaller = Get-ChildItem -Path (Join-Path $usb ($gp -replace '/', '\')) -ErrorAction SilentlyContinue | Where-Object { $_.Name -notlike "._*" } | Select-Object -First 1
            $run = {
                if ($gpuInstaller) {
                    Start-Process $gpuInstaller.FullName
                }
                else {
                    Start-Process $url
                }
            }.GetNewClosure()
            # NVIDIA only lands here when the driver on the drive failed, so its installer is not offered again.
            if ($selection.gpu -eq 'NVIDIA') {
                $gpuInstaller = $null
                $gpuText = "The NVIDIA driver on the drive did not install. It may not support this card. Check Device Manager first, since Windows Update may already have installed a driver. If it hasn't, download the right one from NVIDIA. GTX 900 and 10 series cards need a 580-series driver, and setup will use one automatically if you put it in Installers\NVIDIA-Legacy on the drive."
                $gpuButton = 'Open NVIDIA drivers'
            }
            else {
                $gpuText = "$($selection.gpu) needs a click-through install. Windows Update may already have installed a driver. Check Device Manager > Display adapters first."
                $gpuButton = 'Run installer'
            }

            [void]$items.Add(@{ title = 'GPU driver'; text = ($gpuText + (Get-ManualNote $id)); buttons = @(@{ label = $gpuButton; action = $run }) })
            continue
        }

        $app = $apps | Where-Object { $_.id -eq $id }
        $file = Find-AppInstaller $app $usb

        # A PC with no matching motherboard folder has no board path; Get-ChildItem would stop the whole checklist on a null path.
        $boardPath = Get-BoardPath

        if (-not $file -and $app.boardFile -and $boardPath) {
            $boardInstaller = Get-ChildItem -LiteralPath $boardPath -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -match $app.boardFile -and $_.Name -notlike "._*" } | Select-Object -First 1

            if ($boardInstaller) {
                $file = $boardInstaller.FullName
            }
        }
        
        # Apps with no offline copy and no winget package open their official download page instead.
        if (-not $file -and $app.url) {
            $page = [string]$app.url
            $open = { Start-Process $page }.GetNewClosure()
            [void]$items.Add(@{ title = $app.name; text = ("Download it from the maker's site and install it. Setup could not install it by itself." + (Get-ManualNote $id)); buttons = @(@{ label = 'Open download page'; action = $open }) })
            continue
        }

        $run = { Start-Process $file }.GetNewClosure()

        [void]$items.Add(@{ title = $app.name; text = ('This installer needs you to click through it.' + (Get-ManualNote $id)); buttons = @(@{ label = 'Run installer'; action = $run }) })
    
    }

    if (-not (Get-Process explorer -ErrorAction SilentlyContinue)) {
        Start-Process explorer.exe
    }

    $intro = if ($Late) {
        'Updates and restarts are done. Do the steps below, tick them off, then click Continue to finish setup.'
    }
    else {
        'Automatic setup is paused for the steps below. Tick them off as you go. Setup continues with Windows updates and one restart when you click Continue.'
    }
    
    Show-Checklist -Title 'Your turn' -Intro $intro -Items $items
    
    Disable-StartupApps (Get-KeepRegex)
    
    New-StartFolders
    
    Clear-Desktops
}

function Step-Restart {

    $winlogonKey = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'

    Set-ItemProperty -LiteralPath $winlogonKey -Name 'AutoAdminLogon' -Value '1'
    Set-ItemProperty -LiteralPath $winlogonKey -Name 'DefaultUserName' -Value $env:USERNAME
    Set-ItemProperty -LiteralPath $winlogonKey -Name 'DefaultPassword' -Value ''

}

function Step-Stress {

    $selection = Get-Selection

    if ($selection.stress -eq $false) {
        Write-Log 'Stress test skipped by choice'
        return
    }

    # A PC that crashes or restarts mid-test comes back here at logon; record it once instead of looping.
    if ($state.stressStarted) {

        $stressResult = [pscustomobject]@{ ran = $true; passed = $false; minutes = 0; benchSeconds = $null; benchSize = ''; lines = @('Stress tests FAILED: the PC crashed or restarted during the CPU or GPU test. Check the cooling, RAM/EXPO settings, GPU power cables and power supply') }
        
        Set-StateValue 'stress' $stressResult
        Add-Failure $state 'Stress tests FAILED: the PC crashed or restarted during the CPU or GPU test' -Why (@('The test was started, and then setup started up again without the test having finished. Only a crash, a restart or a power loss does that.') + @((Get-StabilityEvents).details)) -Fix 'Check the CPU cooler and the graphics card''s power cables, and that the power supply is big enough.', 'In the BIOS, turn off EXPO/XMP and any overclock or undervolt.', 'Then run the CPU and GPU stress tests again from the toolbox.'

        return
    }

    Set-StateValue 'stressStarted' $true
    Save-State $state

    $st = $settings.stress

    $min = if ($selection.stressMinutes) {
        [int]$selection.stressMinutes
    }
    elseif ($st.minutes) {
        [int]$st.minutes
    }
    else {
        10
    }

    $drop = if ($st.clockDropFail) {
        [double]$st.clockDropFail
    }
    else {
        0.15
    }

    $warn = if ($st.tempWarnC) {
        [double]$st.tempWarnC
    }
    else {
        90
    }

    $num = {
        param($value, $fallback)

        if ($value) {
            [double]$value
        }
        else {
            $fallback
        }
    }
    $progress = {
        param($message)
        Set-Status -Stage $script:StageTitle -Step $message
    }

    Set-Status -Stage $script:StageTitle -Step 'Starting temperature sensors'
    $sensorNote = Initialize-Sensors $usb
    Write-Log $sensorNote

    # Scores first, on a cool PC: Cinebench, then SSD speed.
    Set-Status -Stage $script:StageTitle -Step 'CPU score (Cinebench 2026, a few minutes)'

    # Offline. Windows hasn't downloaded the root certificates Cinebench needs to verify its own libraries so it reports itself as broken. Skip it rather than show that error.
    $cb = if (Test-Internet) {
        Invoke-Cinebench $usb
    }
    else {
        [pscustomobject]@{ score = $null; line = 'Cinebench: skipped because the PC is offline (it needs Windows root certificates that download on first use)' }
    }
    
    Set-Status -Stage $script:StageTitle -Step 'SSD speed test (DiskSpd)'
    $disk = Invoke-DiskSpeed -UsbRoot $usb -ReadWarnMBps (& $num $st.nvmeReadWarnMBps 1500)
    $stressResult = Invoke-StressTest -UsbRoot $usb -Minutes $min -ClockDropFail $drop -TempWarnC $warn -CpuTempWarnC (& $num $st.cpuTempWarnC 95) -OnProgress $progress
    $stressResult | Add-Member -NotePropertyName 'sensors' -NotePropertyValue $sensorNote -Force
    Set-StateValue 'stress' $stressResult

    if ($stressResult.ran -and -not $stressResult.passed) {
        Add-Failure $state 'CPU and RAM stress test FAILED' -Why (@($stressResult.lines) -replace '^FAIL ', 'FAILED: ') -Fix 'Check the CPU cooler: its mount, the thermal paste, the plastic film on its base and the fans.', 'In the BIOS, turn off EXPO/XMP and any overclock or undervolt, then run the test again from the toolbox. If it passes, the memory speed was too high.', 'Full results: C:\ProgramData\PCSetup\logs\ycruncher-stress.txt'
    }
    elseif (-not $stressResult.ran -and -not $stressResult.missing) {
        Add-Failure $state 'CPU and RAM stress test did not run' -Why $stressResult.lines -Fix 'Run it again from the toolbox. If it fails again, rebuild the test tools on the drive (make-usb tools).'
    }
    elseif (-not $stressResult.ran) {
        # y-cruncher is optional, so a drive without it is noted in the report and does not hold back the build sheet.
        Write-Log "Stress test did not run: $($stressResult.lines -join '. ')"
    }

    Set-StateValue 'cinebench' $cb
    Set-StateValue 'disk' $disk
    Save-State $state

    if ($selection.gpu -ne 'NONE') {

        $gpuResult = Invoke-GpuStress -UsbRoot $usb -Minutes ([int](& $num $st.gpuMinutes 5)) -GpuWarnC (& $num $st.gpuTempWarnC 85) -HotWarnC (& $num $st.gpuHotspotWarnC 100) -OnProgress $progress
        
        Set-StateValue 'gpuStress' $gpuResult

        if ($gpuResult.ran -and -not $gpuResult.passed) {
            Add-Failure $state 'GPU stress test FAILED' -Why (@($gpuResult.lines) -replace '^FAIL ', 'FAILED: ') -Fix 'Check that the graphics card is fully seated and that every power cable is pushed in, with one cable per socket.', 'Remove any GPU overclock and install the newest graphics driver.', 'Then run the GPU stress test again from the toolbox.'
        }
        elseif (-not $gpuResult.ran -and -not $gpuResult.missing) {
            Add-Failure $state 'GPU stress test did not run' -Why (@($gpuResult.lines) -replace '^FAIL ', '') -Fix 'Run it again from the toolbox. If it fails again, rebuild the test tools on the drive (make-usb tools).'
        }
        
        Save-State $state

    }

    # Fan Control reads sensors through PawnIO. The driver stays when Fan Control was installed.
    Close-Sensors -UsbRoot $usb -KeepPawnIO (@($selection.skipApps) -notcontains 'fancontrol')

}

function Step-PostUpdates {

    return (Invoke-Updates)
}

# What must happen on every PC before it leaves the shop, even when another part of the last step fails.
# It turns off automatic sign-in, stops setup opening at sign-in, puts the sleep settings back and removes the Windows key from the saved state.
function Complete-Setup {

    $winlogonKey = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'

    Set-ItemProperty -LiteralPath $winlogonKey -Name 'AutoAdminLogon' -Value '0'
    Remove-ItemProperty -LiteralPath $winlogonKey -Name 'DefaultPassword' -ErrorAction SilentlyContinue

    Unregister-ScheduledTask -TaskName 'PCSetup' -Confirm:$false -ErrorAction SilentlyContinue

    & powercfg.exe /change standby-timeout-ac 30
    & powercfg.exe /change monitor-timeout-ac 15

    Set-Status -Stage 'EXIT' -Step ''

    # The backup copy of the state can hold the key too.
    Set-StateValue 'productKey' ''
    Save-State $state
    Remove-Item -LiteralPath "$script:StateFile.bak" -Force -ErrorAction SilentlyContinue

}

# Forgets Wi-Fi networks unless the box in the setup window was unticked. Any that Windows would not forget go on the list of problems.
function Clear-SetupWifi {

    # Only an unticked box keeps the networks, so a build started by an older version still forgets them.
    if ((Get-Selection).forgetWifi -eq $false) {
        Write-Log 'Wi-Fi networks kept on this PC, as chosen in the setup window'
        return
    }

    foreach ($keptNetwork in @(Remove-AllWifi -Keep @(([string]$state.wifiToKeep) -split "`n"))) {

        $wifiProblem = "Wi-Fi network not forgotten: $keptNetwork"

        # When the last step fails, this runs a second time.
        if (@($state.failures | ForEach-Object { Get-ProblemTitle $_ }) -notcontains $wifiProblem) {
            Add-Failure $state $wifiProblem -Why 'Windows did not remove it, so its password is still on this PC.' -Fix 'Open Settings > Network & internet > Wi-Fi > Manage known networks, and click Forget next to it.'
        }
    }

}

function Step-Finish {

    Step-Debloat

    Clear-Desktops

    # Again after the restarts, in case a graphics driver from Windows Update reset the mode.
    Write-Log (Set-BestDisplayMode)

    Set-Status -Stage $script:StageTitle -Step 'Cleaning up'

    Clear-SetupWifi

    # Re-applied after the restart so the setting is confirmed to have survived it.
    $defender = Enable-DefenderPeriodicScan

    if ($defender -notmatch 'periodic scanning setting: on') {
        Add-Failure $state 'Windows Defender periodic scanning could not be confirmed' -Why "Setup asked Windows to turn it on and checked again after the restart. Windows' answer: $defender" -Fix 'Open Windows Security > Virus & threat protection > Microsoft Defender Antivirus options, and turn on Periodic scanning.', 'If that option is missing, Defender is already the main antivirus and there is nothing to do.'
    }
    
    $problems = Get-ProblemDevices

    Remove-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\PolicyManager\current\device\Start' -Name 'ConfigureStartPins' -ErrorAction SilentlyContinue
    
    $selection = Get-Selection
    $brand = Get-Branding
    $pal = Get-Palette $brand
    $logoPath = Get-LogoPath $brand
    $oem = Get-BrandOem $brand
    if ($brand.company) {
        Set-Status -Stage $script:StageTitle -Step 'Adding your support details to Windows'

        try {
            Set-OemInfo -Oem $oem -LogoPath $logoPath -Background $pal.background
        }
        catch {
            Add-Failure $state 'Your support details were not added to Windows'' About page' -ErrorRecord $_ -Why 'Windows would not save your shop name, support details or logo.' -Fix 'Check that the logo in Shop settings opens as a picture. The PC works normally without these details.'
        }
    }

    $wu = 'Windows Update driver replacement: left on'

    if ($settings.blockWindowsUpdateDrivers) {
        $wu = if (Disable-WuDriverUpdates) {
            'Windows Update driver replacement: blocked (policy set)'
        }
        else {
            'Windows Update driver replacement: policy not confirmed'
        }
    }
    
    foreach ($missingApp in @(Get-MissingApps -Apps $apps -Selection $selection -InstalledNames (Get-InstalledAppNames))) {

        $missingText = "App not installed: $($missingApp.name)"

        # An install that failed outright is already on the list.
        if (@($state.failures | ForEach-Object { Get-ProblemTitle $_ }) -contains $missingText) {
            continue
        }

        $missingReason = 'Its installer said it worked, but the app is not in Windows'' list of installed programs or the Start menu.'

        if (@($state.manual) -contains $missingApp.id) {
            $missingReason = 'It was on the "Your turn" checklist to install by hand, and it is not in Windows'' list of installed programs or the Start menu.' + (Get-ManualNote $missingApp.id)
        }

        Add-Failure $state $missingText -Why $missingReason -Fix "Install $($missingApp.name) yourself, from its maker's site or the Microsoft Store. If it opens and works, ignore this."
    }

    $stab = Get-StabilityEvents

    if ($stab.crashes -gt 0) {
        Add-Failure $state "$($stab.crashes) unexpected restart(s) since Windows was installed" -Why (@('Windows logged that it started up without having shut down properly (event Kernel-Power 41). A crash, a power cut or holding the power button all cause this.') + @($stab.details)) -Fix 'If you held the power button or the power went out, ignore this.', 'Otherwise check the power supply cables, the RAM speed (EXPO/XMP) and the cooling, then run the stress tests again from the toolbox.'
    }
    
    $serials = @(Get-SerialNumbers)
    $mark = Get-3DMarkResult
    $stress = $state.stress
    $bench = [pscustomobject]@{ cinebench = $state.cinebench; disk = $state.disk; gpu = $state.gpuStress }
    $late = @(Get-FinishChecks)
    
    Set-Status -Stage $script:StageTitle -Step 'Checking drive health and the graphics card'
    $drives = @(Get-DriveHealth $settings.drive)

    foreach ($drive in $drives) {
        $late += @($drive.problems)
    }
    
    $gpuz = Invoke-Gpuz $usb
    # The NVIDIA driver check above already covers Resizable BAR on NVIDIA cards; GPU-Z adds AMD and Intel.
    $late += @($gpuz.problems | Where-Object { -not ($_ -match 'Resizable BAR' -and ($late -match 'Resizable BAR')) })

    foreach ($lateProblem in $late) {
        Add-Failure $state $lateProblem -Why 'Found by the hardware checks at the end of setup. The drive, graphics card and serial number sections of the report show everything that was measured.' -Fix 'Fix it as described above, then run the Health check in the toolbox to confirm.'
    }

    # True when every drive is healthy, false when any is not, and $null when no drive was checked.
    $drivesOk = if ($drives.Count) {
        -not @($drives | Where-Object { -not $_.ok }).Count
    }
    else {
        $null
    }

    $bench | Add-Member -NotePropertyName 'drivesOk' -NotePropertyValue $drivesOk -Force
    
    # The 3DMark key may still be on the clipboard from the checklist button.
    try {
        Add-Type -AssemblyName System.Windows.Forms
        [System.Windows.Forms.Clipboard]::Clear()
    }
    catch {
        Write-Log "Clipboard not cleared: $_" 'WARN'
    }
    
    # Kernel drivers from the test tools (PawnIO, InpOut64) never stay on the PC unless Fan Control needs PawnIO.
    $drv = @(Remove-TestDrivers -UsbRoot $usb -KeepPawnIO (@($selection.skipApps) -notcontains 'fancontrol'))

    foreach ($lateProblem in @($drv | Where-Object { $_ -match 'STILL' })) {
        Add-Failure $state $lateProblem -Why 'Setup uses this driver to read temperatures during the tests and removes it afterwards, but its uninstaller did not work.' -Fix 'Uninstall PawnIO in Settings > Apps > Installed apps.'
    }
    
    # LibreHardwareMonitor's files stay locked while this process runs; Windows deletes them at the next sign-in.
    $lhm = Join-Path $script:Work 'lhm'

    if (Test-Path $lhm) {
        Set-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce' -Name 'PCSetupCleanup' -Value "cmd.exe /c rd /s /q `"$lhm`""
    }
    
    $restore = 'Restore point: off in settings'

    if ($settings.restorePoint) {
        Set-Status -Stage $script:StageTitle -Step 'Creating the factory restore point'
        $restore = New-FactoryRestorePoint -Name $brand.restorePointName

        if ($restore -match 'FAILED') {
            Add-Failure $state 'The restore point was not created' -Why $restore -Fix 'Search for "Create a restore point" in the Start menu. Turn on protection for C: under Configure, then click Create.'
        }
    }
   
    $head = @("PC owner: $($selection.customer)", "Order: $($selection.orderNo)", "PC: $env:COMPUTERNAME", "Finished: $(Get-Date -Format 'yyyy-MM-dd HH:mm')", "Time zone: $((Get-TimeZone).Id)", "Setup version: $script:Version")
    
    if ($selection.notes) {
        $head += "Notes: $($selection.notes)"
    }

    # Activation is only recorded when a product key was entered on the order form.
    $activationLine = if ($state.activation) {
        $state.activation
    }
    else {
        'no key entered'
    }

    $head += "Windows activation: $activationLine"
    
    $checks = @($selection.checks | Where-Object { $_ })
    $head += @('', 'Build checks at start:')

    if ($checks.Count) {
        $head += $checks
    }
    else {
        $head += 'All passed'
    }

    $head += @('', 'Stress test:')

    if ($stress) {
        $head += @($stress.lines)

        # The y-cruncher run time doubles as a CPU score when the benchmark ran.
        if ($stress.benchSeconds) {
            $head += "CPU score: y-cruncher Pi $($stress.benchSize) in $($stress.benchSeconds) s"
        }
    }
    else {
        $head += 'Not run'
    }

    $head += @('', 'Build checks after drivers:')

    if ($late.Count) {
        $head += $late
    }
    else {
        $head += 'All passed (Resizable BAR on NVIDIA cards, monitor on the graphics card)'
    }

    $head += @('', 'Drives:')

    if ($drives.Count) {
        $head += @($drives | ForEach-Object { $_.line; $_.notes })
    }
    else {
        $head += 'No drive data'
    }

    $head += @('', $gpuz.line)
    
    $head += @('', 'Benchmarks and GPU test:')

    if ($stress -and $stress.sensors) {
        $head += $stress.sensors
    }

    # Each benchmark gets one line, or a "not run" line so the report always lists all of them.
    if ($bench.cinebench) {
        $head += $bench.cinebench.line
    }
    else {
        $head += 'Cinebench: not run'
    }

    if ($bench.disk) {
        $head += $bench.disk.line
    }
    else {
        $head += 'SSD speed: not run'
    }

    if ($bench.gpu) {
        $head += @($bench.gpu.lines)
    }
    else {
        $head += 'GPU stress test: not run'
    }

    if ($mark) {
        $head += "3DMark: score $($mark.score) ($($mark.scoreName)), stress test stability $($mark.stability)"
    }
    else {
        $head += '3DMark: no result found in Documents\3DMark'
    }

    $head += "Unexpected restarts since install: $($stab.crashes), hardware (WHEA) errors since install: $($stab.whea)"
    $head += @('', $restore, $wu) + $drv + @('', 'Serial numbers:') + @($serials | ForEach-Object { "$($_.item): $($_.serial)" })
    
    $report = $head + @('', $defender, '', 'Problems:')

    # Each problem runs over several lines, so they are split up (one line per item, as in the rest of the report) with a blank line after each.
    if (@($state.failures).Count) {
        $report += @($state.failures | ForEach-Object { ([string]$_ -split "`r?`n"); '' })
    }
    else {
        $report += 'None'
    }

    $report += @('', 'Devices without a working driver:')

    if (@($problems).Count) {
        $report += @($problems)
    }
    else {
        $report += 'None'
    }

    $reportFile = Join-Path $script:Work 'report.txt'
    $report | Set-Content -Path $reportFile -Encoding UTF8

    # Build sheet: HTML with the logo built in, printed to PDF.
    $pdf = $null
    
    try {
        Set-Status -Stage $script:StageTitle -Step 'Making the build sheet'
        Set-StateValue 'setupVersion' $script:Version
        Save-State $state   # the toolbox stamps rebuilt sheets with it
        
        $sheet = New-CustomerSheet -Selection $selection -State $state -Version $script:Version -Stress $stress -Bench $bench -Mark $mark -Serials $serials -Oem $oem
        $summary = $sheet.summary
        $html = $sheet.html
        $pdf = $sheet.pdf
        
        if (-not $pdf) {
            Add-Failure $state 'Build sheet PDF not created' -Why $script:PdfProblems -Fix "Open $html in Edge or Chrome, press Ctrl+P and choose Save as PDF."
        }
        elseif ($settings.welcomeOnDesktop -and -not @($state.failures).Count -and -not @($problems).Count) {
            Copy-Item -LiteralPath $pdf -Destination (Join-Path ([Environment]::GetFolderPath('Desktop')) (Split-Path -Leaf $pdf)) -Force
        }
        elseif ($settings.welcomeOnDesktop) {
            $report += ''
            $report += "The build sheet was not put on the desktop, because $(@($state.failures).Count) problem(s) and $(@($problems).Count) device(s) without a working driver need review (listed above). Fix them, then copy the sheet from the USB Reports folder"
            $report | Set-Content -Path $reportFile -Encoding UTF8

            # A note in the sheet's place, so a held-back sheet is noticed. Delete it once the problems are fixed and the sheet is copied over.
            $reviewNote = @('Setup finished, but the build sheet was held back until these are fixed:', '') + @($state.failures | ForEach-Object { ([string]$_ -split "`r?`n"); '' }) + @($problems) + @('', 'Then copy the sheet from the setup drive (PCSetup\Reports) to the desktop and delete this file.', "Full report: $reportFile")
            $reviewNote | Set-Content -Path (Join-Path ([Environment]::GetFolderPath('Desktop')) 'SETUP NEEDS REVIEW.txt') -Encoding UTF8
        }
    }
    catch {
        Add-Failure $state 'Build sheet not made' -ErrorRecord $_ -Fix 'Open PC Toolbox on the setup drive and click Rebuild build sheet.'
    }

    if (-not $pdf) {
        $report += @('Build sheet PDF: not created') + @($script:PdfProblems | Where-Object { $_ })
        $report | Set-Content -Path $reportFile -Encoding UTF8
    }
    
    if ($usb) {

        $dst = Join-Path $usb "PCSetup\logs\$env:COMPUTERNAME-$(Get-Date -Format yyyyMMdd-HHmm)"

        New-Item -ItemType Directory -Path $dst -Force | Out-Null
        Copy-Item $script:LogDir\* $dst -Force -ErrorAction SilentlyContinue
        Copy-Item $reportFile $dst -Force -ErrorAction SilentlyContinue

        # One report per build, named so it can be found by customer and order.
        $safe = {
            param($text)
            (([string]$text) -replace '[^A-Za-z0-9-]', '')
        }
        $name = (@((Get-Date -Format 'yyyyMMdd-HHmm'), (& $safe $selection.customer), (& $safe $selection.orderNo)) | Where-Object { $_ }) -join '_'
        $rd = Join-Path $usb 'PCSetup\Reports'

        New-Item -ItemType Directory -Path $rd -Force | Out-Null
        Copy-Item $reportFile (Join-Path $rd "$name.txt") -Force -ErrorAction SilentlyContinue
       
        if ($pdf) {
            Copy-Item -LiteralPath $pdf -Destination (Join-Path $rd "$name.pdf") -Force -ErrorAction SilentlyContinue
        }

        try {
            Add-OrderLog -CsvPath (Join-Path $rd 'orders.csv') -Summary $summary -Stress $stress -Bench $bench -Mark $mark -Problems (@($state.failures).Count + @($problems).Count)
        }
        catch {
            Write-Log "Order log not written: $_" 'WARN'
        }
    
    }

    Complete-Setup

    $reviewCount = @($state.failures).Count + @($problems).Count

    # The closing screen says how many items the PC builder still needs to look at.
    $finishedIntro = if ($reviewCount -eq 0) {
        'Setup is complete. Nothing needs review.'
    }
    elseif ($reviewCount -eq 1) {
        'Setup is complete. 1 item needs review (see Problems below).'
    }
    else {
        "Setup is complete. $reviewCount items need review (see Problems below)."
    }

    # Each problem gets its own line at the top, above the full report, so none is missed.
    $finishedItems = @(@($state.failures) + @($problems) | Where-Object { $_ } | ForEach-Object { @{ title = "Needs review: $(Get-ProblemTitle $_)"; text = [string]$_; buttons = @() } })
    $finishedItems += @{ title = 'Build report'; text = ($report -join "`n"); buttons = @(); plain = $true }

    Show-Checklist -Title 'Finished' -Intro "$finishedIntro Report saved to $reportFile" -Items $finishedItems -ContinueLabel 'Close'
    
    # The setup scripts are removed last. The logs and report stay.
    Remove-Item -LiteralPath $script:Bin -Recurse -Force -ErrorAction SilentlyContinue
}

$steps = @(

    @{ id = 'collect'; title = 'Waiting for your selections'; run = { Step-Collect } },
    @{ id = 'network'; title = 'Getting online'; run = { Step-Network } },
    @{ id = 'debloat1'; title = 'Removing Windows bloat'; run = { Step-Debloat } },
    @{ id = 'coreapps'; title = 'Installing core software'; run = { Step-CoreApps } },
    @{ id = 'drivers'; title = 'Installing motherboard drivers'; run = { Step-Drivers } },
    @{ id = 'gpu'; title = 'Installing GPU driver'; run = { Step-Gpu } },
    @{ id = 'otherapps'; title = 'Installing games, tools and RGB'; run = { Step-OtherApps } },
    @{ id = 'debloat2'; title = 'Removing reinstalled apps'; run = { Step-Debloat } },
    @{ id = 'personalize'; title = 'Applying your settings'; run = { Step-Personalize } },
    @{ id = 'updates1'; title = 'Installing Windows updates'; run = { Step-Updates } },
    @{ id = 'manual'; title = 'Waiting for your manual steps'; run = {
        if (-not (Get-Selection).unattended) {
            Step-Manual
        }
    } },
    @{ id = 'updates2'; title = 'Finishing Windows updates'; run = { Step-Updates } },
    @{ id = 'restart'; title = 'Restarting'; run = { Step-Restart }; reboot = $true },
    @{ id = 'postupdate'; title = 'Checking for more updates'; run = { Step-PostUpdates }; rebootIfTrue = $true },
    @{ id = 'stress'; title = 'Stress testing CPU and memory'; run = { Step-Stress } },
    @{ id = 'manuallate'; title = 'Waiting for your manual steps'; run = {
        if ((Get-Selection).unattended) {
            Step-Manual -Late
        }
    } },
    @{ id = 'finish'; title = 'Final cleanup'; run = { Step-Finish } }

)

$stepNumber = 0
foreach ($step in $steps) {

    $stepNumber++

    if (@($state.done) -contains $step.id) {
        continue
    }
    
    $script:StageTitle = $step.title
    Set-Status -Stage $step.title -Step 'Starting' -Index $stepNumber -Total $steps.Count

    $out = $null
    $finishFailed = $false

    try {
        $out = & $step.run
    }
    catch {
        $stageError = $_

        Add-Failure $state "The step '$($step.title)' stopped early" -ErrorRecord $stageError -Why 'It hit an error it did not expect, so the rest of that step was skipped. Setup carried on with the next step.' -Fix 'Check what that step was meant to do, and finish it by hand if needed.'

        if ($step.id -eq 'collect') {
            $errorText = Format-Problem -What 'Setup could not start.' -Why ([string]$stageError) -ErrorRecord $stageError -Stage $step.title
            [void][Windows.MessageBox]::Show($errorText, 'PC Setup', 'OK', 'Warning')
            Set-Status -Stage 'EXIT' -Step ''
            exit 1
        }

        # The PC must not be left signing in by itself or reopening setup, so the cleanup still runs.
        # The step is not marked done, so PC Setup.cmd on the drive can run it again.
        if ($step.id -eq 'finish') {

            $finishFailed = $true
            Complete-Setup

            try {
                Clear-SetupWifi
            }
            catch {
                Add-Failure $state 'Wi-Fi networks may not be forgotten' -ErrorRecord $_ -Fix 'Open Settings > Network & internet > Wi-Fi > Manage known networks, and click Forget next to your network.'
            }

            # Nothing else shows these, because the report was not made.
            $wifiProblems = @($state.failures | ForEach-Object { Get-ProblemTitle $_ } | Where-Object { $_ -like 'Wi-Fi network*' })

            $errorText = Format-Problem -What 'The last step of setup failed.' -Why (@([string]$stageError, 'Apps, drivers and updates are already installed. The report, the build sheet or some of the final checks are missing.') + $wifiProblems) -Fix 'Plug in the setup drive and run PC Setup.cmd to try the last step again.' -ErrorRecord $stageError -Stage $step.title
            [void][Windows.MessageBox]::Show($errorText, 'PC Setup', 'OK', 'Error')
        }
    }

    # A stage that needs a restart runs again after it (up to 4 times), until no more updates need one.
    $again = $step.rebootIfTrue -and (@($out) -contains $true) -and ([int]$state.postPasses -lt 4)

    if ($again) {
        Set-StateValue 'postPasses' ([int]$state.postPasses + 1)
    }
    elseif (-not $finishFailed) {
        $state.done = @($state.done) + $step.id
    }

    Save-State $state

    if ($step.reboot -or $again) {

        Set-Status -Stage 'Restarting' -Step 'This PC will restart and continue automatically'
        Set-WindowsBootFirst
        Start-Sleep -Seconds 5
        Restart-Computer -Force

        exit 0

    }

}