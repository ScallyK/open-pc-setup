# Windows settings, app removal, Windows Update, disks.

function Set-RegDword {

    param([string]$Key, [string]$Name, [int]$Value)

    try {
        # -ErrorAction Stop sends blocked values to the log instead of red text on screen (Windows blocks some, e.g. TaskbarDa; the Widgets button is hidden by the AllowNewsAndInterests policy instead).

        if (-not (Test-Path -LiteralPath $Key)) {
            New-Item -Path $Key -Force -ErrorAction Stop | Out-Null
        }

        New-ItemProperty -LiteralPath $Key -Name $Name -Value $Value -PropertyType DWord -Force -ErrorAction Stop | Out-Null

    }
    catch {
        Write-Log "reg $Key\$Name : $_" 'WARN'
    }
}

function Set-UserTweaks {

    param([string]$Root = 'HKCU:')

    foreach ($tweak in (Read-Config 'user-tweaks.json')) {
        Set-RegDword "$Root\$($tweak[0])" $tweak[1] $tweak[2]
    }

}

function Set-MachineTweaks {

    foreach ($tweak in (Read-Config 'machine-tweaks.json')) {
        Set-RegDword ('HKLM:\' + $tweak[0]) $tweak[1] $tweak[2]
    }
}

function Remove-Bloat {

    $removal = Read-Config 'removal.json'

    foreach ($name in $removal.packages) {

        Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -eq $name } | ForEach-Object {
            try {
                Remove-AppxProvisionedPackage -Online -AllUsers -PackageName $_.PackageName -ErrorAction Stop | Out-Null
                Write-Log "Deprovisioned $name"
            }
            catch {
                Write-Log "Deprovision $name : $_" 'WARN'
            }
        }

        Get-AppxPackage -AllUsers -Name $name -ErrorAction SilentlyContinue | ForEach-Object {
            try {
                Remove-AppxPackage -AllUsers -Package $_.PackageFullName -ErrorAction Stop
                Write-Log "Removed $name"
            }
            catch {
                Write-Log "Remove $name : $_" 'WARN'
            }
        }

    }

    foreach ($capability in $removal.capabilities) {

        Get-WindowsCapability -Online -ErrorAction SilentlyContinue | Where-Object { $_.Name -like "$capability*" -and $_.State -eq 'Installed' } | ForEach-Object {
            try {
                Remove-WindowsCapability -Online -Name $_.Name -ErrorAction Stop | Out-Null
            }
            catch {
                Write-Log "Capability $capability : $_" 'WARN'
            }
        }

    }

    foreach ($orchestratorKey in $removal.orchestratorKeys) {
        Remove-Item -LiteralPath "HKLM:\SOFTWARE\Microsoft\WindowsUpdate\Orchestrator\UScheduler_Oobe\$orchestratorKey" -Force -ErrorAction SilentlyContinue
    }

    # OneDrive is removed by Remove-OneDrive after sign-in (Step-Debloat), not here: Remove-Bloat also runs during Windows setup, where OneDriveSetup /uninstall hung offline and stalled setup at "Installing 58%".
}

# After sign-in: uninstall OneDrive if it got installed anyway (the installer and its first-sign-in entry are deleted during Windows setup, but Windows can bring it back). Uses OneDrive's own registered uninstaller, with a time limit, and does nothing when it is not installed.
function Remove-OneDrive {

    Get-Process OneDrive -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue

    $keys = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\OneDriveSetup.exe',
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\OneDriveSetup.exe',
    'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\OneDriveSetup.exe'

    $found = $false

    foreach ($uninstallKey in $keys) {

        $cmd = (Get-ItemProperty -LiteralPath $uninstallKey -ErrorAction SilentlyContinue).UninstallString

        if ($cmd -match '^\s*"?([^"]+?\.exe)"?\s*(.*)$' -and (Test-Path -LiteralPath $Matches[1])) {

            $found = $true
            $exe, $arguments = $Matches[1], $Matches[2]

            if ($arguments -notmatch '/silent') {
                $arguments = "$arguments /silent".Trim()
            }

            [void](Invoke-Installer -File $exe -Arguments $arguments -TimeoutMinutes 5)
        }

    }

    if (-not $found) {
        Write-Log 'OneDrive not installed'
    }

    Remove-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name 'OneDrive', 'OneDriveSetup' -ErrorAction SilentlyContinue
    Remove-Item "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\OneDrive.lnk" -Force -ErrorAction SilentlyContinue

}

function Set-DarkTheme {

    Set-UserTweaks

    $wall = @('C:\Windows\Web\Wallpaper\Windows\img19.jpg', 'C:\Windows\Web\Wallpaper\Windows\img0.jpg') | Where-Object { Test-Path $_ } | Select-Object -First 1
    
    if ($wall) {
        Add-Type -Namespace PCS -Name Wall -MemberDefinition '[DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern int SystemParametersInfo(int a,int b,string c,int d);' -ErrorAction SilentlyContinue
        [void][PCS.Wall]::SystemParametersInfo(20, 0, $wall, 3)
    }

}

# Deletes everything on the desktops, for a new PC that should start tidy.
# A PC that already had Windows before setup keeps its desktop and Recycle Bin, because those files belong to its owner.
function Clear-Desktops {

    if (Test-ExistingPC) {
        Write-Log 'Desktop left alone: this PC already had Windows before setup'
        return
    }

    foreach ($desktopFolder in "$env:USERPROFILE\Desktop", "$env:PUBLIC\Desktop") {
        Get-ChildItem -LiteralPath $desktopFolder -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'desktop.ini' } | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    }

    Clear-RecycleBin -Force -ErrorAction SilentlyContinue

}

