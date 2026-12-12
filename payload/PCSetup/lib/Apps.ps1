# App installation: the shop's own copy on the drive first (Library\Apps\<app id>), then winget. Winget installs are saved to the drive for next time.

# What setup tried for the app or driver being installed and how each try ended. Error messages and the checklist list them.
$script:InstallAttempts = @()

function Add-InstallAttempt {

    param([string]$Text)

    $script:InstallAttempts = @($script:InstallAttempts) + $Text

}

function Initialize-Winget {

    if (-not (Get-Command winget.exe -ErrorAction SilentlyContinue)) {
        try {
            Add-AppxPackage -RegisterByFamilyName -MainPackage Microsoft.DesktopAppInstaller_8wekyb3d8bbwe -ErrorAction Stop
        }
        catch {
            Write-Log "winget register failed: $_" 'WARN'
        }

        Start-Sleep -Seconds 10
    }

    return [bool](Get-Command winget.exe -ErrorAction SilentlyContinue)

}

function Install-WingetApp {

    param([string]$Id, [int]$TimeoutMinutes = 30, [string]$Source = 'winget', [string]$Location = '')

    $wg = (Get-Command winget.exe).Source

    # Microsoft Store apps (source msstore) use the Store product ID, e.g. 9MV0B5HZVK9Z for the Xbox app.
    $wingetArguments = "install --id $Id --exact --source $Source --silent --accept-package-agreements --accept-source-agreements --disable-interactivity"

    # Some packages refuse to install without a folder (Battle.net's says InstallLocationRequired), so apps.json can give one as "wingetLocation".
    if ($Location) {
        $wingetArguments += " --location `"$Location`""
    }
    $code = Invoke-Installer -File $wg -Arguments $wingetArguments -TimeoutMinutes $TimeoutMinutes

    # 0 = installed, 0x8A15002B (-1978335189) = already current.
    return ($code -eq 0 -or $code -eq -1978335189)
}

function Resolve-UsbFile {

    param([string]$UsbRoot, [string]$Rel)

    if (-not $UsbRoot -or -not $Rel) {
        return $null
    }

    # "usb" paths in apps.json are relative to the Library folder on the USB (your offline installers).
    $filePath = Join-Path (Get-LibraryFolder $UsbRoot) ($Rel -replace '/', '\')

    if (Test-Path -LiteralPath $filePath) {
        return (Resolve-Path -LiteralPath $filePath).Path
    }

    return $null
}

# Each app's own folder on the drive: Library\Apps\<app id>, for example Library\Apps\3dmark. An installer copied there is used before winget, whatever its file name.
function Get-AppFolder {

    param([string]$UsbRoot, $App)

    return (Join-Path (Join-Path (Get-LibraryFolder $UsbRoot) 'Apps') ([string]$App.id))

}

# The drive copy of an app: its "usb" file from apps.json when that exists, otherwise the newest installer in its own folder. $null when the drive has none.
function Find-AppInstaller {

    param($App, [string]$UsbRoot)

    if (-not $UsbRoot -or -not $App) {
        return $null
    }

    $usbFile = Resolve-UsbFile $UsbRoot $App.usb

    if ($usbFile) {
        return $usbFile
    }

    # Newest by the version in the file name, so an old copy left beside a new one is not used.
    $newestInstaller = Get-ChildItem -LiteralPath (Get-AppFolder $UsbRoot $App) -File -ErrorAction SilentlyContinue | Where-Object { -not $_.Name.StartsWith('.') -and $_.Extension -in '.exe', '.msi' } | Sort-Object { Get-VersionKey $_.BaseName } -Descending | Select-Object -First 1

    if ($newestInstaller) {
        return $newestInstaller.FullName
    }

    return $null

}

# The silent switches for a drive copy, or $null when none are known (the technician then clicks through it):
# 1. From the winget manifest saved beside it, when setup downloaded it with winget (InstallerSwitches Silent and Custom, or the standard switches for its installer type).
# 2. Otherwise apps.json "args".
# 3. Otherwise Windows Installer's standard switches for an .msi.
function Get-InstallerSwitches {

    param($App, [string]$InstallerPath)

    $manifestFile = Get-ChildItem -LiteralPath (Split-Path -Parent $InstallerPath) -Filter '*.yaml' -File -ErrorAction SilentlyContinue | Where-Object { -not $_.Name.StartsWith('.') } | Select-Object -First 1

    if ($manifestFile) {

        $manifestSwitches = Get-ManifestSwitches (Get-Content -LiteralPath $manifestFile.FullName -Raw -Encoding UTF8) (Split-Path -Leaf $InstallerPath)

        if ($null -ne $manifestSwitches) {
            return $manifestSwitches
        }
    }

    if ($App.args) {
        return [string]$App.args
    }

    if ($InstallerPath -match '\.msi$') {
        return '/qn /norestart'
    }

    return $null

}

# Reads the silent switches from a winget manifest's text. The installer type comes from the file name winget gave the download (for example Steam_2.10_Machine_X86_nullsoft_en-US.exe), or else from the manifest.
# shortcut: a manifest listing several installers with different Silent switches uses the first one; if that copy then fails, setup falls back to winget.
function Get-ManifestSwitches {

    param([string]$ManifestText, [string]$InstallerName)

    $silentSwitch = [regex]::Match($ManifestText, '(?m)^\s*Silent:\s*(.+?)\s*$').Groups[1].Value.Trim([char[]]"'`"")
    $customSwitch = [regex]::Match($ManifestText, '(?m)^\s*Custom:\s*(.+?)\s*$').Groups[1].Value.Trim([char[]]"'`"")

    $installerType = [regex]::Match($InstallerName, '_(nullsoft|inno|msi|wix|burn|exe)_', 'IgnoreCase').Groups[1].Value

    if (-not $installerType) {
        $installerType = [regex]::Match($ManifestText, '(?m)^\s*InstallerType:\s*(\w+)').Groups[1].Value
    }

    if (-not $silentSwitch) {

        $silentSwitch = switch ($installerType.ToLowerInvariant()) {
            'nullsoft' { '/S' }
            'inno' { '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP-' }
            'msi' { '/qn /norestart' }
            'wix' { '/qn /norestart' }
            'burn' { '/quiet /norestart' }
            default { '' }
        }
    }

    if (-not $silentSwitch) {
        return $null
    }

    return ("$silentSwitch $customSwitch").Trim()

}

# Saves the installer winget just used into the app's folder on the drive, with winget's manifest beside it, so the next build installs it from the drive (offline too).
# Only when the folder has no installer yet and settings.json "saveWingetDownloads" is on. Store apps cannot be downloaded this way.
function Save-WingetDownload {

    param($App, [string]$UsbRoot, [int]$TimeoutMinutes = 30)

    if (-not $UsbRoot -or -not $App.winget -or ($App.wingetSource -and $App.wingetSource -ne 'winget')) {
        return
    }

    if (-not (Read-Config 'settings.json').saveWingetDownloads) {
        return
    }

    $appFolder = Get-AppFolder $UsbRoot $App

    try {
        [void](New-Item -ItemType Directory -Path $appFolder -Force -ErrorAction Stop)
    }
    catch {
        Write-Log "Could not make $appFolder for $($App.name) (is the drive read-only?): $_" 'WARN'
        return
    }

    $wingetPath = (Get-Command winget.exe).Source
    $downloadCode = Invoke-Installer -File $wingetPath -Arguments "download --id $($App.winget) --exact --source winget --download-directory `"$appFolder`" --skip-dependencies --accept-package-agreements --accept-source-agreements --disable-interactivity" -TimeoutMinutes $TimeoutMinutes

    if ($downloadCode -eq 0) {
        Write-Log "Saved $($App.name) to the drive ($appFolder), so the next build installs it from there"
    }
    else {
        Write-Log "Could not save $($App.name) to the drive: winget download exit $downloadCode" 'WARN'
    }

}

# Updates an app just installed from a drive copy that setup saved itself, which may be months old.
# Copies the shop put on the drive stay at the version the shop chose. Only the ones setup saved have winget's manifest beside them.
function Update-SavedApp {

    param($App, [string]$InstallerPath, [int]$TimeoutMinutes = 30)

    if (-not (Get-ChildItem -LiteralPath (Split-Path -Parent $InstallerPath) -Filter '*.yaml' -File -ErrorAction SilentlyContinue)) {
        return
    }

    # A failed update leaves the installed version working, so the exit code (which is also not 0 when there is no update) is only logged.
    $wingetPath = (Get-Command winget.exe).Source
    $updateCode = Invoke-Installer -File $wingetPath -Arguments "upgrade --id $($App.winget) --exact --source winget --silent --accept-package-agreements --accept-source-agreements --disable-interactivity" -TimeoutMinutes $TimeoutMinutes

    Write-Log "Checked $($App.name) for a newer version: winget upgrade exit $updateCode"

}

# Runs a drive copy with its silent switches and returns its exit code.
function Invoke-AppInstaller {

    param([string]$InstallerPath, [string]$Switches, [int]$TimeoutMinutes)

    if ($InstallerPath -match '\.msi$') {
        return (Invoke-Installer -File 'msiexec.exe' -Arguments "/i `"$InstallerPath`" $Switches" -TimeoutMinutes $TimeoutMinutes)
    }

    return (Invoke-Installer -File $InstallerPath -Arguments $Switches -TimeoutMinutes $TimeoutMinutes)

}