# Everything off except the allow-list, using the same flag the Startup Apps page writes.
function Disable-StartupApps {

    param([string]$KeepRegex)

    $off = [byte[]](3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)

    $sets = @(
        @{ run = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'; ok = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run' },
        @{ run = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'; ok = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run' },
        @{ run = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'; ok = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run32' }
    )

    foreach ($entrySet in $sets) {

        if (-not (Test-Path $entrySet.run)) {
            continue
        }

        if (-not (Test-Path $entrySet.ok)) {
            New-Item -Path $entrySet.ok -Force | Out-Null
        }

        $item = Get-Item $entrySet.run

        foreach ($name in $item.GetValueNames()) {

            if (-not $name) {
                continue
            }

            $target = "$name $($item.GetValue($name))"

            if ($target -match $KeepRegex) {
                Write-Log "Startup keep: $name"
                continue
            }

            New-ItemProperty -LiteralPath $entrySet.ok -Name $name -Value $off -PropertyType Binary -Force | Out-Null
            Write-Log "Startup off: $name"

        }
    }

    foreach ($dir in "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Startup", "$env:ProgramData\Microsoft\Windows\Start Menu\Programs\Startup") {

        Get-ChildItem -LiteralPath $dir -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'desktop.ini' -and $_.Name -notmatch $KeepRegex } | ForEach-Object {
            
            $ok = if ($dir -like "$env:APPDATA*") {
                'HKCU:'
            }
            else {
                'HKLM:'
            }

            $approvedKey = "$ok\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder"
            
            if (-not (Test-Path $approvedKey)) {
                New-Item -Path $approvedKey -Force | Out-Null
            }

            New-ItemProperty -LiteralPath $approvedKey -Name $_.Name -Value $off -PropertyType Binary -Force | Out-Null
        }

    }
}

function Set-BestPerformance {

    & powercfg.exe /overlaysetactive ded574b5-45a0-4f42-8737-46345c09c238 | Out-Null

    if ($LASTEXITCODE -ne 0) {
        Write-Log 'powercfg overlay failed, using registry' 'WARN'
    }

    $schemesKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\User\PowerSchemes'

    New-ItemProperty -LiteralPath $schemesKey -Name 'ActiveOverlayAcPowerScheme' -Value 'ded574b5-45a0-4f42-8737-46345c09c238' -PropertyType String -Force | Out-Null
}

# Returns $null when the name is usable, otherwise the reason it is not.
function Test-ComputerName {

    param([string]$Name)

    if (-not $Name -or $Name -notmatch '^[A-Za-z0-9-]{1,63}$') {
        return 'Windows only allows letters, numbers and hyphens (-) in a PC name, with no spaces, and at least one character.'
    }

    if ($Name -match '^[0-9]+$') {
        return 'Windows does not allow a PC name made only of numbers. Add at least one letter.'
    }

    if ($Name -match '^-' -or $Name -match '^-?DESKTOP$') {
        return 'Enter the PC owner''s name first. It becomes part of the PC name.'
    }

    return $null
}

function Get-ComputerNameFor {

    param([string]$Customer)

    $cleanName = ($Customer -replace '[^A-Za-z0-9-]', '').ToUpperInvariant()

    return "$cleanName-DESKTOP"
}

# Only ever touches disks with no partition table. Re-checks at format time.
function Format-BlankDisks {

    param([int[]]$Numbers)

    $failed = @()

    foreach ($diskNumber in $Numbers) {

        try {

            $disk = Get-Disk -Number $diskNumber -ErrorAction Stop

            if ($disk.PartitionStyle -ne 'RAW' -or $disk.IsBoot -or $disk.IsSystem -or $disk.BusType -eq 'USB') {
                Write-Log "Disk $diskNumber is no longer blank, skipped" 'WARN'
                continue
            }
            
            Initialize-Disk -Number $diskNumber -PartitionStyle GPT -ErrorAction Stop
            
            $partition = New-Partition -DiskNumber $diskNumber -UseMaximumSize -AssignDriveLetter -ErrorAction Stop
            Format-Volume -DriveLetter $partition.DriveLetter -FileSystem NTFS -NewFileSystemLabel 'Storage' -Confirm:$false -ErrorAction Stop | Out-Null
            Write-Log "Formatted disk $diskNumber as $($partition.DriveLetter):"

        }
        catch {
            Write-Log "Format disk $diskNumber failed: $_" 'WARN'
            $failed += [pscustomobject]@{ number = $diskNumber; error = $_ }
        }
    }
    return $failed
}

# One Windows Update pass: search, download, install. Runs in a background job (its own process), so a hung download or install can be abandoned at the time limit. Returns per-update results; never throws.
$script:UpdatePass = {

    param([string[]]$SkipIds)

    try {

        # Windows' own automatic updates may already have installed these, waiting only for a restart. Search still lists them as not installed, and downloading them again never finishes, so they are left for setup's restart step.

        $pending = [bool](New-Object -ComObject Microsoft.Update.SystemInfo).RebootRequired
        $updateSession = New-Object -ComObject Microsoft.Update.Session
        $found = $updateSession.CreateUpdateSearcher().Search("IsInstalled=0 and IsHidden=0").Updates
        $batch = New-Object -ComObject Microsoft.Update.UpdateColl

        $waiting = 0

        foreach ($update in $found) {

            if ($SkipIds -contains $update.Identity.UpdateID) {
                continue
            }

            if ($update.RebootRequired -or ($pending -and $update.IsDownloaded)) {
                $waiting++
                continue
            }

            if (-not $update.EulaAccepted) {
                $update.AcceptEula()
            }

            [void]$batch.Add($update)
        }

        if ($batch.Count -eq 0) {
            return @{ count = 0; results = @(); waiting = $waiting; reboot = ($pending -or $waiting -gt 0) }
        }

        $dl = $updateSession.CreateUpdateDownloader()
        $dl.Updates = $batch
        [void]$dl.Download()
        $ins = $updateSession.CreateUpdateInstaller()
        $ins.Updates = $batch
        $ins.ForceQuiet = $true
        $res = $ins.Install()

        $results = for ($updateIndex = 0; $updateIndex -lt $batch.Count; $updateIndex++) {
            $updateResult = $res.GetUpdateResult($updateIndex)
            @{ id = $batch.Item($updateIndex).Identity.UpdateID; title = $batch.Item($updateIndex).Title; code = [int]$updateResult.ResultCode; hr = ('0x{0:X8}' -f $updateResult.HResult) }
        }

        return @{ count = $batch.Count; reboot = [bool]$res.RebootRequired; results = @($results) }

    }
    catch {
        return @{ error = "$_" }
    }
}