# Turns every installer in Library\Apps\Extra on the USB drive into an app for the setup window, so adding an app is copying its installer there and removing it is deleting the file.
# They are listed under Optional, unticked. An .msi installs silently with Windows Installer's standard switches; an .exe has no standard silent switch, so it goes on the "Your turn" checklist for the technician to click through.
function Get-ExtraInstallerApps {

    param([string]$UsbRoot)

    if (-not $UsbRoot) {
        return @()
    }

    $extraInstallersFolder = Join-Path (Join-Path (Get-LibraryFolder $UsbRoot) 'Apps') 'Extra'

    if (-not (Test-Path -LiteralPath $extraInstallersFolder)) {
        return @()
    }

    # Names starting with a dot include the "._" metadata files macOS leaves on USB drives, which are not installers.
    $installerFiles = @(Get-ChildItem -LiteralPath $extraInstallersFolder -File | Where-Object { -not $_.Name.StartsWith('.') -and $_.Extension -in '.msi', '.exe' } | Sort-Object Name)

    # Silent switches the shop typed in the Shop settings window, by file name (shop.json "extraInstallerSwitches").
    $shopInstallerSwitches = (Get-ShopSettings).extraInstallerSwitches

    foreach ($installerFile in $installerFiles) {

        # The id comes from the whole file name, extension included, so setup.exe and setup.msi stay two apps. It stays the same across restarts, so the technician's choices carry over.
        $extraAppId = 'extra-' + (($installerFile.Name.ToLowerInvariant() -replace '[^a-z0-9]+', '-').Trim('-'))

        $extraApp = [ordered]@{
            id = $extraAppId
            name = $installerFile.BaseName
            group = 'utility'
            default = $false
            usb = "Apps/Extra/$($installerFile.Name)"
        }

        $shopSwitches = ''

        if ($shopInstallerSwitches) {
            $shopSwitches = [string]$shopInstallerSwitches.($installerFile.Name)
        }

        if ($shopSwitches) {
            $extraApp.args = $shopSwitches
        }
        elseif ($installerFile.Extension -eq '.msi') {
            $extraApp.args = '/qn /norestart'
        }
        else {
            $extraApp.interactive = $true
        }

        [pscustomobject]$extraApp
    }

}


# Applies the shop's software choices from shop.json to the app list, and adds the shop's own winget apps.
# Each choice is one of: "always" (installed, not shown), "ticked" (shown, ticked), "offered" (shown, unticked) or "hidden" (never installed or shown).
# Apps without a choice keep the defaults from apps.json, so a drive without shop settings is unchanged.
function Set-ShopAppChoices {

    param($Apps, $ShopSettings)

    $appList = @($Apps)

    # Winget apps the shop added in the Shop settings window. Their ids start with "shop-" so they can never replace a built-in app.
    foreach ($shopApp in @($ShopSettings.extraApps)) {

        if (-not $shopApp -or -not $shopApp.winget -or -not $shopApp.name) {
            continue
        }

        $shopAppId = 'shop-' + (([string]$shopApp.winget).ToLowerInvariant() -replace '[^a-z0-9]+', '-')

        $appList += [pscustomobject]@{ id = $shopAppId; name = [string]$shopApp.name; group = 'utility'; winget = [string]$shopApp.winget; default = $false }
    }

    $choices = $ShopSettings.apps

    if (-not $choices) {
        return $appList
    }

    foreach ($app in $appList) {

        $choiceProperty = $choices.PSObject.Properties[$app.id]

        if (-not $choiceProperty) {
            continue
        }

        # Each choice sets all three flags, so a choice always wins over whatever apps.json said.
        $flags = switch ([string]$choiceProperty.Value) {
            'always' {
                @{ always = $true; default = $true; hidden = $false }
            }
            'ticked' {
                @{ always = $false; default = $true; hidden = $false }
            }
            'offered' {
                @{ always = $false; default = $false; hidden = $false }
            }
            'hidden' {
                @{ always = $false; default = $false; hidden = $true }
            }
            default {
                $null
            }
        }

        if (-not $flags) {
            continue
        }

        foreach ($flagName in $flags.Keys) {
            $app | Add-Member -NotePropertyName $flagName -NotePropertyValue $flags[$flagName] -Force
        }
    }

    return $appList

}