# Installs everything Windows Update offers, never restarts. Returns $true if a restart is pending.
# A failing update is skipped in later passes and reported; a pass that runs past its time limit (or errors, e.g. offline) ends the updates for now, so Windows Update can never stall setup.
function Install-AllUpdates {

    param([int]$MaxPasses = 6, [int]$PassTimeoutMinutes = 90, [scriptblock]$OnProgress = {}, [scriptblock]$OnFailure = {},
        [scriptblock]$PassScript = $script:UpdatePass, [int]$PollSeconds = 30)

    $reboot = $false
    $skip = New-Object System.Collections.Generic.List[string]

    for ($pass = 1; $pass -le $MaxPasses; $pass++) {

        & $OnProgress "Windows Update: pass $pass (searching, downloading and installing)"
        $job = Start-Job -ScriptBlock $PassScript -ArgumentList (, [string[]]$skip.ToArray())
        $started = Get-Date

        while ($job.State -eq 'Running' -and ((Get-Date) - $started).TotalMinutes -lt $PassTimeoutMinutes) {
            [void](Wait-Job $job -Timeout $PollSeconds)

            if ($job.State -eq 'Running') {
                & $OnProgress ("Windows Update: pass {0}, {1:N0} min so far (limit {2} min)" -f $pass, ((Get-Date) - $started).TotalMinutes, $PassTimeoutMinutes)
            }
        }

        if ($job.State -eq 'Running') {

            Stop-Job $job
            Remove-Job $job -Force
            Write-Log "Windows Update pass $pass passed $PassTimeoutMinutes min; stopped" 'WARN'

            & $OnFailure "Windows Update stopped after $PassTimeoutMinutes min without finishing" @("Round $pass of updates was still searching, downloading or installing when it reached its $PassTimeoutMinutes minute limit. A slow connection or a stuck update causes this.") @('Run Windows Update again (Settings > Windows Update, or the toolbox) before handing the PC over.', 'If it gets stuck again, restart the PC and try once more.')

            break
        }

        $passResult = @(Receive-Job $job -ErrorAction SilentlyContinue) | Select-Object -Last 1
        Remove-Job $job -Force

        if (-not $passResult -or $passResult.error) {

            $why = if ($passResult) {
                Add-ErrorMeaning ([string]$passResult.error)
            }
            else {
                'Windows Update stopped without saying why'
            }

            Write-Log "Windows Update pass ${pass}: $why" 'WARN'

            & $OnFailure "Windows Update could not run: $why" @("Round $pass of updates ended with that error, so no more updates were tried.") @('Check that the PC is online, then run Windows Update again (Settings > Windows Update, or the toolbox).', 'If it fails the same way, restart the PC first. Searching the web for the 0x... number above finds Microsoft''s advice for it.')

            break
        }

        Write-Log "Windows Update pass ${pass}: $($passResult.count) to install, $([int]$passResult.waiting) waiting for a restart"

        if ($passResult.reboot) {
            $reboot = $true
        }

        if ($passResult.count -eq 0) {
            if ($passResult.reboot) {
                & $OnProgress 'Windows Update: the rest finishes after the restart'
            }

            break
        }

        $okCount = 0

        foreach ($updateEntry in @($passResult.results)) {

            Write-Log ("  {0} : result {1} {2}" -f $updateEntry.title, $updateEntry.code, $updateEntry.hr)

            if ($updateEntry.code -in 2, 3) {
                $okCount++
            }
            else {
                $skip.Add([string]$updateEntry.id)
                
                # The result codes Windows Update gives for an update that did not install.
                $resultText = switch ([int]$updateEntry.code) {
                    0 { 'it was never started' }
                    1 { 'it did not finish' }
                    4 { 'it failed to install' }
                    5 { 'it was stopped before it finished' }
                    default { 'it did not install' }
                }

                & $OnFailure "Windows Update failed: $($updateEntry.title)" @("Windows' answer: $resultText (result code $($updateEntry.code)).", "Error number: $(Add-ErrorMeaning ([string]$updateEntry.hr))") @('Restart the PC and run Windows Update again. Many updates install on the second try.', 'For a driver update, check Device Manager: if the device already works, the update is not needed.')
            }
        }

        if ($okCount -eq 0) {
            break
        }   # nothing installed this pass: more passes would only retry the same failures
    }
    return $reboot
}

function Get-DefenderSummary {

    try {

        $defenderStatus = Get-MpComputerStatus

        $periodicScan = if ((Get-MpPreference).DisablePeriodicScanning) {
            'OFF'
        }
        else {
            'on'
        }

        # With Malwarebytes as the main antivirus, 'SxS Passive Mode' means periodic scanning is active.
        return "Defender mode: $($defenderStatus.AMRunningMode), periodic scanning setting: $periodicScan, realtime: $($defenderStatus.RealTimeProtectionEnabled)"

    }
    catch {
        return "Defender status unavailable: $_"
    }
}

function Enable-DefenderPeriodicScan {

    # Newer Windows builds dropped this switch from Set-MpPreference; there the setting can only be changed in Windows Security.
    $defenderCommand = Get-Command Set-MpPreference -ErrorAction SilentlyContinue

    if (-not $defenderCommand -or -not $defenderCommand.Parameters.ContainsKey('DisablePeriodicScanning')) {
        return (Get-DefenderSummary)
    }

    try {
        Set-MpPreference -DisablePeriodicScanning $false -ErrorAction Stop
    }
    catch {
        Write-Log "Periodic scanning preference: $_" 'WARN'
    }

    return (Get-DefenderSummary)
}