# True when an app can only be installed by downloading it: it has a winget package and no installer on the drive that Install-App could use instead.
function Test-AppNeedsInternet {

    param($App, [string]$UsbRoot)

    # Portable and unelevated apps only ever install from the drive.
    if (-not $App.winget -or $App.portable -or $App.unelevated) {
        return $false
    }

    $installerFile = Find-AppInstaller $App $UsbRoot

    if (-not $installerFile) {
        return $true
    }

    # A drive copy with no known silent switches is skipped in favour of winget, unless the app is one people click through anyway.
    return (-not $App.interactive -and $null -eq (Get-InstallerSwitches $App $installerFile))

}

function Install-App {

    # Returns 'ok', 'failed', 'manual' (technician must click through it), or 'started' (installer opened and left running).

    param($App, [string]$UsbRoot, [bool]$HasWinget, [int]$TimeoutMinutes = 30, [string]$BoardPath = '')

    $script:InstallAttempts = @()

    if ($App.portable) {

        $src = Resolve-UsbFile $UsbRoot $App.portable

        if (-not $src) {
            Add-InstallAttempt "Its files were not found on the setup drive. Setup looked for $($App.portable) in the drive's Library folder."
            return 'failed'
        }

        $dst = Join-Path $env:ProgramFiles $App.name
        & robocopy.exe $src $dst /E /R:1 /W:1 /NFL /NDL /NJH /NJS /NP /XF ._* .DS_Store | Out-Null
        $exe = Get-ChildItem -LiteralPath $dst -Filter '*.exe' -ErrorAction SilentlyContinue | Where-Object { $_.Name -notlike '._*' } | Select-Object -First 1
        
        if (-not $exe) {
            Write-Log "No program found in $dst for $($App.name)" 'WARN'
            Add-InstallAttempt "Copied $src to $dst (robocopy exit code $LASTEXITCODE), but there is no .exe file in that folder."
            return 'failed'
        }
        
        $shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut("$env:ProgramData\Microsoft\Windows\Start Menu\Programs\$($App.name).lnk")
        $shortcut.TargetPath = $exe.FullName
        $shortcut.Save()
        
        return 'ok'
    }

    $file = Find-AppInstaller $App $UsbRoot

    # The app's own folder wins over the copy in the motherboard's folder, which can be older.
    if (-not $file -and $App.boardFile -and $BoardPath) {
        $hit = Get-ChildItem -LiteralPath $BoardPath -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -match $App.boardFile -and $_.Name -notlike "._*" } | Select-Object -First 1

        if ($hit) {
            $file = $hit.FullName
        }
    }

    $wingetSource = if ($App.wingetSource) {
        [string]$App.wingetSource
    }
    else {
        'winget'
    }

    $canUseWinget = $HasWinget -and $App.winget -and -not $App.unelevated

    # Said up front, so a failure also lists the ways of installing it that were not open to setup.
    if (-not $file) {
        Add-InstallAttempt "No installer on the setup drive. Setup looked in Library\Apps\$($App.id)."
    }

    if ($App.winget -and -not $App.unelevated -and -not $HasWinget) {
        Add-InstallAttempt 'It could not be downloaded, because the PC was offline or winget (Windows'' app installer) is missing.'
    }

    # Installers that need clicks: winget first, since its package installs silently; otherwise the drive copy.
    if ($App.interactive) {

        if ($canUseWinget) {

            if (Install-WingetApp $App.winget $TimeoutMinutes $wingetSource ([string]$App.wingetLocation)) {
                return 'ok'
            }

            Add-InstallAttempt "Download with winget failed: $script:LastRunResult"
        }

        # "startOnly" installers (Riot's) are opened and left for the technician; setup does not wait, and nothing goes on the checklist. A restart closes an unfinished one.
        if ($file -and $App.startOnly) {
            # Riot's own switches skip its Install button. Start-Process rejects an empty argument list, so a lone space stands in for none.
            $startArguments = if ($App.args) {
                [string]$App.args
            }
            else {
                ' '
            }

            Start-Process -FilePath $file -ArgumentList $startArguments
            Write-Log "Started $($App.name)'s installer without waiting; finish it before the restart, or install it later"
            return 'started'
        }

        if ($file -or $App.url) {
            return 'manual'
        }

        return 'failed'
    }

    # Apps that must install as the signed-in user (Spotify) use the drive copy only; winget would install them as administrator.
    if ($App.unelevated) {

        if (-not $file) {
            return 'manual'
        }

        $code = Invoke-Unelevated -File $file -Arguments $App.args

        if ($code -eq 0) {
            return 'ok'
        }
        else {
            Add-InstallAttempt "The installer on the drive ($file) failed with exit code $(Format-ErrorCode $code)."
            return 'manual'
        }
    }

    # The shop's own copy on the drive comes first, so the app installs offline and at the version the shop chose.
    if ($file) {

        $switches = Get-InstallerSwitches $App $file

        if ($null -eq $switches) {
            Write-Log "No silent switches known for $file, so winget is tried instead" 'WARN'
            Add-InstallAttempt "The installer on the drive ($file) was not run, because setup does not know how to run it without clicks."
        }
        else {

            $code = Invoke-AppInstaller $file $switches $TimeoutMinutes

            # 3010 = installed, restart needed; 1638 = this or a newer version is already installed (Visual C++ runtimes).
            if ($code -eq 0 -or $code -eq 3010 -or $code -eq 1638) {

                if ($canUseWinget -and $wingetSource -eq 'winget') {
                    Update-SavedApp $App $file $TimeoutMinutes
                }

                return 'ok'
            }

            Write-Log "Drive copy of $($App.name) failed (exit $code), trying winget" 'WARN'
            Add-InstallAttempt "The installer on the drive failed: $script:LastRunResult"
        }
    }

    if ($canUseWinget) {

        if (Install-WingetApp $App.winget $TimeoutMinutes $wingetSource ([string]$App.wingetLocation)) {

            if (-not $file) {
                Save-WingetDownload $App $UsbRoot $TimeoutMinutes
            }

            return 'ok'
        }

        Write-Log "winget failed for $($App.name)" 'WARN'
        Add-InstallAttempt "Download with winget failed: $script:LastRunResult"
    }

    # A drive copy the technician can click through, or a download page, goes on the checklist.
    if (($file -and ($App.interactiveFallback -or $null -eq (Get-InstallerSwitches $App $file))) -or (-not $file -and $App.url)) {
        return 'manual'
    }

    return 'failed'

}