function Test-ChromeDefault {

    try {
        $id = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\Shell\Associations\UrlAssociations\https\UserChoice' -ErrorAction Stop).ProgId
        return ($id -eq 'ChromeHTML')
    }
    catch {
        return $false
    }
}

# Picks the main monitor's best mode: the highest resolution it supports, then the highest refresh rate at that resolution (2560 x 1440 at 144 Hz, say, where Windows often starts at 60 Hz). Interlaced modes and modes under 32-bit colour are left out. Pure, so it is unit-tested.
function Select-BestDisplayMode {

    param($Modes)

    $usableModes = @($Modes | Where-Object { $_ -and $_.bits -ge 32 -and -not $_.interlaced -and $_.width -gt 0 -and $_.height -gt 0 })

    # Many 4K TVs and monitors also accept the wider cinema size, 4096 x 2160, which looks squashed on them and often runs slower.
    # shortcut: a true 4096 x 2160 monitor gets 3840 x 2160 too. Read the monitor's native size from its EDID if one ever needs the rest.
    if (@($usableModes | Where-Object { $_.width -eq 3840 -and $_.height -eq 2160 }).Count) {
        $usableModes = @($usableModes | Where-Object { $_.width -ne 4096 })
    }

    return ($usableModes | Sort-Object @{ Expression = { [int64]$_.width * $_.height }; Descending = $true }, @{ Expression = { $_.frequency }; Descending = $true } | Select-Object -First 1)

}

# Sets the main monitor (only that one) to the mode Select-BestDisplayMode picks, through Windows' own display API. It needs the graphics driver in, so it runs after the drivers and again at the end. Returns a line for the log.
function Set-BestDisplayMode {

    if (-not ('PCSetupDisplay' -as [type])) {

        Add-Type -TypeDefinition @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public static class PCSetupDisplay {

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct DEVMODE {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmDeviceName;
        public short dmSpecVersion;
        public short dmDriverVersion;
        public short dmSize;
        public short dmDriverExtra;
        public int dmFields;
        public int dmPositionX;
        public int dmPositionY;
        public int dmDisplayOrientation;
        public int dmDisplayFixedOutput;
        public short dmColor;
        public short dmDuplex;
        public short dmYResolution;
        public short dmTTOption;
        public short dmCollate;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmFormName;
        public short dmLogPixels;
        public int dmBitsPerPel;
        public int dmPelsWidth;
        public int dmPelsHeight;
        public int dmDisplayFlags;
        public int dmDisplayFrequency;
        public int dmICMMethod;
        public int dmICMIntent;
        public int dmMediaType;
        public int dmDitherType;
        public int dmReserved1;
        public int dmReserved2;
        public int dmPanningWidth;
        public int dmPanningHeight;
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern bool EnumDisplaySettings(string deviceName, int modeNum, ref DEVMODE devMode);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern int ChangeDisplaySettingsEx(string deviceName, ref DEVMODE devMode, IntPtr hwnd, int flags, IntPtr lParam);

    // A null device name means the main monitor.
    public static List<int[]> GetModes() {
        var modes = new List<int[]>();
        var devMode = new DEVMODE();
        devMode.dmSize = (short)Marshal.SizeOf(typeof(DEVMODE));

        for (int modeNumber = 0; EnumDisplaySettings(null, modeNumber, ref devMode); modeNumber++) {
            modes.Add(new int[] { devMode.dmPelsWidth, devMode.dmPelsHeight, devMode.dmDisplayFrequency, devMode.dmBitsPerPel, devMode.dmDisplayFlags });
        }

        return modes;
    }

    public static int[] GetCurrent() {
        var devMode = new DEVMODE();
        devMode.dmSize = (short)Marshal.SizeOf(typeof(DEVMODE));
        EnumDisplaySettings(null, -1, ref devMode);
        return new int[] { devMode.dmPelsWidth, devMode.dmPelsHeight, devMode.dmDisplayFrequency };
    }

    // DM_PELSWIDTH | DM_PELSHEIGHT | DM_DISPLAYFREQUENCY; CDS_UPDATEREGISTRY keeps it after a restart. 0 means it worked.
    public static int Apply(int width, int height, int frequency) {
        var devMode = new DEVMODE();
        devMode.dmSize = (short)Marshal.SizeOf(typeof(DEVMODE));
        EnumDisplaySettings(null, -1, ref devMode);
        devMode.dmPelsWidth = width;
        devMode.dmPelsHeight = height;
        devMode.dmDisplayFrequency = frequency;
        devMode.dmFields = 0x80000 | 0x100000 | 0x400000;
        return ChangeDisplaySettingsEx(null, ref devMode, IntPtr.Zero, 0x01, IntPtr.Zero);
    }
}
"@
    }

    try {
        # dmDisplayFlags bit 2 (value 2) marks an interlaced mode.
        $displayModes = @([PCSetupDisplay]::GetModes() | ForEach-Object { [pscustomobject]@{ width = $_[0]; height = $_[1]; frequency = $_[2]; bits = $_[3]; interlaced = [bool]($_[4] -band 2) } })
        $bestMode = Select-BestDisplayMode $displayModes
        $currentMode = [PCSetupDisplay]::GetCurrent()

        if (-not $bestMode) {
            return 'Display: no display modes reported'
        }

        if ($currentMode[0] -eq $bestMode.width -and $currentMode[1] -eq $bestMode.height -and $currentMode[2] -eq $bestMode.frequency) {
            return "Display: already at $($bestMode.width) x $($bestMode.height), $($bestMode.frequency) Hz"
        }

        $changeResult = [PCSetupDisplay]::Apply($bestMode.width, $bestMode.height, $bestMode.frequency)

        if ($changeResult -eq 0) {
            return "Display: set to $($bestMode.width) x $($bestMode.height), $($bestMode.frequency) Hz (was $($currentMode[0]) x $($currentMode[1]), $($currentMode[2]) Hz)"
        }

        return "Display: Windows refused $($bestMode.width) x $($bestMode.height), $($bestMode.frequency) Hz (code $changeResult)"
    }
    catch {
        return "Display: could not set the best mode: $_"
    }

}

# Store apps (Calculator, Xbox, Game Bar...) have no .exe a shortcut can take its icon from. This finds the app's own list icon, a PNG inside its package, and saves it as an .ico, which a shortcut can use. Returns the .ico path, or $null for an app that is not a Store app.
function Save-PackagedAppIcon {

    param([string]$AppId, [string]$IconFolder)

    if ($AppId -notmatch '^([^!]+)!(.+)$') {
        return $null
    }

    $packageFamilyName = $Matches[1]
    $applicationId = $Matches[2]

    try {
        $package = Get-AppxPackage -ErrorAction Stop | Where-Object { $_.PackageFamilyName -eq $packageFamilyName } | Select-Object -First 1

        if (-not $package) {
            return $null
        }

        $manifest = [xml](Get-Content -LiteralPath (Join-Path $package.InstallLocation 'AppxManifest.xml') -Raw -ErrorAction Stop)
        $application = @($manifest.SelectNodes("//*[local-name()='Application']") | Where-Object { $_.GetAttribute('Id') -eq $applicationId }) | Select-Object -First 1

        if (-not $application) {
            return $null
        }

        $visualElements = $application.SelectSingleNode("*[local-name()='VisualElements']")
        $logoPath = [string]$visualElements.GetAttribute('Square44x44Logo')

        if (-not $logoPath) {
            return $null
        }

        # The manifest names Assets\AppList.png, but the files on disk carry a size, like AppList.targetsize-48_altform-unplated.png. Unplated ones have a see-through background, which suits the Start menu.
        $logoFolder = Join-Path $package.InstallLocation (Split-Path -Parent $logoPath)
        $logoName = [IO.Path]::GetFileNameWithoutExtension($logoPath)
        $logoFiles = @(Get-ChildItem -LiteralPath $logoFolder -Filter "$logoName*.png" -ErrorAction Stop | Where-Object { $_.Name -notmatch 'contrast|lightunplated' })

        $bestLogo = @($logoFiles | Where-Object { $_.Name -match 'targetsize-(48|64|32)_altform-unplated' }) + @($logoFiles | Where-Object { $_.Name -match 'targetsize-(48|64|32)' }) + $logoFiles | Select-Object -First 1

        if (-not $bestLogo) {
            return $null
        }

        New-Item -ItemType Directory -Path $IconFolder -Force | Out-Null

        $iconPath = Join-Path $IconFolder (($packageFamilyName -split '_')[0] + '.ico')
        [IO.File]::WriteAllBytes($iconPath, (ConvertTo-IcoBytes ([IO.File]::ReadAllBytes($bestLogo.FullName))))

        return $iconPath
    }
    catch {
        Write-Log "Start folder icon for $AppId : $_" 'WARN'
        return $null
    }

}

# Wraps a PNG in an .ico file. Windows Vista and later read PNG data inside an .ico, so the image needs no converting: a 6-byte header, one 16-byte entry, then the PNG itself. Pure, so it is unit-tested.
function ConvertTo-IcoBytes {

    param([byte[]]$PngBytes)

    # A PNG's width and height are big-endian numbers at bytes 16 and 20. An .ico entry stores 256 and up as 0.
    $imageWidth = ([int]$PngBytes[16] -shl 24) -bor ([int]$PngBytes[17] -shl 16) -bor ([int]$PngBytes[18] -shl 8) -bor [int]$PngBytes[19]
    $imageHeight = ([int]$PngBytes[20] -shl 24) -bor ([int]$PngBytes[21] -shl 16) -bor ([int]$PngBytes[22] -shl 8) -bor [int]$PngBytes[23]

    $iconStream = New-Object System.IO.MemoryStream
    $iconWriter = New-Object System.IO.BinaryWriter($iconStream)

    $iconWriter.Write([uint16]0)
    $iconWriter.Write([uint16]1)
    $iconWriter.Write([uint16]1)

    $iconWriter.Write([byte]($imageWidth % 256))
    $iconWriter.Write([byte]($imageHeight % 256))
    $iconWriter.Write([byte]0)
    $iconWriter.Write([byte]0)
    $iconWriter.Write([uint16]1)
    $iconWriter.Write([uint16]32)
    $iconWriter.Write([uint32]$PngBytes.Length)
    $iconWriter.Write([uint32]22)

    $iconWriter.Write($PngBytes)
    $iconWriter.Flush()

    return , $iconStream.ToArray()

}

# Makes plain Start menu folders, visible in All apps.
function New-StartFolders {

    $programs = "$env:ProgramData\Microsoft\Windows\Start Menu\Programs"
    $userPrograms = "$env:APPDATA\Microsoft\Windows\Start Menu\Programs"
    $wsh = New-Object -ComObject WScript.Shell
    $store = @(Get-StartApps)
    $map = Read-Config 'start-folders.json'

    foreach ($folderEntry in $map.PSObject.Properties) {

        $folder = Join-Path $programs $folderEntry.Name

        New-Item -ItemType Directory -Path $folder -Force | Out-Null

        foreach ($want in $folderEntry.Value) {

            $shortcutsElsewhere = @(Get-ChildItem -LiteralPath $programs, $userPrograms -Recurse -Filter *.lnk -ErrorAction SilentlyContinue |
                Where-Object { $_.DirectoryName -ne $folder -and $_.BaseName -notmatch 'uninstall|readme|help|website' })

            # An exact name wins. Short names (EA) only match exactly, since "*EA*" would also catch Steam and Realtek.
            $lnk = $shortcutsElsewhere | Where-Object { $_.BaseName -eq $want } | Select-Object -First 1

            if (-not $lnk -and $want.Length -gt 3) {
                $lnk = $shortcutsElsewhere | Where-Object { $_.BaseName -like "*$want*" } | Select-Object -First 1
            }

            if ($lnk) {
                Copy-Item -LiteralPath $lnk.FullName -Destination $folder -Force
                continue
            }

            $app = $store | Where-Object { $_.Name -eq $want } | Select-Object -First 1

            if (-not $app -and $want.Length -gt 3) {
                $app = $store | Where-Object { $_.Name -like "*$want*" } | Select-Object -First 1
            }

            if ($app) {
                $shortcut = $wsh.CreateShortcut((Join-Path $folder ($app.Name + '.lnk')))
                $shortcut.TargetPath = "$env:SystemRoot\explorer.exe"
                $shortcut.Arguments = "shell:AppsFolder\$($app.AppID)"

                # Without this the shortcut shows explorer.exe's folder icon instead of the app's own.
                $appIcon = Save-PackagedAppIcon -AppId $app.AppID -IconFolder (Join-Path $env:ProgramData 'Start Menu Icons')

                if ($appIcon) {
                    $shortcut.IconLocation = "$appIcon,0"
                }

                $shortcut.Save()
            }
            else {
                Write-Log "Start folder: '$want' not installed, skipped"
            }
        }

    }
}

# The PC's Wi-Fi adapters. Uses the adapter list, not netsh: since Windows 11 24H2 netsh wlan show interfaces needs Location access.
function Get-WifiAdapters {

    Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.PhysicalMediaType -match '802\.11' -or $_.InterfaceDescription -match 'Wi-?Fi|Wireless|WLAN|802\.11' }

}