# The names of everything installed on this PC: Windows' list of installed programs, plus the Start menu, which also covers Store apps.
function Get-InstalledAppNames {

    $uninstallKeys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'

    $programNames = @(Get-ItemProperty -Path $uninstallKeys -ErrorAction SilentlyContinue | ForEach-Object { [string]$_.DisplayName })
    $startMenuNames = @(Get-StartApps -ErrorAction SilentlyContinue | ForEach-Object { [string]$_.Name })

    return @($programNames + $startMenuNames | Where-Object { $_ } | Select-Object -Unique)

}

# The selected apps that are not on this PC. Some installers report success without installing anything, and apps left for the technician may be skipped, so this looks at the PC itself.
# Apps without an "installedName" in apps.json (runtimes, the shop's own apps, and Riot's installer, which may be left unfinished) are not checked.
function Get-MissingApps {

    param($Apps, $Selection, [string[]]$InstalledNames)

    $selectedIds = @($Apps | Where-Object { $_.group -in 'core', 'gaming', 'utility' -and @($Selection.skipApps) -notcontains $_.id } | ForEach-Object { $_.id }) + @($Selection.rgb)

    if ($Selection.ryzen) {
        $selectedIds += 'ryzenmaster'
    }

    if ($Selection.xtu) {
        $selectedIds += 'xtu'
    }

    if ($Selection.samsung) {
        $selectedIds += 'magician'
    }

    foreach ($app in $Apps) {
        if ($selectedIds -contains $app.id -and $app.installedName -and -not @($InstalledNames -match $app.installedName).Count) {
            $app
        }
    }

}

# True for NVIDIA cards that current drivers no longer support. The 580 driver series is the last for Maxwell (GTX 745 to 980 Ti), Pascal (GT 1030 to GTX 1080 Ti, TITAN X and Xp) and Volta (TITAN V).
# GTX 16, RTX and TITAN RTX cards are newer and use the current driver.
function Test-LegacyNvidiaGpu {

    param([string]$GpuName)

    return ($GpuName -match 'GTX\s*(7[45]0|9[5-8]0|10[5-8]0)|GT\s*10[13]0|TITAN\s*(X|Xp|V)(\s|$)|Quadro\s*[MP]\d')

}

function Install-GpuPackage {

    param([string]$Vendor, [string]$UsbRoot, $Settings, [string]$SevenZip, [string]$TempDir)

    $script:InstallAttempts = @()

    function First([string]$glob) {

        Get-ChildItem -Path (Join-Path $UsbRoot ($glob -replace '/', '\')) -ErrorAction SilentlyContinue | Where-Object { $_.Name -notlike "._*" } | Sort-Object { Get-VersionKey $_.BaseName } -Descending | Select-Object -First 1

    }   # newest version, not alphabetical (621 vs 1000)
    
    switch ($Vendor) {

        'NVIDIA' {

            $driverFile = First $Settings.gpu.nvidiaDriverGlob

            # Older cards get the older driver kept for them, when the drive has one. Without it they try the current driver, which fails and goes on the checklist.
            $legacyGpuName = @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | Where-Object { Test-LegacyNvidiaGpu $_.Name } | ForEach-Object { $_.Name }) | Select-Object -First 1

            if ($legacyGpuName -and $Settings.gpu.nvidiaLegacyDriverGlob) {

                $legacyDriverFile = First $Settings.gpu.nvidiaLegacyDriverGlob

                if ($legacyDriverFile) {
                    Write-Log "$legacyGpuName is not supported by current NVIDIA drivers, so the older driver $($legacyDriverFile.Name) is used"
                    $driverFile = $legacyDriverFile
                }
                else {
                    Write-Log "$legacyGpuName needs an older NVIDIA driver, but none is in $($Settings.gpu.nvidiaLegacyDriverGlob)" 'WARN'
                }
            }

            if (-not $driverFile) {
                Add-InstallAttempt "No NVIDIA driver on the setup drive. Setup looked for $($Settings.gpu.nvidiaDriverGlob)."
                return 'failed'
            }

            if ($legacyGpuName -and -not $legacyDriverFile) {
                Add-InstallAttempt "This PC has a $legacyGpuName, which current NVIDIA drivers do not support, and the drive has no older driver for it (setup looked for $($Settings.gpu.nvidiaLegacyDriverGlob))."
            }

            $out = Join-Path $TempDir 'NVIDIA'

            if (-not $SevenZip) {
                Add-InstallAttempt 'The driver could not be unpacked, because 7-Zip is not in Tools\7-Zip on the setup drive.'
                return 'failed'
            }

            if ((Expand-Package $driverFile.FullName $out $SevenZip) -ne 0) {
                Add-InstallAttempt "Unpacking $($driverFile.Name) had a problem: $script:LastRunResult"
            }
            
            $exitCode = Invoke-Installer -File (Join-Path $out 'setup.exe') -Arguments '-s -noreboot -noeula -nofinish -nosplash' -TimeoutMinutes 30

            # Kept now, because installing the NVIDIA app below replaces it.
            $driverRunResult = $script:LastRunResult

            $appInstaller = First $Settings.gpu.nvidiaApp
            
            if ($appInstaller) {
                [void](Invoke-Installer -File $appInstaller.FullName -Arguments '-s -noreboot -noeula -nofinish -nosplash' -TimeoutMinutes 15)
            }
            
            if ($exitCode -eq 0 -or $exitCode -eq 1) {
                return 'ok'
            }
            else {
                Add-InstallAttempt "The driver $($driverFile.Name) did not install: $driverRunResult"
                return 'failed'
            }
        }

        'AMD' {

            $driverFile = First $Settings.gpu.amd

            if (-not $driverFile) {
                Add-InstallAttempt "No AMD driver on the setup drive. Setup looked for $($Settings.gpu.amd)."
                return 'manual'
            }

            $exitCode = Invoke-Installer -File $driverFile.FullName -Arguments "-INSTALL -LOG `"$(Join-Path $script:LogDir 'amd-install.log')`"" -TimeoutMinutes 40

            if ($exitCode -eq 0) {
                return 'ok'
            }
            else {
                Add-InstallAttempt "The driver $($driverFile.Name) did not install by itself: $script:LastRunResult"
                return 'manual'
            }

        }

        'INTEL' {

            $driverFile = First $Settings.gpu.intel

            if (-not $driverFile) {
                Add-InstallAttempt "No Intel driver on the setup drive. Setup looked for $($Settings.gpu.intel)."
                return 'manual'
            }

            # Intel's installer: -s silent, -o overwrite an existing driver (Intel support article 000006773).
            $exitCode = Invoke-Installer -File $driverFile.FullName -Arguments '-s -o' -TimeoutMinutes 30

            if ($exitCode -eq 0 -or $exitCode -eq 3010) {
                return 'ok'
            }
            else {
                Add-InstallAttempt "The driver $($driverFile.Name) did not install by itself: $script:LastRunResult"
                return 'manual'
            }

        }
    }
    
    return 'ok'
}