# Lists the Wi-Fi networks saved in Windows.
function Get-WifiProfileNames {

    @(& netsh.exe wlan show profiles) | Select-String ':\s(.+)$' | ForEach-Object { $_.Matches[0].Groups[1].Value.Trim() }

}

# Picks the saved Wi-Fi profile for the network this PC is connected to. Returns nothing when unsure, so another network's password is never saved by mistake.
# Windows adds a number to a connection's name when it has seen that name before ("Shop 2"), so the name is also tried without it.
function Select-WifiProfileName {

    param([string]$ConnectionName, [string[]]$ProfileNames)

    foreach ($nameToTry in $ConnectionName, ($ConnectionName -replace '\s+\d+$', '')) {
        if ($nameToTry -and $ProfileNames -ccontains $nameToTry) {
            return $nameToTry
        }
    }

}

# Saves the Wi-Fi network this PC is connected to, with its password, so the next PC set up from the drive can join it.
# Uses Windows' own export of the profile, so any security type works and the Location permission is not needed.
function Save-ConnectedWifi {

    param([string]$SavePath)

    $exportFolder = Join-Path $script:Work 'wifi-export'

    try {
        $wifiAdapter = Get-WifiAdapters | Where-Object { $_.Status -eq 'Up' } | Select-Object -First 1

        if (-not $wifiAdapter) {
            return
        }

        $connection = Get-NetConnectionProfile -InterfaceIndex $wifiAdapter.ifIndex -ErrorAction Stop | Select-Object -First 1
        $profileName = Select-WifiProfileName $connection.Name @(Get-WifiProfileNames)

        if (-not $profileName) {
            Write-Log "Wi-Fi not remembered: no saved profile matches the connection" 'WARN'
            return
        }

        New-Item -ItemType Directory -Path $exportFolder -Force | Out-Null
        & netsh.exe wlan export profile "name=$profileName" "folder=$exportFolder" key=clear | Out-Null

        $exportedFile = Get-ChildItem -LiteralPath $exportFolder -Filter '*.xml' | Select-Object -First 1

        if (-not $exportedFile) {
            Write-Log 'Wi-Fi not remembered: Windows could not export the network' 'WARN'
            return
        }

        @{ name = $profileName; profile = [IO.File]::ReadAllText($exportedFile.FullName) } | ConvertTo-Json | Set-Content -LiteralPath $SavePath -Encoding UTF8 -ErrorAction Stop
        Write-Log "Wi-Fi network $profileName remembered on the USB"
    }
    catch {
        Write-Log "Wi-Fi not remembered: $($_.Exception.Message)" 'WARN'
    }
    finally {
        # The exported file holds the password in plain text.
        Remove-Item -LiteralPath $exportFolder -Recurse -Force -ErrorAction SilentlyContinue
    }

}

# Joins the Wi-Fi network remembered on the USB. True once the PC is online.
function Connect-SavedWifi {

    param($SavedWifi)

    # Older drives saved a network name and password instead of a profile. Those files are ignored.
    if (-not $SavedWifi.profile) {
        return $false
    }

    $profileFile = Join-Path $script:Work 'pcsetup-wifi.xml'

    try {
        [IO.File]::WriteAllText($profileFile, [string]$SavedWifi.profile)
        $addResult = @(& netsh.exe wlan add profile "filename=$profileFile" user=all)
        $addExitCode = $LASTEXITCODE
    }
    finally {
        # The file holds the password in plain text.
        Remove-Item -LiteralPath $profileFile -Force -ErrorAction SilentlyContinue
    }

    if ($addExitCode -ne 0) {
        Write-Log "Windows did not accept the remembered Wi-Fi network: $($addResult -join ' ')" 'WARN'
        return $false
    }

    & netsh.exe wlan connect "name=$($SavedWifi.name)" | Out-Null

    for ($attempt = 0; $attempt -lt 6; $attempt++) {
        Start-Sleep -Seconds 5

        if (Test-Internet) {
            return $true
        }
    }

    Write-Log "Remembered Wi-Fi network $($SavedWifi.name) did not get this PC online" 'WARN'
    return $false

}

# Forgets the Wi-Fi networks saved on this PC, except the ones named in Keep (the owner's own networks on a PC that already had Windows).
# Returns the names of any that Windows would not forget.
function Remove-AllWifi {

    param([string[]]$Keep = @())

    foreach ($profileName in @(Get-WifiProfileNames)) {

        if ($Keep -ccontains $profileName) {
            Write-Log "Kept Wi-Fi network $profileName"
            continue
        }

        & netsh.exe wlan delete profile "name=$profileName" | Out-Null

        if (@(Get-WifiProfileNames) -ccontains $profileName) {
            Write-Log "Windows did not forget Wi-Fi network $profileName" 'WARN'
            $profileName
        }
        else {
            Write-Log "Forgot Wi-Fi network $profileName"
        }

    }
}

# Elgato Camera Hub installs Apple's Bonjour, whose name-lookup DLL Windows refuses to load into its sign-in process (LSA), showing a warning each time.
# Unregistering that DLL stops the warning. The Bonjour service Camera Hub uses keeps running, and Windows' LSA protection stays on.
function Disable-BonjourWarning {

    $registrations = @(
        @{ dll = "$env:ProgramFiles\Bonjour\mdnsNSP.dll"; regsvr = "$env:SystemRoot\System32\regsvr32.exe" },
        @{ dll = "${env:ProgramFiles(x86)}\Bonjour\mdnsNSP.dll"; regsvr = "$env:SystemRoot\SysWOW64\regsvr32.exe" }
    )

    foreach ($registration in $registrations) {
        if (Test-Path -LiteralPath $registration.dll) {
            [void](Invoke-Installer -File $registration.regsvr -Arguments "/u /s `"$($registration.dll)`"" -TimeoutMinutes 2)
        }
    }

}

# Samsung over-provisioning without Magician. Magician's over-provisioning is unpartitioned space (10% by default) that the SSD controller can use as spare area, so the same result comes from shrinking the largest partition. Only the system drive and empty data drives are shrunk.
# Returns @{ ok = <bool>; lines = <string[]> }.
function Set-SamsungOverProvisioning {

    param([double]$Fraction = 0.10)

    $lines = @()
    $ok = $true
    $disks = @(Get-Disk -ErrorAction SilentlyContinue | Where-Object { $_.FriendlyName -match 'Samsung' -and $_.BusType -ne 'USB' -and $_.PartitionStyle -ne 'RAW' })
    
    if (-not $disks.Count) {
        return @{ ok = $false; lines = @('No partitioned Samsung SSD found.') }
    }

    foreach ($disk in $disks) {

        $label = "Disk $($disk.Number) ($($disk.FriendlyName), $([math]::Round($disk.Size / 1GB)) GB)"

        try {

            $parts = @(Get-Partition -DiskNumber $disk.Number -ErrorAction Stop)
            $free = [int64]$disk.Size - [int64](($parts | Measure-Object Size -Sum).Sum)
            $want = [int64]($disk.Size * $Fraction)

            if ($free -ge [int64]($want * 0.95)) {
                $lines += "${label}: already has $([math]::Round($free / 1GB)) GB unpartitioned"
                continue
            }

            $systemPartition = $parts | Where-Object { $_.DriveLetter } | Sort-Object Size -Descending | Select-Object -First 1

            if (-not $systemPartition) {
                $lines += "${label}: no volume to shrink"
                $ok = $false
                continue
            }

            $letter = [string]$systemPartition.DriveLetter
            $isSystem = $letter -eq $env:SystemDrive.Substring(0, 1)
            $volume = Get-Volume -DriveLetter $letter -ErrorAction Stop

            if (-not $isSystem -and ($volume.Size - $volume.SizeRemaining) -gt 1GB) {
                $lines += "${label}: ${letter}: already holds data, left alone"
                $ok = $false
                continue
            }
            
            # Windows Setup puts the recovery partition after C:. Move it so the spare area is at the end of the drive, where Magician looks for it.
            $rec = $parts | Where-Object { $_.GptType -eq $script:RecoveryGuid -and $_.Offset -gt $systemPartition.Offset } | Select-Object -First 1

            if ($isSystem -and $rec) {

                $moveResult = Move-RecoveryForOverProvisioning -Disk $disk -SystemPartition $systemPartition -Rec $rec -Want $want -Parts $parts
                $lines += "${label}: $($moveResult.line)"

                if (-not $moveResult.ok) {
                    $ok = $false
                }

                Write-Log "Over-provisioning: $($lines[-1])"

                continue
            }

            # TRIM free space first so the area given back to the controller is known to be empty.
            Optimize-Volume -DriveLetter $letter -ReTrim -ErrorAction SilentlyContinue
            $sup = Get-PartitionSupportedSize -DiskNumber $disk.Number -PartitionNumber $systemPartition.PartitionNumber -ErrorAction Stop
            $new = [int64]([math]::Floor(($systemPartition.Size - ($want - $free)) / 1MB) * 1MB)

            if ($new -lt $sup.SizeMin) {
                $lines += "${label}: ${letter}: cannot shrink far enough (minimum $([math]::Round($sup.SizeMin / 1GB)) GB)"
                $ok = $false
                continue
            }

            Resize-Partition -DiskNumber $disk.Number -PartitionNumber $systemPartition.PartitionNumber -Size $new -ErrorAction Stop
            Optimize-Volume -DriveLetter $letter -ReTrim -ErrorAction SilentlyContinue

            $lines += "${label}: ${letter}: shrunk to $([math]::Round($new / 1GB)) GB, leaving $([math]::Round(($free + $systemPartition.Size - $new) / 1GB)) GB for over-provisioning"
            
            Write-Log "Over-provisioning: $($lines[-1])"
        } 

        catch { 
            $lines += "${label}: failed: $_ ($($_.Exception.GetType().Name), in $($_.InvocationInfo.MyCommand))"
            $ok = $false
            Write-Log "Over-provisioning failed on disk $($disk.Number): $_" 'WARN' 
        }
    }

    return @{ ok = $ok; lines = $lines }
}

$script:RecoveryGuid = '{de94bba4-06d1-4d40-a16a-bfd50179d6ac}'

function Invoke-Diskpart {

    param([string[]]$Commands)

    $scriptFile = Join-Path $env:TEMP 'pcsetup-diskpart.txt'

    Set-Content -Path $scriptFile -Value $Commands -Encoding ASCII

    $out = & diskpart.exe /s $scriptFile 2>&1 | Out-String
    $code = $LASTEXITCODE

    Remove-Item -LiteralPath $scriptFile -Force -ErrorAction SilentlyContinue
    Write-Log "diskpart [$($Commands -join '; ')] exit $code"

    if ($code -ne 0) {
        Write-Log $out 'WARN'
    }

    return $code
}

function Test-WinReEnabled {

    return ((& reagentc.exe /info 2>&1 | Out-String) -match 'Windows RE status:\s+Enabled')

}

# Microsoft's documented recovery-partition resize (KB5028997): disable WinRE, delete the recovery partition, shrink C:, recreate recovery directly after C:, enable WinRE. The spare area ends up last.
function Move-RecoveryForOverProvisioning {

    param($Disk, $SystemPartition, $Rec, [int64]$Want, $Parts)

    if (@($Parts | Where-Object { $_.Offset -gt $Rec.Offset }).Count) {
        return @{ ok = $false; line = 'a partition follows the recovery partition, left alone' }
    }
    
    $recSize = [int64]([math]::Ceiling([math]::Max([double]$Rec.Size, [double]1GB) / 1MB) * 1MB)
    $others = [int64](($Parts | Where-Object { $_.PartitionNumber -ne $Rec.PartitionNumber } | Measure-Object Size -Sum).Sum)
    $freeWithoutRec = [int64]$Disk.Size - $others
    $shrink = [math]::Max([int64]0, $Want + $recSize - $freeWithoutRec)
    $newC = [int64]([math]::Floor(($SystemPartition.Size - $shrink) / 1MB) * 1MB)
    
    Optimize-Volume -DriveLetter C -ReTrim -ErrorAction SilentlyContinue
    
    $sup = Get-PartitionSupportedSize -DiskNumber $Disk.Number -PartitionNumber $SystemPartition.PartitionNumber -ErrorAction Stop
    
    if ($newC -lt $sup.SizeMin) {
        return @{ ok = $false; line = "C: cannot shrink far enough (minimum $([math]::Round($sup.SizeMin / 1GB)) GB)" }
    }
    
    $step = 'disable WinRE'

    try {
        
        & reagentc.exe /disable 2>&1 | Out-Null
        
        $step = 'delete recovery partition'
        
        if ((Invoke-Diskpart @("select disk $($Disk.Number)", "select partition $($Rec.PartitionNumber)", 'delete partition override')) -ne 0) {
            throw "Windows' diskpart tool failed (setup.log shows what it said)"
        }

        $step = 'shrink C:'
        
        if ($newC -lt $SystemPartition.Size) {
            Resize-Partition -DiskNumber $Disk.Number -PartitionNumber $SystemPartition.PartitionNumber -Size $newC -ErrorAction Stop
        }

        $step = 'create recovery partition'
        $mb = [int64]($recSize / 1MB)
        
        if ((Invoke-Diskpart @("select disk $($Disk.Number)", "create partition primary size=$mb id=de94bba4-06d1-4d40-a16a-bfd50179d6ac", 'gpt attributes=0x8000000000000001', 'format quick fs=ntfs label="Windows RE tools"')) -ne 0) {
            throw "Windows' diskpart tool failed (setup.log shows what it said)"
        }

        $step = 'done'

    } 
    
    catch {
        Write-Log "Recovery move failed at '$step': $_" 'WARN'
        $moveError = [string]$_
    } 
    
    finally {
        # Always re-enable. If the new partition is missing, WinRE runs from C: instead, which still works.
        & reagentc.exe /enable 2>&1 | Out-Null
    }

    Optimize-Volume -DriveLetter C -ReTrim -ErrorAction SilentlyContinue

    $re = if (Test-WinReEnabled) {
        'Windows Recovery enabled'
    }
    else {
        'WINDOWS RECOVERY NOT ENABLED: run reagentc /enable as admin'
    }

    $after = @(Get-Partition -DiskNumber $Disk.Number -ErrorAction SilentlyContinue)
    $end = ($after | ForEach-Object { [int64]$_.Offset + [int64]$_.Size } | Measure-Object -Maximum).Maximum
    $tail = [int64]$Disk.Size - [int64]$end
    $cNow = ($after | Where-Object { $_.PartitionNumber -eq $SystemPartition.PartitionNumber } | Select-Object -First 1).Size

    $recNow = if (@($after | Where-Object { $_.GptType -eq $script:RecoveryGuid }).Count) {
        'recovery partition after C:'
    }
    else {
        'recovery tools now on C: (no recovery partition)'
    }

    $line = "C: $([math]::Round($cNow / 1GB)) GB, $recNow, $([math]::Round($tail / 1GB)) GB unpartitioned at the end. $re"
    
    if ($step -ne 'done') {
        return @{ ok = $false; line = "stopped at '$step' ($moveError). $line" }
    }

    return @{ ok = ($tail -ge [int64]($Want * 0.95)) -and ($re -like 'Windows Recovery enabled'); line = $line }
}

# Installs and activates a retail key. The key is never written to the log.
function Set-WindowsKey {

    param([string]$Key)

    $slmgr = Join-Path $env:SystemRoot 'System32\slmgr.vbs'
    $slmgrOutput = (& cscript.exe //nologo $slmgr /ipk $Key 2>&1 | Out-String) -replace [regex]::Escape($Key), '[key]'
    
    if ($LASTEXITCODE -ne 0 -or $slmgrOutput -match 'Error') {
        Write-Log "Windows key not accepted: $slmgrOutput" 'WARN'
        $script:LastActivationError = "the key was refused. $($slmgrOutput.Trim())"
        return $false
    }

    $slmgrOutput = (& cscript.exe //nologo $slmgr /ato 2>&1 | Out-String) -replace [regex]::Escape($Key), '[key]'
    
    if ($LASTEXITCODE -ne 0 -or $slmgrOutput -match 'Error') {
        Write-Log "Activation failed: $slmgrOutput" 'WARN'
        $script:LastActivationError = "the key was installed, but Windows could not activate with it. $($slmgrOutput.Trim())"
        return $false
    }
    
    Write-Log 'Windows key installed and activated'
    
    return $true
}