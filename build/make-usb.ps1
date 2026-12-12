# Open PC Setup: prepares a Ventoy USB drive from Windows.
#
# Install Ventoy on the drive first (https://www.ventoy.net, see docs/GETTING-STARTED.md).
# Then copy build\config.example.env to build\config.env, edit it, and run one of these commands in PowerShell from the project folder:
#
#   build\make-usb.ps1 all <windows.iso>     everything below, then verify (a new drive)
#   build\make-usb.ps1 ventoy <windows.iso>  Windows ISO, boot menu, answer file
#   build\make-usb.ps1 scripts               setup scripts and your Installers folder
#   build\make-usb.ps1 library               your Library folder (board drivers, offline installers; resumable)
#   build\make-usb.ps1 universal             builds INSTALLERS_DIR\Universal from your Library (needs Python 3 and 7-Zip)
#   build\make-usb.ps1 tools                 test tools from their publishers (pinned versions and checksums)
#   build\make-usb.ps1 gpuz <GPU-Z.exe>      a GPU-Z you downloaded by hand (its site blocks scripted downloads)
#   build\make-usb.ps1 linux                 the extra boot images listed in LINUX_IMAGES (steamos needs Python 3)
#   build\make-usb.ps1 verify                checks the drive matches this project and your folders
#   build\make-usb.ps1 check-updates         compares your staged installers with the vendors' latest
#
# If Windows refuses to run the script because it was downloaded, start it like this instead:
#   powershell -ExecutionPolicy Bypass -File build\make-usb.ps1 <command>
#
# The script never partitions or formats anything. It only writes to the Ventoy data partition of a USB drive that passes the checks in Assert-VentoyDrive.

param(

    # The command to run, from the list above.
    [string]$Command = '',

    # Anything the command needs, such as the path to the Windows ISO.
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$CommandArguments = @()

)

# Stop on the first error, so a failed step never looks like it worked.
$ErrorActionPreference = 'Stop'

# The project folder (one level above build\), so the script works from any current folder.
$script:ProjectRoot = Split-Path -Parent $PSScriptRoot

# Sent with every download, so publishers can see what is downloading their files.
$script:DownloadUserAgent = 'open-pc-setup (+https://github.com/; build script)'

# curl.exe ships with Windows 10 and 11. In Windows PowerShell 5.1 a plain "curl" is an alias for Invoke-WebRequest, so the program name is spelled out.
# Other systems (where the tests also run) call it plain curl.
if ($env:OS -eq 'Windows_NT') {
    $script:CurlProgram = 'curl.exe'
}
else {
    $script:CurlProgram = 'curl'
}

# Memtest86+ (GPL, free RAM tester). Version and checksum pinned from memtest.org/download/<v>/sha256sum.txt.
$script:MemtestVersion = '9.00'
$script:MemtestSha256 = '55d378c0d7d2e1a99edb6a1ff4bd5c78c179801b1f7cfe5893786c397bc19702'

# The settings from config.env, read when a command starts.
$script:Config = $null

# Where the Ventoy data partition is, filled in by Assert-VentoyDrive before anything is written.
$script:VentoyDataFolder = $null


# Helpers

# Reads build\config.env (or the example settings) and returns every setting, with defaults for the ones it leaves out or leaves empty.
# The file uses shell syntax (NAME="value"), so the same file works with make-usb.sh on macOS and Linux.
function Import-BuildConfig {

    param([string]$ConfigPath)

    $buildSettings = [ordered]@{
        LIBRARY_DIR              = ''
        INSTALLERS_DIR           = ''
        VENTOY_MOUNT             = ''
        DRIVE_MIN_GB             = '16'
        DRIVE_MAX_GB             = '4096'
        TIME_ZONE                = 'UTC'
        LOCALE                   = 'en-US'
        INPUT_LOCALE             = '0409:00000409'
        EDITION_KEY              = 'YTMG3-N6DKC-DKB77-7M9GH-8HVX7'
        LINUX_IMAGES             = 'memtest'
        YCRUNCHER_ACCEPT_LICENSE = 'no'
    }

    foreach ($configLine in [IO.File]::ReadAllLines($ConfigPath)) {

        # Only NAME=value lines are settings. Comments and blank lines are skipped.
        $settingMatch = [regex]::Match($configLine, '^\s*([A-Z_][A-Z0-9_]*)=(.*)$')

        if (-not $settingMatch.Success) {
            continue
        }

        $settingName = $settingMatch.Groups[1].Value
        $settingValue = $settingMatch.Groups[2].Value.Trim()

        # Values may be wrapped in double or single quotes, as in a shell script.
        $isQuoted = $settingValue.Length -ge 2 -and ($settingValue[0] -eq '"' -or $settingValue[0] -eq "'") -and $settingValue[-1] -eq $settingValue[0]

        if ($isQuoted) {
            $settingValue = $settingValue.Substring(1, $settingValue.Length - 2)
        }

        # An empty value keeps the default, as ${NAME:-default} does in make-usb.sh.
        if ($settingValue -ne '') {
            $buildSettings[$settingName] = $settingValue
        }
    }

    # Folder settings may be relative to the current folder; the copy functions need full paths.
    foreach ($folderSettingName in @('LIBRARY_DIR', 'INSTALLERS_DIR')) {

        if ($buildSettings[$folderSettingName] -ne '') {
            $buildSettings[$folderSettingName] = Resolve-FullPath $buildSettings[$folderSettingName]
        }
    }

    # The size limits must be whole numbers, because they guard against writing to the wrong drive.
    foreach ($sizeSettingName in @('DRIVE_MIN_GB', 'DRIVE_MAX_GB')) {

        $parsedSize = [int64]0

        if (-not [int64]::TryParse($buildSettings[$sizeSettingName], [ref]$parsedSize)) {
            throw "config.env: $sizeSettingName=$($buildSettings[$sizeSettingName]) is not a whole number of GB. Open build\config.env and set it to a number on its own, such as 64"
        }

        $buildSettings[$sizeSettingName] = $parsedSize
    }

    return $buildSettings

}


# Returns the settings file to use. Your settings live in build\config.env; without it, the example settings are used so the script still runs.
function Get-BuildConfigPath {

    $configPath = Join-RelativePath $script:ProjectRoot 'build/config.env'

    if (-not (Test-Path -LiteralPath $configPath -PathType Leaf)) {
        return (Join-RelativePath $script:ProjectRoot 'build/config.example.env')
    }

    return $configPath

}


# Turns a path that may be relative to PowerShell's current folder into a full path. The file does not need to exist.
function Resolve-FullPath {

    param([string]$PathToResolve)

    return $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($PathToResolve)

}


# Joins a folder and a relative path that may use / between its parts. Windows accepts both separators.
function Join-RelativePath {

    param([string]$BaseFolder, [string]$RelativePath)

    return [IO.Path]::Combine($BaseFolder, $RelativePath)

}


# Writes text as UTF-8 without a byte order mark, the same bytes make-usb.sh writes.
function Write-Utf8File {

    param([string]$FilePath, [string]$FileText)

    [IO.File]::WriteAllText($FilePath, $FileText, (New-Object System.Text.UTF8Encoding $false))

}


# Prints a file's SHA-256 checksum in lower case, as published checksums are written.
function Get-FileSha256 {

    param([string]$FilePath)

    return (Get-FileHash -LiteralPath $FilePath -Algorithm SHA256).Hash.ToLowerInvariant()

}


# True when the path is the folder itself or anything inside it. Windows paths are compared without regard to case.
function Test-PathInsideFolder {

    param([string]$InnerPath, [string]$OuterFolder)

    $directorySeparator = [string][IO.Path]::DirectorySeparatorChar
    $innerFullPath = [IO.Path]::GetFullPath($InnerPath).TrimEnd('\', '/') + $directorySeparator
    $outerFullPath = [IO.Path]::GetFullPath($OuterFolder).TrimEnd('\', '/') + $directorySeparator

    return $innerFullPath.StartsWith($outerFullPath, [StringComparison]::OrdinalIgnoreCase)

}


# Finds Python 3 for the steps that need it: the py launcher that python.org's installer adds, or python3 or python on the PATH.
# Returns the program and the arguments that come before the script, or $null when there is no Python.
function Get-PythonCommand {

    $pythonLauncher = Get-Command py -CommandType Application -ErrorAction SilentlyContinue

    if ($pythonLauncher) {
        return @{ program = $pythonLauncher.Source; arguments = @('-3') }
    }

    foreach ($pythonName in @('python3', 'python')) {

        $pythonProgram = Get-Command $pythonName -CommandType Application -ErrorAction SilentlyContinue

        if ($pythonProgram) {
            return @{ program = $pythonProgram.Source; arguments = @() }
        }
    }

    return $null

}


# Runs Python 3 with the given arguments, and stops the script when Python is missing or the run fails.
function Invoke-Python {

    param([string]$StepName, [string[]]$PythonArguments)

    # Windows PowerShell 5.1 can turn Python's warnings into a stopping error, so errors are allowed while it runs. The exit code says whether it worked.
    $ErrorActionPreference = 'Continue'

    $pythonCommand = Get-PythonCommand

    if (-not $pythonCommand) {
        throw "$StepName needs Python 3, and it was not found on this computer. Install it from https://www.python.org (tick 'Add python.exe to PATH'), then run this again"
    }

    # -I keeps Python from loading code from the current folder or user settings.
    & $pythonCommand.program @($pythonCommand.arguments + @('-I') + $PythonArguments)

    if ($LASTEXITCODE -ne 0) {
        throw "$StepName failed: the Python script it runs stopped with exit code $LASTEXITCODE. Python's own message above says why. Command: $($pythonCommand.program) $($PythonArguments[0])"
    }

}


# The target drive

# Returns the Ventoy data partition's folder, or $null when there is none.
# VENTOY_MOUNT from config.env is tried first, then the one drive whose name is Ventoy (the name Ventoy gives its data partition).
function Find-VentoyDataFolder {

    param($BuildSettings)

    $configuredMount = [string]$BuildSettings.VENTOY_MOUNT

    if ($configuredMount -ne '') {

        # A bare drive letter such as E: means the root of that drive, not the current folder on it.
        if ($configuredMount -match '^[A-Za-z]:$') {
            $configuredMount += '\'
        }

        if (Test-Path -LiteralPath $configuredMount -PathType Container) {
            return $configuredMount
        }
    }

    $ventoyVolumes = @(Get-Volume | Where-Object { $_.FileSystemLabel -eq 'Ventoy' -and $_.DriveLetter })

    # With two Ventoy drives plugged in the script would have to guess which one to write to, so it refuses instead.
    if ($ventoyVolumes.Count -gt 1) {
        throw "REFUSED: more than one drive is named Ventoy ($(($ventoyVolumes | ForEach-Object { "$($_.DriveLetter):" }) -join ', ')), so it is not clear which one to write to. Nothing was changed. Unplug the others, or set VENTOY_MOUNT in build\config.env to the right drive letter (such as E:)."
    }

    if ($ventoyVolumes.Count -eq 1) {
        return "$($ventoyVolumes[0].DriveLetter):\"
    }

    return $null

}


# The target must be the Ventoy data partition of a USB drive (with Ventoy's VTOYEFI partition), within DRIVE_MIN_GB..DRIVE_MAX_GB, not the drive Windows runs from, and not the drive holding your Library or this project.
# Every command that writes to the drive calls this first. It sets $script:VentoyDataFolder.
function Assert-VentoyDrive {

    $ventoyFolder = Find-VentoyDataFolder $script:Config

    if (-not $ventoyFolder) {
        throw 'REFUSED: no Ventoy drive found. This looks for a drive named Ventoy, the name Ventoy gives a drive when you install it. Plug the drive in, and if it is new, install Ventoy on it first (https://www.ventoy.net). If you renamed the drive, set VENTOY_MOUNT in build\config.env to its drive letter (such as E:).'
    }

    $ventoyFolder = Resolve-FullPath $ventoyFolder

    # The drive letter is the first character of the folder's root, for example E for E:\.
    $driveLetter = [IO.Path]::GetPathRoot($ventoyFolder).Substring(0, 1)

    $dataPartition = Get-Partition -DriveLetter $driveLetter
    $targetDisk = Get-Disk -Number $dataPartition.DiskNumber
    $diskDescription = "disk $($targetDisk.Number) ($($targetDisk.FriendlyName))"

    # USB drives report the USB bus. Internal SATA and NVMe drives report their own bus, and are refused.
    if ([string]$targetDisk.BusType -ne 'USB') {
        throw "REFUSED: $diskDescription is not a USB drive. Windows says it is connected by $($targetDisk.BusType), so it looks like a drive inside this computer. Nothing was changed. Plug the Ventoy drive in by USB, and check VENTOY_MOUNT in build\config.env if you set it."
    }

    if ($targetDisk.IsBoot -or $targetDisk.IsSystem) {
        throw "REFUSED: $diskDescription holds this computer's system (Windows starts from it). Nothing was changed. Check VENTOY_MOUNT in build\config.env, and use a separate USB drive."
    }

    # Ventoy always creates a small partition named VTOYEFI. Without it, this is not a Ventoy drive.
    # Partitions that hold no volume (such as Windows' reserved partition) are skipped.
    $volumeNames = @(Get-Partition -DiskNumber $targetDisk.Number | Get-Volume -ErrorAction SilentlyContinue | ForEach-Object { $_.FileSystemLabel })

    if ($volumeNames -notcontains 'VTOYEFI') {
        throw "REFUSED: $diskDescription has no VTOYEFI partition, so Ventoy is not installed on it, or the install did not finish. Nothing was changed. Install Ventoy on the drive (https://www.ventoy.net). That erases it, so copy anything you need off it first. Partitions found: $(($volumeNames | Where-Object { $_ }) -join ', ')"
    }

    $diskSizeBytes = [int64]$targetDisk.Size
    $diskSizeGigabytes = [math]::Floor($diskSizeBytes / 1000000000)

    if ($diskSizeBytes -lt $script:Config.DRIVE_MIN_GB * 1000000000 -or $diskSizeBytes -gt $script:Config.DRIVE_MAX_GB * 1000000000) {
        throw "REFUSED: $diskDescription is $diskSizeGigabytes GB, outside DRIVE_MIN_GB..DRIVE_MAX_GB ($($script:Config.DRIVE_MIN_GB) to $($script:Config.DRIVE_MAX_GB) GB). Nothing was changed. The limits stop the wrong drive being written to. If this is the right drive, change them in build\config.env."
    }

    # Never write to the drive this project or your Library is stored on.
    if (Test-PathInsideFolder $script:ProjectRoot $ventoyFolder) {
        throw "REFUSED: this project is on the target drive ($ventoyFolder), and copying a drive onto itself could damage the project. Nothing was changed. Move the project ($script:ProjectRoot) to this computer and run it from there."
    }

    if ($script:Config.LIBRARY_DIR -and (Test-PathInsideFolder $script:Config.LIBRARY_DIR $ventoyFolder)) {
        throw "REFUSED: LIBRARY_DIR is on the target drive ($ventoyFolder), and copying a drive onto itself could damage your Library. Nothing was changed. Set LIBRARY_DIR in build\config.env to your master Library on this computer or another drive. It is now $($script:Config.LIBRARY_DIR)."
    }

    $script:VentoyDataFolder = $ventoyFolder

    Write-Host "Ventoy drive: $diskDescription ($diskSizeGigabytes GB) at $ventoyFolder"

}


# Copying (what rsync -rt does in make-usb.sh)

# Lists every file under a folder as paths relative to it, with / between the parts.
# Excluded names are skipped and excluded folders are never opened (Windows refuses access to some, such as System Volume Information).
# Links and junctions are skipped too, as rsync -r does, so a link can never loop or lead outside the folder.
function Get-RelativeFilePaths {

    param([string]$RootFolder, [string[]]$ExcludedNames)

    $relativeFilePaths = New-Object System.Collections.Generic.List[string]
    $foldersToRead = New-Object System.Collections.Generic.Queue[string]
    $foldersToRead.Enqueue('')

    while ($foldersToRead.Count -gt 0) {

        $relativeFolder = $foldersToRead.Dequeue()

        foreach ($childItem in Get-ChildItem -LiteralPath (Join-RelativePath $RootFolder $relativeFolder) -Force) {

            $isExcluded = @($ExcludedNames | Where-Object { $childItem.Name -like $_ }).Count -gt 0
            $isLink = [bool]($childItem.Attributes -band [IO.FileAttributes]::ReparsePoint)

            if ($isExcluded -or $isLink) {
                continue
            }

            $relativePath = $childItem.Name

            if ($relativeFolder -ne '') {
                $relativePath = "$relativeFolder/$($childItem.Name)"
            }

            if ($childItem.PSIsContainer) {
                $foldersToRead.Enqueue($relativePath)
            }
            else {
                $relativeFilePaths.Add($relativePath)
            }
        }
    }

    return $relativeFilePaths.ToArray()

}


# Copies one file through a .part file, so an interrupted copy never looks finished, and keeps the original's modified time.
function Copy-FileThroughPart {

    param([string]$SourcePath, [string]$DestinationPath)

    $partialPath = "$DestinationPath.part"

    [IO.File]::Copy($SourcePath, $partialPath, $true)

    # A read-only or hidden file already at the destination is cleared first, so it can be replaced.
    if ([IO.File]::Exists($DestinationPath)) {
        [IO.File]::SetAttributes($DestinationPath, [IO.FileAttributes]::Normal)
        [IO.File]::Delete($DestinationPath)
    }

    [IO.File]::Move($partialPath, $DestinationPath)
    [IO.File]::SetLastWriteTimeUtc($DestinationPath, [IO.File]::GetLastWriteTimeUtc($SourcePath))

}


# Copies the files in a folder that are missing or different on the drive, and returns their relative paths.
# A file counts as the same when its size matches and its modified time is within 2 seconds (FAT and exFAT drives store times to 2 seconds).
# With -ListOnly nothing is copied, so the result is the list of files that would be: the check verify makes.
# Files on the drive that are not in the source are left alone, as make-usb.sh does.
function Sync-Folder {

    param(

        [string]$SourceFolder,
        [string]$DestinationFolder,

        # Names (wildcards allowed) skipped wherever they appear: macOS leaves ._ and .DS_Store files on shared drives.
        [string[]]$ExcludedNames = @('._*', '.DS_Store'),

        # Paths relative to the source that are never copied, such as config/wifi.json.
        [string[]]$ExcludedPaths = @(),

        [switch]$ListOnly

    )

    $differentFiles = New-Object System.Collections.Generic.List[string]

    foreach ($relativePath in Get-RelativeFilePaths $SourceFolder $ExcludedNames) {

        if ($ExcludedPaths -contains $relativePath) {
            continue
        }

        $sourcePath = Join-RelativePath $SourceFolder $relativePath
        $destinationPath = Join-RelativePath $DestinationFolder $relativePath

        $isSame = $false

        if ([IO.File]::Exists($destinationPath)) {

            $sizeMatches = (New-Object IO.FileInfo $sourcePath).Length -eq (New-Object IO.FileInfo $destinationPath).Length
            $secondsApart = [math]::Abs(([IO.File]::GetLastWriteTimeUtc($sourcePath) - [IO.File]::GetLastWriteTimeUtc($destinationPath)).TotalSeconds)
            $isSame = $sizeMatches -and $secondsApart -le 2
        }

        if ($isSame) {
            continue
        }

        $differentFiles.Add($relativePath)

        if ($ListOnly) {
            continue
        }

        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($destinationPath))

        Copy-FileThroughPart $sourcePath $destinationPath
    }

    return $differentFiles.ToArray()

}


# Answer file

# Fills the answer file template from config.env and writes it to the given path.
# Values are validated so they can't break the XML.
function New-AnswerFile {

    param([string]$AnswerFilePath)

    # Each placeholder, its value, and the pattern the value must match. The patterns only allow characters that are safe inside XML.
    $regionValues = Get-AnswerFileValues

    $placeholderChecks = [ordered]@{
        TIME_ZONE    = @($regionValues.TIME_ZONE, '[A-Za-z0-9 ().+\-]{2,64}')
        LOCALE       = @($regionValues.LOCALE, '[a-z]{2,3}-[A-Za-z]{2,4}(-[A-Za-z]+)?')
        INPUT_LOCALE = @($regionValues.INPUT_LOCALE, '[0-9A-Fa-f]{4}:[0-9A-Fa-f]{8}(;[0-9A-Fa-f]{4}:[0-9A-Fa-f]{8})*')
        EDITION_KEY  = @($regionValues.EDITION_KEY, '[A-Z0-9]{5}(-[A-Z0-9]{5}){4}')
    }

    $templatePath = Join-RelativePath $script:ProjectRoot 'boot/autounattend.template.xml'
    $answerFileText = [IO.File]::ReadAllText($templatePath, [Text.Encoding]::UTF8)

    foreach ($placeholderName in $placeholderChecks.Keys) {

        $placeholderValue = [string]$placeholderChecks[$placeholderName][0]
        $allowedPattern = $placeholderChecks[$placeholderName][1]

        # [regex]::IsMatch is case-sensitive (PowerShell's -match is not), so a lower-case key is caught, and \A..\z must match the whole value.
        if (-not [regex]::IsMatch($placeholderValue, "\A(?:$allowedPattern)\z")) {
            throw "config.env or shop.json: $placeholderName='$placeholderValue' is not valid. Nothing was written to the answer file. Correct it in Shop settings (Windows region and edition) or in build\config.env. build\config.example.env shows what each value should look like"
        }

        $answerFileText = $answerFileText.Replace('{{' + $placeholderName + '}}', $placeholderValue)
    }

    # Any placeholder still left was not filled in, so the template and this script don't match.
    if ($answerFileText.Contains('{{')) {
        throw "the answer file template (boot\autounattend.template.xml) has an unknown placeholder: $([regex]::Match($answerFileText, '\{\{[^}]*\}\}').Value). The template and this script do not match. Download the project again, or undo any change made to the template."
    }

    # Parsing fails (and stops the script) if the finished file is not valid XML.
    try {
        [void]([xml]$answerFileText)
    }
    catch {
        throw "the finished answer file is not valid XML: $($_.Exception.Message)"
    }

    Write-Utf8File $AnswerFilePath $answerFileText

}


# The region and edition for the answer file: config.env's values, replaced by any the shop set in the drive's shop.json ("region").
# The Shop settings window saves the region there, so a shop can change it without editing config.env.
function Get-AnswerFileValues {

    $regionValues = @{
        TIME_ZONE    = $script:Config.TIME_ZONE
        LOCALE       = $script:Config.LOCALE
        INPUT_LOCALE = $script:Config.INPUT_LOCALE
        EDITION_KEY  = $script:Config.EDITION_KEY
    }

    $shopSettingsPath = Join-RelativePath $script:VentoyDataFolder 'PCSetup/shop/shop.json'

    if (-not [IO.File]::Exists($shopSettingsPath)) {
        return $regionValues
    }

    try {
        $shopRegion = ([IO.File]::ReadAllText($shopSettingsPath, [Text.Encoding]::UTF8) | ConvertFrom-Json).region
    }
    catch {
        throw "the drive's shop.json could not be read: $($_.Exception.Message) The answer file was not written, because it might have lost the region set there. Open Shop settings on the drive and save again, or delete PCSetup\shop\shop.json to go back to the defaults"
    }

    # Each shop.json name and the answer file placeholder it fills. Blank values keep config.env's.
    $shopNames = @{ timeZone = 'TIME_ZONE'; locale = 'LOCALE'; inputLocale = 'INPUT_LOCALE'; editionKey = 'EDITION_KEY' }

    foreach ($shopName in $shopNames.Keys) {

        if ($shopRegion -and $shopRegion.$shopName) {
            $regionValues[$shopNames[$shopName]] = [string]$shopRegion.$shopName
        }
    }

    return $regionValues

}


# Copies the shop's own boot menu art (drawn by the Shop settings window into PCSetup/shop/theme) over the default theme on the drive.
function Copy-ShopBootArt {

    $shopThemeFolder = Join-RelativePath $script:VentoyDataFolder 'PCSetup/shop/theme'

    if ([IO.Directory]::Exists($shopThemeFolder)) {
        [void](Sync-Folder $shopThemeFolder (Join-RelativePath $script:VentoyDataFolder 'ventoy/theme'))
    }

    Set-BootMenuName

}


# Names the Windows entry in the drive's boot menu: the shop's "bootMenuName" from the drive's shop.json, or branding.json's default ("Windows 11 Automated Setup").
# payload/PCSetup/lib/Shop.ps1 (Set-WindowsMenuName) and build/make-usb.sh do the same; keep the three in step.
function Set-BootMenuName {

    $bootMenuPath = Join-RelativePath $script:VentoyDataFolder 'ventoy/ventoy.json'

    if (-not [IO.File]::Exists($bootMenuPath)) {
        return
    }

    $bootMenuName = [string]([IO.File]::ReadAllText((Join-RelativePath $script:ProjectRoot 'payload/PCSetup/config/branding.json')) | ConvertFrom-Json).bootMenuName
    $shopSettingsPath = Join-RelativePath $script:VentoyDataFolder 'PCSetup/shop/shop.json'

    if ([IO.File]::Exists($shopSettingsPath)) {

        try {
            $shopBranding = ([IO.File]::ReadAllText($shopSettingsPath) | ConvertFrom-Json).branding

            if ($shopBranding -and $shopBranding.bootMenuName) {
                $bootMenuName = [string]$shopBranding.bootMenuName
            }
        }
        catch {
            Write-Host "shop.json could not be read, so the boot menu keeps its default name: $($_.Exception.Message)"
        }
    }

    $safeName = ($bootMenuName -replace '["\\]', '').Trim()

    if (-not $safeName) {
        return
    }

    $windowsEntryPattern = '("image"\s*:\s*"/ISO/1-Windows11\.iso"\s*,\s*"alias"\s*:\s*")[^"]*(")'
    $bootMenuText = [regex]::Replace([IO.File]::ReadAllText($bootMenuPath), $windowsEntryPattern, [System.Text.RegularExpressions.MatchEvaluator] { param($entryMatch) $entryMatch.Groups[1].Value + $safeName + $entryMatch.Groups[2].Value })

    Write-Utf8File $bootMenuPath $bootMenuText

}


# Copies the project's shop settings (build/shop) to the drive. The drive keeps its own when they are newer, so changes made in the Shop settings window on the drive are not lost.
function Copy-ShopSettings {

    $projectShopFolder = Join-RelativePath $script:ProjectRoot 'build/shop'
    $projectShopSettings = Join-RelativePath $projectShopFolder 'shop.json'

    if (-not [IO.File]::Exists($projectShopSettings)) {
        return
    }

    $driveShopFolder = Join-RelativePath $script:VentoyDataFolder 'PCSetup/shop'
    $driveShopSettings = Join-RelativePath $driveShopFolder 'shop.json'

    if ([IO.File]::Exists($driveShopSettings) -and [IO.File]::GetLastWriteTimeUtc($driveShopSettings) -gt [IO.File]::GetLastWriteTimeUtc($projectShopSettings).AddSeconds(2)) {
        Write-Host 'the shop settings on the drive are newer than build/shop, so they were kept (use Export in the Shop settings window to copy them back)'
        return
    }

    [void](Sync-Folder $projectShopFolder $driveShopFolder)

}


# Downloads

# Runs curl to download a file, resuming a partial one, and returns curl's exit code (0 when it worked).
function Invoke-CurlDownload {

    param([string]$DownloadUrl, [string]$OutputPath)

    # Windows PowerShell 5.1 can turn curl's progress output into a stopping error, so errors are allowed while curl runs. The exit code says whether it worked.
    $ErrorActionPreference = 'Continue'

    & $script:CurlProgram -fL --retry 5 -C - -A $script:DownloadUserAgent -o $OutputPath $DownloadUrl

    return $LASTEXITCODE

}


# Says what a curl exit code means, for error messages.
function Get-CurlProblem {

    param([int]$ExitCode)

    $meaning = switch ($ExitCode) {
        6 { 'the website''s address could not be found. Check the internet connection' }
        7 { 'the website could not be reached. Check the internet connection, and whether a firewall is blocking it' }
        18 { 'the connection was cut off partway' }
        22 { 'the website refused the download, or the file is no longer there' }
        23 { 'the file could not be saved. The drive may be full, unplugged or write-protected' }
        28 { 'the connection timed out' }
        33 { 'the website cannot carry on a part-finished download. Delete the .part or .download file on the drive first' }
        35 { 'the secure connection failed. Check this computer''s date and time' }
        56 { 'the connection was cut off partway' }
        60 { 'the website''s security certificate was not trusted. Check this computer''s date and time' }
        default { 'curl gives no plain reason for this one' }
    }

    return "$meaning (curl exit code $ExitCode)"

}


# Downloads a file straight to the drive. Downloads resume if interrupted.
# A file that is already there is kept, and the download goes to a .part file until it finishes.
function Save-Download {

    param([string]$DownloadUrl, [string]$OutputPath)

    $outputName = Split-Path -Leaf $OutputPath

    # An image that could not be checked last time is put back, so it is checked again instead of downloaded again.
    if ([IO.File]::Exists("$OutputPath.unverified")) {
        Move-Item -LiteralPath "$OutputPath.unverified" -Destination $OutputPath -Force
    }

    if ([IO.File]::Exists($OutputPath) -and (New-Object IO.FileInfo $OutputPath).Length -gt 0) {
        Write-Host "have $outputName"
        return
    }

    Write-Host "downloading $outputName"

    $curlExitCode = Invoke-CurlDownload $DownloadUrl "$OutputPath.part"

    if ($curlExitCode -ne 0) {
        throw "download of $outputName failed: $(Get-CurlProblem $curlExitCode). Run this again to carry on from where it stopped. Address: $DownloadUrl"
    }

    Move-Item -LiteralPath "$OutputPath.part" -Destination $OutputPath -Force

}


# Returns a web page's text, or an empty string when it can't be read. Used for published checksums and version numbers.
function Get-WebText {

    param([string]$PageUrl, [int]$TimeoutSeconds = 0)

    # Windows PowerShell 5.1 turns any error output from a program into a stopping error, so errors are allowed while curl runs.
    $ErrorActionPreference = 'Continue'

    $curlArguments = @('-fsL', '-A', $script:DownloadUserAgent)

    if ($TimeoutSeconds -gt 0) {
        $curlArguments += @('--max-time', [string]$TimeoutSeconds)
    }

    $pageLines = & $script:CurlProgram @($curlArguments + $PageUrl) 2>$null

    if ($LASTEXITCODE -ne 0) {
        return ''
    }

    return ($pageLines -join "`n")

}


# Checks a downloaded image against its published checksum, and returns whether it passed.
# An image that fails is renamed to .bad, so Ventoy no longer lists it.
function Test-ImageChecksum {

    param([string]$ImagePath, [string]$ExpectedSha256)

    $imageName = Split-Path -Leaf $ImagePath

    if (-not $ExpectedSha256) {
        Move-Item -LiteralPath $ImagePath -Destination "$ImagePath.unverified" -Force
        Write-Host "$imageName NOT CHECKED: its published checksum could not be read. Renamed to $imageName.unverified; run this again to check it"
        return $false
    }

    $actualSha256 = Get-FileSha256 $ImagePath

    if ($actualSha256 -eq $ExpectedSha256.ToLowerInvariant()) {
        Write-Host "$imageName checksum ok"
        return $true
    }

    Move-Item -LiteralPath $ImagePath -Destination "$ImagePath.bad" -Force

    Write-Host "$imageName CHECKSUM FAILED: the download is damaged, or is not the file its publisher released. Renamed to $imageName.bad so it is not on the boot menu. Delete it and run this again. Expected $ExpectedSha256, got $actualSha256"

    return $false

}


# Commands

# Copies the Windows ISO and the boot menu to the drive, and writes the answer file.
function Invoke-VentoyCommand {

    param([string]$WindowsIsoPath = '')

    if (-not $WindowsIsoPath -or -not (Test-Path -LiteralPath $WindowsIsoPath -PathType Leaf)) {
        throw 'usage: make-usb.ps1 ventoy <windows.iso>'
    }

    $WindowsIsoPath = Resolve-FullPath $WindowsIsoPath

    Assert-VentoyDrive

    [void][IO.Directory]::CreateDirectory((Join-RelativePath $script:VentoyDataFolder 'ISO'))
    [void][IO.Directory]::CreateDirectory((Join-RelativePath $script:VentoyDataFolder 'ventoy'))

    # The ISO is only copied when it is missing or a different size, because copying takes several minutes.
    $isoOnDrive = Join-RelativePath $script:VentoyDataFolder 'ISO/1-Windows11.iso'
    $isoNeedsCopy = $true

    if ([IO.File]::Exists($isoOnDrive)) {

        $driveIsoSize = (New-Object IO.FileInfo $isoOnDrive).Length
        $isoNeedsCopy = $driveIsoSize -eq 0 -or $driveIsoSize -ne (New-Object IO.FileInfo $WindowsIsoPath).Length
    }

    if ($isoNeedsCopy) {
        Write-Host 'copying Windows ISO'
        Copy-FileThroughPart $WindowsIsoPath $isoOnDrive
    }

    [void](Sync-Folder (Join-RelativePath $script:ProjectRoot 'boot/ventoy') (Join-RelativePath $script:VentoyDataFolder 'ventoy'))

    Copy-ShopBootArt

    New-AnswerFile (Join-RelativePath $script:VentoyDataFolder 'ventoy/autounattend.xml')

    Write-Host 'boot menu and answer file ready'

}


# Returns the project's version for version.txt: git's description of the current commit, or "unversioned" without git.
function Get-SetupVersion {

    # Windows PowerShell 5.1 turns any error output from a program into a stopping error, so errors are allowed while git runs.
    $ErrorActionPreference = 'Continue'

    if (-not (Get-Command git -CommandType Application -ErrorAction SilentlyContinue)) {
        return 'unversioned'
    }

    $gitDescription = & git -C $script:ProjectRoot describe --tags --always --dirty 2>$null

    if ($LASTEXITCODE -ne 0 -or -not $gitDescription) {
        return 'unversioned'
    }

    return [string]$gitDescription

}


# Copies the setup scripts, the drive-root launchers and your Installers folder to the drive.
function Invoke-ScriptsCommand {

    Assert-VentoyDrive

    # Saved Wi-Fi passwords (config/wifi.json) stay on this computer and are never copied.
    [void](Sync-Folder (Join-RelativePath $script:ProjectRoot 'payload/PCSetup') (Join-RelativePath $script:VentoyDataFolder 'PCSetup') -ExcludedPaths @('config/wifi.json'))

    # The shop's settings, logo and boot art live in PCSetup/shop, which the project never ships, so the copy above leaves them alone.
    Copy-ShopSettings

    # "PC Setup.cmd" and "PC Toolbox.cmd" in the drive's root, for opening the drive in Windows.
    [void](Sync-Folder (Join-RelativePath $script:ProjectRoot 'payload/root') $script:VentoyDataFolder)

    $installersFolder = $script:Config.INSTALLERS_DIR

    if ($installersFolder) {

        if (-not (Test-Path -LiteralPath $installersFolder -PathType Container)) {
            throw "REFUSED: INSTALLERS_DIR ($installersFolder) does not exist. If it is on another drive, plug that drive in. Otherwise correct INSTALLERS_DIR in build\config.env, or leave it empty if you have no Installers folder."
        }

        [void](Sync-Folder $installersFolder (Join-RelativePath $script:VentoyDataFolder 'Installers'))
    }

    # Every build report names the version that set the PC up.
    $setupVersion = Get-SetupVersion

    Write-Utf8File (Join-RelativePath $script:VentoyDataFolder 'PCSetup/version.txt') "$setupVersion ($(Get-Date -Format 'yyyy-MM-dd'))`n"

    # Boot menu config and theme too, so menu fixes reach the drive with the scripts.
    # Skipped when the ventoy command has never been run on this drive.
    if (Test-Path -LiteralPath (Join-RelativePath $script:VentoyDataFolder 'ventoy') -PathType Container) {

        [void](Sync-Folder (Join-RelativePath $script:ProjectRoot 'boot/ventoy') (Join-RelativePath $script:VentoyDataFolder 'ventoy'))

        Copy-ShopBootArt

        New-AnswerFile (Join-RelativePath $script:VentoyDataFolder 'ventoy/autounattend.xml')
    }

    Write-Host "scripts copied, version $setupVersion"

}


# Universal driver pack: the newest network, Bluetooth and Intel platform drivers from every board's packages, for boards that have no Library folder of their own.
# Rebuild it after adding boards, then run 'scripts'. It needs Python 3 and 7-Zip.
function Invoke-UniversalCommand {

    $libraryFolder = $script:Config.LIBRARY_DIR
    $installersFolder = $script:Config.INSTALLERS_DIR

    if (-not $libraryFolder -or -not (Test-Path -LiteralPath $libraryFolder -PathType Container)) {
        throw "REFUSED: LIBRARY_DIR must point at your Library folder, which the driver pack is built from. It is now '$($script:Config.LIBRARY_DIR)'. Set it in build\config.env, and plug the drive in if the Library is on one."
    }

    if (-not $installersFolder) {
        throw 'REFUSED: INSTALLERS_DIR must be set in build\config.env, because the driver pack is written to INSTALLERS_DIR\Universal. Set it to a folder on this computer, then run this again.'
    }

    # Driver packages are read from the Library, plus the extra board packages in Installers\Boards when there are any.
    $driverSourceFolders = @($libraryFolder)
    $boardsFolder = Join-RelativePath $installersFolder 'Boards'

    if (Test-Path -LiteralPath $boardsFolder -PathType Container) {
        $driverSourceFolders += $boardsFolder
    }

    # 7-Zip's installer does not add it to the PATH, so its usual folder is added for this run.
    $sevenZipFolder = Join-RelativePath ([string]$env:ProgramFiles) '7-Zip'

    if ($env:ProgramFiles -and (Test-Path -LiteralPath (Join-RelativePath $sevenZipFolder '7z.exe'))) {
        $env:PATH = "$sevenZipFolder;$env:PATH"
    }

    Invoke-Python 'universal' (@((Join-RelativePath $script:ProjectRoot 'build/gen-universal.py'), (Join-RelativePath $installersFolder 'Universal')) + $driverSourceFolders)

}


# Copies your Library folder (board drivers and offline installers) to the drive.
# Finished files are skipped on the next run, so an interrupted copy carries on where it stopped.
# The drive folder for the Library: settings.json "libraryFolder", or "Library" when it is not set.
function Get-LibraryFolderName {

    $libraryFolderName = [string](Get-Content -LiteralPath (Join-Path $script:ProjectRoot 'payload\PCSetup\config\settings.json') -Raw -Encoding UTF8 | ConvertFrom-Json).libraryFolder

    if (-not $libraryFolderName) {
        $libraryFolderName = 'Library'
    }

    return $libraryFolderName

}

function Invoke-LibraryCommand {

    Assert-VentoyDrive

    $libraryFolder = $script:Config.LIBRARY_DIR

    if (-not $libraryFolder) {
        Write-Host "LIBRARY_DIR is empty in config.env, so there is nothing to copy (that's fine if you don't keep offline drivers)"
        return
    }

    if (-not (Test-Path -LiteralPath $libraryFolder -PathType Container)) {
        throw "REFUSED: LIBRARY_DIR ($libraryFolder) does not exist. If it is on another drive, plug that drive in. Otherwise correct LIBRARY_DIR in build\config.env, or leave it empty if you have no Library."
    }

    [void](Sync-Folder $libraryFolder (Join-RelativePath $script:VentoyDataFolder (Get-LibraryFolderName)) -ExcludedNames (Get-LibraryExcludedNames))

    Write-Host 'library copied'

}


# The names never copied from the Library: macOS metadata, and the system folders Windows and macOS keep on every drive.
function Get-LibraryExcludedNames {

    return @('._*', '.DS_Store', '.Spotlight-V100', '.Trashes', '.fseventsd', 'System Volume Information', '$RECYCLE.BIN')

}


# Downloads Memtest86+, checks it, and unpacks its ISO onto the drive. Returns whether it worked.
# The installed version is recorded in ventoy\memtest-version.txt, so a new pinned version replaces the old one.
function Install-Memtest {

    $isoFolder = Join-RelativePath $script:VentoyDataFolder 'ISO'
    $memtestIso = Join-RelativePath $isoFolder '6-memtest86plus.iso'
    $memtestZip = Join-RelativePath $isoFolder 'memtest.zip'
    $versionFile = Join-RelativePath $script:VentoyDataFolder 'ventoy/memtest-version.txt'

    $installedVersion = ''

    if ([IO.File]::Exists($versionFile)) {
        $installedVersion = ([IO.File]::ReadAllText($versionFile)).Trim()
    }

    if ([IO.File]::Exists($memtestIso) -and (New-Object IO.FileInfo $memtestIso).Length -gt 0 -and $installedVersion -eq $script:MemtestVersion) {
        Write-Host "have Memtest86+ $($script:MemtestVersion)"
        return $true
    }

    Remove-Item -LiteralPath $memtestZip -Force -ErrorAction SilentlyContinue

    Save-Download "https://memtest.org/download/v$($script:MemtestVersion)/mt86plus_$($script:MemtestVersion)_x86_64.iso.zip" $memtestZip

    if ((Get-FileSha256 $memtestZip) -ne $script:MemtestSha256) {
        Write-Host "MEMTEST86+ CHECKSUM FAILED, not installed. The download is damaged, or the publisher has changed the file. It was deleted. Run this again; if it keeps failing, update Open PC Setup. Expected $($script:MemtestSha256), got $(Get-FileSha256 $memtestZip)"
        Remove-Item -LiteralPath $memtestZip -Force
        return $false
    }

    Add-Type -AssemblyName System.IO.Compression.FileSystem

    $zipArchive = [IO.Compression.ZipFile]::OpenRead($memtestZip)

    try {

        $isoEntry = @($zipArchive.Entries | Where-Object { $_.FullName -match '\.iso$' }) | Select-Object -First 1

        if (-not $isoEntry) {
            Write-Host 'no ISO inside the Memtest86+ zip'
            return $false
        }

        # Unpacked to a .part file first, so an interrupted unpack never looks finished.
        [IO.Compression.ZipFileExtensions]::ExtractToFile($isoEntry, "$memtestIso.part", $true)
    }
    finally {
        $zipArchive.Dispose()
        Remove-Item -LiteralPath $memtestZip -Force
    }

    Move-Item -LiteralPath "$memtestIso.part" -Destination $memtestIso -Force

    Write-Utf8File $versionFile "$($script:MemtestVersion)`n"

    Write-Host "memtest86+ $($script:MemtestVersion) checksum ok"

    return $true

}


# Downloads the extra boot images named in LINUX_IMAGES. Each one is checked against its published checksum where one exists.
# The number at the start of each file name sets its place in the boot menu.
function Invoke-LinuxCommand {

    Assert-VentoyDrive

    $isoFolder = Join-RelativePath $script:VentoyDataFolder 'ISO'
    $anyFailed = $false

    [void][IO.Directory]::CreateDirectory($isoFolder)
    [void][IO.Directory]::CreateDirectory((Join-RelativePath $script:VentoyDataFolder 'ventoy'))

    foreach ($imageName in @(([string]$script:Config.LINUX_IMAGES) -split '\s+' | Where-Object { $_ })) {

        switch ($imageName) {

            'ubuntu' {

                $ubuntuIsoName = 'ubuntu-26.04.1-desktop-amd64.iso'
                $ubuntuIsoPath = Join-RelativePath $isoFolder "2-$ubuntuIsoName"

                Save-Download "https://releases.ubuntu.com/26.04/$ubuntuIsoName" $ubuntuIsoPath

                # SHA256SUMS has one "<checksum> *<file name>" line per image.
                $publishedSha256 = ''
                $checksumLine = [regex]::Match((Get-WebText 'https://releases.ubuntu.com/26.04/SHA256SUMS'), '(?m)^(\S+) [*]?' + [regex]::Escape($ubuntuIsoName) + '\r?$')

                if ($checksumLine.Success) {
                    $publishedSha256 = $checksumLine.Groups[1].Value
                }

                if (-not (Test-ImageChecksum $ubuntuIsoPath $publishedSha256)) {
                    $anyFailed = $true
                }
            }

            'bazzite' {

                # Bazzite has two images: one for AMD or Intel graphics (third in the menu), and one for NVIDIA graphics (fourth).
                foreach ($bazziteImage in @(@('3', 'bazzite-stable-amd64'), @('4', 'bazzite-nvidia-open-stable-amd64'))) {

                    $bazziteIsoPath = Join-RelativePath $isoFolder "$($bazziteImage[0])-$($bazziteImage[1]).iso"

                    Save-Download "https://download.bazzite.gg/$($bazziteImage[1]).iso" $bazziteIsoPath

                    $publishedSha256 = [regex]::Match((Get-WebText "https://download.bazzite.gg/$($bazziteImage[1]).iso-CHECKSUM"), '[0-9a-f]{64}').Value

                    if (-not (Test-ImageChecksum $bazziteIsoPath $publishedSha256)) {
                        $anyFailed = $true
                    }
                }
            }

            'steamos' {

                $steamImage = Join-RelativePath $isoFolder '5-steamos-repair.img'
                $steamDownload = Join-RelativePath $isoFolder 'steamos-repair.img.bz2'

                if ([IO.File]::Exists($steamImage) -and (New-Object IO.FileInfo $steamImage).Length -gt 0) {
                    Write-Host 'have 5-steamos-repair.img'
                }
                else {

                    Save-Download 'https://steamdeck-images.steamos.cloud/recovery/steamdeck-repair-latest.img.bz2' $steamDownload

                    # SteamOS comes compressed with bzip2, which Windows can't unpack, so Python does it.
                    # It is unpacked to a .part file first, so an interrupted unpack never looks finished.
                    Invoke-Python 'steamos' @('-c', "import bz2, shutil, sys; source = bz2.open(sys.argv[1]); target = open(sys.argv[2], 'wb'); shutil.copyfileobj(source, target, 1048576); target.close()", $steamDownload, "$steamImage.part")

                    Move-Item -LiteralPath "$steamImage.part" -Destination $steamImage -Force
                    Remove-Item -LiteralPath $steamDownload -Force
                }

                Write-Host '5-steamos-repair.img: Valve publishes no checksum, so it was not checked'
            }

            'memtest' {

                if (-not (Install-Memtest)) {
                    $anyFailed = $true
                }
            }

            default {
                Write-Host "unknown image in LINUX_IMAGES: $imageName (use ubuntu, bazzite, steamos, memtest)"
                $anyFailed = $true
            }
        }
    }

    if ($anyFailed) {
        throw 'SOME IMAGES FAILED and were taken off the boot menu. The lines above say which, and why. Everything else is on the drive. Run this again: it only downloads what is missing.'
    }

}


# Downloads one test tool and unpacks it into Tools\<name>\ on the drive. Returns whether it worked.
# Tools are never installed on customers' PCs (PawnIO only while testing, or for good when Fan Control is chosen).
#
# Arguments, in order:
#   the tool's name, which is also its folder name on the drive
#   the download URL
#   the SHA-256 checksum
#   the package type: zip (unpacked, the default), file or msi (copied as they are)
function Install-TestTool {

    param([string]$ToolName, [string]$DownloadUrl, [string]$ExpectedSha256, [string]$PackageType = 'zip')

    $toolsFolder = Join-RelativePath $script:VentoyDataFolder 'Tools'
    $toolFolder = Join-RelativePath $toolsFolder $ToolName
    $sourceFile = Join-RelativePath $toolFolder 'source.txt'
    $downloadPath = Join-RelativePath $toolsFolder "$ToolName.download"

    [void][IO.Directory]::CreateDirectory($toolsFolder)

    # source.txt records which URL the installed copy came from. The same URL means this version is already installed.
    if ([IO.File]::Exists($sourceFile) -and ([IO.File]::ReadAllText($sourceFile)).Trim() -eq $DownloadUrl) {
        Write-Host "have $ToolName"
        return $true
    }

    Write-Host "downloading $ToolName"

    $curlExitCode = Invoke-CurlDownload $DownloadUrl $downloadPath

    if ($curlExitCode -ne 0) {
        Write-Host "$ToolName DOWNLOAD FAILED: $(Get-CurlProblem $curlExitCode). Address: $DownloadUrl"
        return $false
    }

    $actualSha256 = Get-FileSha256 $downloadPath

    if ($actualSha256 -ne $ExpectedSha256) {
        Write-Host "$ToolName CHECKSUM FAILED, not installed. The download is damaged, or the publisher has changed the file. It was deleted. Run this again; if it keeps failing, update Open PC Setup. Expected $ExpectedSha256, got $actualSha256. Address: $DownloadUrl"
        Remove-Item -LiteralPath $downloadPath -Force
        return $false
    }

    Write-Host "$ToolName checksum ok"

    # Replace any older version completely, so no files from it are left behind.
    if (Test-Path -LiteralPath $toolFolder) {
        Remove-Item -LiteralPath $toolFolder -Recurse -Force
    }

    [void][IO.Directory]::CreateDirectory($toolFolder)

    if ($PackageType -eq 'zip') {

        # ExtractToDirectory refuses entries that would land outside the folder.
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [IO.Compression.ZipFile]::ExtractToDirectory($downloadPath, $toolFolder)

        Remove-Item -LiteralPath $downloadPath -Force
    }
    else {

        # The file keeps the name from its URL, without any ?query part.
        $fileName = Split-Path -Leaf ($DownloadUrl -replace '\?.*$', '')

        Move-Item -LiteralPath $downloadPath -Destination (Join-RelativePath $toolFolder $fileName) -Force
    }

    Write-Utf8File $sourceFile "$DownloadUrl`n"

    return $true

}


# Installs every test tool. Returns whether all of them worked, after trying all of them.
function Install-AllTestTools {

    $toolResults = @(

        Install-TestTool '7-Zip' 'https://github.com/ip7z/7zip/releases/download/26.06/7z2606-x64.msi' '6dc822569e777d9a3ecd5ffcbc22b55600af87e6c5d9810a64e8566cf5a4af9f' 'msi'
        Install-TestTool 'LibreHardwareMonitor' 'https://github.com/LibreHardwareMonitor/LibreHardwareMonitor/releases/download/v0.9.6/LibreHardwareMonitor.zip' '086d9f1b5a99e643edc2cfaaac16051685b551e4c5ac0b32a57c58c0e529c001'
        Install-TestTool 'PawnIO' 'https://github.com/namazso/PawnIO.Setup/releases/download/2.2.0/PawnIO_setup.exe' '1f519a22e47187f70a1379a48ca604981c4fcf694f4e65b734aaa74a9fba3032' 'file'
        Install-TestTool 'DiskSpd' 'https://github.com/microsoft/diskspd/releases/download/v2.3/DiskSpd.ZIP' '18609981e8b04b4f645f1fd182ad0541615fe71722de36a9a933c54f747218a3'
        Install-TestTool 'ZenTimings' 'https://github.com/irusanov/ZenTimings/releases/download/v142.713/ZenTimings_v142.713.zip' 'c49f5a4a66a2c438d8b2bddfde5338df67ad8bed835a5f2e3ad421b21c4d76a0'
        Install-TestTool 'FurMark' 'https://geeks3d.com/dl/get/842' '668ee78ff358ca164c43c86df84796ab48dd34e694b5c9904cd68cb7697f412f'

        # Maxon and y-cruncher publish no SHA-256 checksum, so theirs were taken from downloads that matched the MD5 each publisher's server reports.
        Install-TestTool 'Cinebench' 'https://mx-app-blob-prod.maxon.net/mx-package-production/website/windows/maxon/cinebench/Cinebench2026_win_x86_64.zip' '199b2f5eeb663cf94455dda02041f1a4426e80423d45b4beeda6a1a6184a6bb6'

    )

    # y-cruncher's licence allows free use for non-commercial and academic purposes only (numberworld.org/y-cruncher/license.html).
    if ($script:Config.YCRUNCHER_ACCEPT_LICENSE -eq 'yes') {
        $toolResults += Install-TestTool 'y-cruncher' 'https://cdn.numberworld.org/y-cruncher-downloads/y-cruncher%20v0.8.7.9547b.zip' '3be696c1cc44907f2ea73aac35de4a5d45048255308f34ed4410a743163a4f87'
    }
    else {
        Write-Host 'y-cruncher skipped (licence: non-commercial use only). The CPU stress test needs it. If your use qualifies, set YCRUNCHER_ACCEPT_LICENSE=yes.'
    }

    Show-GpuZStatus

    return ($toolResults -notcontains $false)

}


# Installs the test tools, then lists how much space each one takes on the drive.
function Invoke-ToolsCommand {

    Assert-VentoyDrive

    $allToolsWorked = Install-AllTestTools

    foreach ($toolFolder in Get-ChildItem -LiteralPath (Join-RelativePath $script:VentoyDataFolder 'Tools') -Directory -Force -ErrorAction SilentlyContinue) {

        $toolBytes = (Get-ChildItem -LiteralPath $toolFolder.FullName -Recurse -File -Force | Measure-Object -Property Length -Sum).Sum
        Write-Host ('{0,8:N0} MB  {1}' -f ($toolBytes / 1MB), $toolFolder.Name)
    }

    if (-not $allToolsWorked) {
        throw 'SOME TOOLS FAILED. The lines above say which, and why. The other tools are on the drive and work. Run this again: it only downloads what is missing.'
    }

}


# TechPowerUp's download page has a bot check, so GPU-Z is downloaded by hand.
# This only reports whether a copy is on the drive, and how to add one when it isn't.
function Show-GpuZStatus {

    $gpuzFolder = Join-RelativePath $script:VentoyDataFolder 'Tools/GPU-Z'
    $gpuzProgram = @(Get-ChildItem -LiteralPath $gpuzFolder -Filter 'GPU-Z*.exe' -File -ErrorAction SilentlyContinue) | Select-Object -First 1

    if ($gpuzProgram) {
        Write-Host "have GPU-Z ($($gpuzProgram.Name))"
        return
    }

    Write-Host 'GPU-Z not on the drive (optional): download it from https://www.techpowerup.com/download/techpowerup-gpu-z/ and run: build\make-usb.ps1 gpuz <file>'

}


# Copies a GPU-Z you downloaded by hand to the drive, after checking it is really GPU-Z.
function Invoke-GpuZCommand {

    param([string]$GpuZDownload = '')

    Assert-VentoyDrive

    if (-not $GpuZDownload -or -not (Test-Path -LiteralPath $GpuZDownload -PathType Leaf)) {
        throw 'usage: make-usb.ps1 gpuz <path to GPU-Z.x.y.z.exe>'
    }

    $GpuZDownload = Resolve-FullPath $GpuZDownload
    $gpuzName = Split-Path -Leaf $GpuZDownload

    if ($gpuzName -notlike 'GPU-Z*.exe') {
        throw "REFUSED: expected a file named GPU-Z<version>.exe (such as GPU-Z.2.71.0.exe), but got $gpuzName. Download GPU-Z from https://www.techpowerup.com/download/techpowerup-gpu-z/ and keep its name."
    }

    # Every Windows program starts with the two letters MZ.
    $fileStream = [IO.File]::OpenRead($GpuZDownload)

    try {
        $firstBytes = New-Object byte[] 2
        $bytesRead = $fileStream.Read($firstBytes, 0, 2)
    }
    finally {
        $fileStream.Dispose()
    }

    if ($bytesRead -ne 2 -or $firstBytes[0] -ne 0x4D -or $firstBytes[1] -ne 0x5A) {
        throw "REFUSED: not a Windows program: $gpuzName. The download may have saved a web page instead of the program. Download it again."
    }

    # Known releases are checked against the checksum in Microsoft's winget catalog.
    $knownSha256 = ''

    if ($gpuzName -eq 'GPU-Z.2.71.0.exe') {
        $knownSha256 = 'a2412d6720e091f65925622561c3f274a25ecd0b9fb0f50ab3b910918f01dee9'
    }

    $gpuzSha256 = Get-FileSha256 $GpuZDownload

    if ($knownSha256 -and $gpuzSha256 -ne $knownSha256) {
        throw "REFUSED: checksum does not match the published one for $gpuzName, so the file is damaged or is not the real one. It was not copied. Delete it and download it again from https://www.techpowerup.com/download/techpowerup-gpu-z/"
    }

    if ($knownSha256) {
        Write-Host 'checksum matches the published one'
    }
    else {
        Write-Host 'note: no pinned checksum for this version. Check it came from techpowerup.com'
    }

    # Any older GPU-Z is removed first, so only one version is on the drive.
    $gpuzFolder = Join-RelativePath $script:VentoyDataFolder 'Tools/GPU-Z'

    if (Test-Path -LiteralPath $gpuzFolder) {
        Remove-Item -LiteralPath $gpuzFolder -Recurse -Force
    }

    [void][IO.Directory]::CreateDirectory($gpuzFolder)

    Copy-Item -LiteralPath $GpuZDownload -Destination $gpuzFolder

    Write-Host "GPU-Z copied: $gpuzName, sha256 $gpuzSha256"

}


# The folder in winget's public catalog (the microsoft/winget-pkgs repository) that holds a package: manifests/<first letter>/<ID with each dot as a folder>.
function Get-WingetManifestFolder {

    param([string]$PackageId)

    return ('manifests/' + $PackageId.Substring(0, 1).ToLowerInvariant() + '/' + $PackageId.Replace('.', '/'))

}

# True when a catalog folder holds a version folder, so it is a package. A folder holding only other folders, such as RazerInc/RazerInstaller (Synapse3 and Synapse4), is a group, and winget has no package by that ID.
# shortcut: version folders are told apart by starting with a digit, which nearly every package uses; a package whose versions are all named otherwise is reported missing, so check it by hand if that happens.
function Test-WingetPackageListing {

    param([string[]]$EntryNames)

    return (@($EntryNames | Where-Object { $_ -match '^\d' }).Count -gt 0)

}

# Returns the winget IDs in apps.json and the drive's shop.json that are not in winget's catalog. Microsoft Store IDs are in another catalog and are left out.
# A network problem or GitHub's hourly limit (60 checks an hour, 5000 with GITHUB_TOKEN set) only prints a note, so the check never blocks a drive offline.
function Get-MissingWingetIds {

    $packageIds = @([IO.File]::ReadAllText((Join-RelativePath $script:ProjectRoot 'payload/PCSetup/config/apps.json')) | ConvertFrom-Json | ForEach-Object { $_ } | Where-Object { $_.winget -and (-not $_.wingetSource -or $_.wingetSource -eq 'winget') } | ForEach-Object { [string]$_.winget })

    $shopSettingsPath = Join-RelativePath $script:VentoyDataFolder 'PCSetup/shop/shop.json'

    if ([IO.File]::Exists($shopSettingsPath)) {
        $packageIds += @(([IO.File]::ReadAllText($shopSettingsPath) | ConvertFrom-Json).extraApps | Where-Object { $_.winget } | ForEach-Object { [string]$_.winget })
    }

    $requestHeaders = @{ 'User-Agent' = 'open-pc-setup-winget-check'; 'Accept' = 'application/vnd.github+json' }

    if ($env:GITHUB_TOKEN) {
        $requestHeaders['Authorization'] = "Bearer $env:GITHUB_TOKEN"
    }

    $missingIds = @()
    $packageIds = @($packageIds | Sort-Object -Unique)

    foreach ($packageId in $packageIds) {

        $folderUrl = 'https://api.github.com/repos/microsoft/winget-pkgs/contents/' + [uri]::EscapeDataString((Get-WingetManifestFolder $packageId)).Replace('%2F', '/')

        try {
            $entryNames = @(Invoke-RestMethod -Uri $folderUrl -Headers $requestHeaders -TimeoutSec 20 -ErrorAction Stop | ForEach-Object { $_ } | ForEach-Object { [string]$_.name })
        }
        catch {

            $statusCode = 0

            if ($_.Exception.Response) {
                $statusCode = [int]$_.Exception.Response.StatusCode
            }

            if ($statusCode -ne 404) {
                Write-Host "note: winget IDs not checked ($($_.Exception.Message)). Try again later, or set GITHUB_TOKEN if GitHub's hourly limit was reached"
                return @()
            }

            $entryNames = @()
        }

        if (-not (Test-WingetPackageListing $entryNames)) {
            $missingIds += $packageId
        }
    }

    Write-Host "winget IDs missing: $($missingIds.Count) of $($packageIds.Count)"

    return $missingIds

}

# Checks that the drive matches this project and your folders, without changing anything.
# Each count is the number of files that are missing on the drive or different from the source.
function Invoke-VerifyCommand {

    Assert-VentoyDrive

    # Every problem found and how to fix it, listed at the end.
    $problems = New-Object System.Collections.Generic.List[string]

    # Prints how many files differ and the first ten of their names, and notes the problem when there are any.
    $reportDifferences = {

        param([string]$Label, $DifferentFiles, [string]$HowToFix)

        $fileNames = @($DifferentFiles | Where-Object { $_ })

        Write-Host "$Label missing/different: $($fileNames.Count)"

        foreach ($fileName in @($fileNames | Select-Object -First 10)) {
            Write-Host "    $fileName"
        }

        if ($fileNames.Count -gt 10) {
            Write-Host "    ...and $($fileNames.Count - 10) more"
        }

        if ($fileNames.Count) {
            $problems.Add("$($fileNames.Count) file(s) under '$Label' are missing from the drive or differ from yours. $HowToFix")
        }
    }

    if ($script:Config.LIBRARY_DIR -and -not (Test-Path -LiteralPath $script:Config.LIBRARY_DIR -PathType Container)) {
        Write-Host 'Library not compared: your Library folder was not found'
        $problems.Add("Your Library ($($script:Config.LIBRARY_DIR)) was not found, so the drive's copy could not be compared with it. The drive itself may be fine. Plug in the drive your Library is on and run verify again, or correct LIBRARY_DIR in build\config.env.")
    }
    elseif ($script:Config.LIBRARY_DIR) {
        & $reportDifferences 'Library files' @(Sync-Folder $script:Config.LIBRARY_DIR (Join-RelativePath $script:VentoyDataFolder (Get-LibraryFolderName)) -ExcludedNames (Get-LibraryExcludedNames) -ListOnly) 'Run: build\make-usb.ps1 library'
    }

    if ($script:Config.INSTALLERS_DIR -and -not (Test-Path -LiteralPath $script:Config.INSTALLERS_DIR -PathType Container)) {
        Write-Host 'Installers not compared: your Installers folder was not found'
        $problems.Add("Your Installers folder ($($script:Config.INSTALLERS_DIR)) was not found, so the drive's copy could not be compared with it. Correct INSTALLERS_DIR in build\config.env, or plug in the drive it is on.")
    }
    elseif ($script:Config.INSTALLERS_DIR) {
        & $reportDifferences 'Installers' @(Sync-Folder $script:Config.INSTALLERS_DIR (Join-RelativePath $script:VentoyDataFolder 'Installers') -ListOnly) 'Run: build\make-usb.ps1 scripts'
    }

    # version.txt, logs and reports are written on the drive itself, so they are expected to differ.
    $differentSetupFiles = @(Sync-Folder (Join-RelativePath $script:ProjectRoot 'payload/PCSetup') (Join-RelativePath $script:VentoyDataFolder 'PCSetup') -ExcludedPaths @('config/wifi.json') -ListOnly)

    & $reportDifferences 'PCSetup files' @($differentSetupFiles | Where-Object { $_ -notmatch 'version.txt|logs/|Reports/' }) 'Run: build\make-usb.ps1 scripts'

    & $reportDifferences 'Root launchers' @(Sync-Folder (Join-RelativePath $script:ProjectRoot 'payload/root') $script:VentoyDataFolder -ListOnly) 'Run: build\make-usb.ps1 scripts'

    # The boot menu config and the answer file must both still parse.
    try {
        [void]([IO.File]::ReadAllText((Join-RelativePath $script:VentoyDataFolder 'ventoy/ventoy.json')) | ConvertFrom-Json)
        Write-Host 'ventoy.json valid'
    }
    catch {
        Write-Host "ventoy.json INVALID: $($_.Exception.Message)"
        $problems.Add("The boot menu file (ventoy\ventoy.json) is missing or damaged, so the drive's menu may not appear. Run: build\make-usb.ps1 ventoy <windows.iso>. Error: $($_.Exception.Message)")
    }

    try {
        [void]([xml][IO.File]::ReadAllText((Join-RelativePath $script:VentoyDataFolder 'ventoy/autounattend.xml')))
        Write-Host 'answer file valid'
    }
    catch {
        Write-Host "answer file INVALID: $($_.Exception.Message)"
        $problems.Add("The Windows answer file (ventoy\autounattend.xml) is missing or damaged, so Windows would not install by itself. Run: build\make-usb.ps1 ventoy <windows.iso>. Error: $($_.Exception.Message)")
    }

    # Winget IDs change without notice, and a wrong one only shows up during a build as an app that failed to install.
    $missingWingetIds = @(Get-MissingWingetIds)

    foreach ($missingWingetId in $missingWingetIds) {
        Write-Host "WINGET ID NOT FOUND: $missingWingetId"
        $problems.Add("winget no longer lists $missingWingetId, so that app would fail to install. Find its new ID with: winget search <name>. Then change it in payload\PCSetup\config\apps.json, or in Shop settings if you added the app there.")
    }

    if ([IO.File]::Exists((Join-RelativePath $script:VentoyDataFolder 'ISO/1-Windows11.iso'))) {
        Write-Host 'Windows ISO present'
    }
    else {
        Write-Host 'WINDOWS ISO MISSING'
        $problems.Add('There is no Windows ISO on the drive (ISO\1-Windows11.iso), so it cannot install Windows. Run: build\make-usb.ps1 ventoy <windows.iso>')
    }

    # Only a note: a saved Wi-Fi password is allowed, but you should know it is on the drive.
    if ([IO.File]::Exists((Join-RelativePath $script:VentoyDataFolder 'PCSetup/config/wifi.json'))) {
        Write-Host 'note: saved Wi-Fi password present (PCSetup/config/wifi.json)'
    }

    $versionFile = Join-RelativePath $script:VentoyDataFolder 'PCSetup/version.txt'
    $versionOnDrive = 'none'

    if ([IO.File]::Exists($versionFile)) {
        $versionOnDrive = ([IO.File]::ReadAllText($versionFile)).Trim()
    }

    Write-Host "version on drive: $versionOnDrive"

    if ($problems.Count) {
        throw ("VERIFY FOUND PROBLEMS ($($problems.Count)):`n" + (($problems | ForEach-Object { "  - $_" }) -join "`n"))
    }

    Write-Host 'VERIFY OK'

}


# Sets up a new drive from start to finish: every command in turn, then verify.
function Invoke-AllCommand {

    param([string]$WindowsIsoPath = '')

    if (-not $WindowsIsoPath -or -not (Test-Path -LiteralPath $WindowsIsoPath -PathType Leaf)) {
        throw 'usage: make-usb.ps1 all <windows.iso>'
    }

    Assert-VentoyDrive

    Invoke-VentoyCommand $WindowsIsoPath
    Invoke-ScriptsCommand
    Invoke-LibraryCommand
    Invoke-ToolsCommand
    Invoke-LinuxCommand
    Invoke-VerifyCommand

}


# Returns the names of the files in a folder in sorted order, skipping macOS ._ metadata files. A missing folder has none.
function Get-FileNamesInFolder {

    param([string]$FolderPath)

    return @(Get-ChildItem -LiteralPath $FolderPath -File -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -notlike '._*' } | ForEach-Object { $_.Name } | Sort-Object)

}


# Returns the first match of a pattern across a list of texts (such as file names), or an empty string.
function Find-FirstMatch {

    param([string[]]$TextsToSearch, [string]$SearchPattern)

    foreach ($textToSearch in $TextsToSearch) {

        $patternMatch = [regex]::Match($textToSearch, $SearchPattern)

        if ($patternMatch.Success) {
            return $patternMatch.Value
        }
    }

    return ''

}


# Returns the newest of several version texts, comparing the numbers in them as numbers (so 25.10 is newer than 25.9), as sort -V does.
function Select-NewestVersion {

    param([string[]]$VersionTexts)

    # Each run of digits is padded to the same width, so comparing the padded texts compares the numbers.
    $newestVersion = @($VersionTexts | Where-Object { $_ } | Sort-Object -Unique -Property { [regex]::Replace($_, '\d+', { param($digitMatch) $digitMatch.Value.PadLeft(20, '0') }) }) | Select-Object -Last 1

    # With no versions there is nothing to sort, and PowerShell's empty result turns into $null rather than an empty text.
    if (-not $newestVersion) {
        return ''
    }

    return [string]$newestVersion

}


# Returns the newest version named on a vendor's page. Arguments: the page URL, then a pattern that matches a version on it.
function Find-LatestVersion {

    param([string]$PageUrl, [string]$VersionPattern)

    $pageText = Get-WebText $PageUrl 30

    return Select-NewestVersion @([regex]::Matches($pageText, $VersionPattern) | ForEach-Object { $_.Value })

}


# Prints one line of the update report.
# Arguments: the product name, the version on the drive, the latest version (empty when it couldn't be found), and its download page.
function Write-VersionReport {

    param([string]$ProductName, [string]$StagedVersion, [string]$NewestVersion, [string]$DownloadPage)

    $shownStagedVersion = $StagedVersion

    if (-not $shownStagedVersion) {
        $shownStagedVersion = 'none'
    }

    if (-not $NewestVersion) {
        Write-Host ('{0,-20} have {1,-24} check by hand: {2}' -f $ProductName, $shownStagedVersion, $DownloadPage)
    }

    elseif ($StagedVersion -eq $NewestVersion) {
        Write-Host ('{0,-20} {1,-29} up to date' -f $ProductName, $StagedVersion)
    }

    else {
        Write-Host ('{0,-20} have {1,-24} NEWER: {2}  ->  {3}' -f $ProductName, $shownStagedVersion, $NewestVersion, $DownloadPage)
    }

}


# Compares staged installers in INSTALLERS_DIR with the vendors' current releases. Downloads nothing.
# A vendor page that can't be read only turns its line into "check by hand", so one failure never stops the other checks.
function Invoke-CheckUpdatesCommand {

    $installersFolder = $script:Config.INSTALLERS_DIR

    if (-not $installersFolder -or -not (Test-Path -LiteralPath $installersFolder -PathType Container)) {
        throw 'INSTALLERS_DIR is not set in build\config.env, or the folder it names does not exist. This command compares the installers in that folder with the newest versions. Set it, and plug its drive in if it is on one.'
    }

    # NVIDIA app: the version is in the installer's file name, after a v.
    $versionOnDrive = (Find-FirstMatch (Get-FileNamesInFolder (Join-RelativePath $installersFolder 'NVIDIA-App')) 'v[0-9.]+[0-9]') -replace '^v', ''
    $latestVersion = (Find-LatestVersion 'https://www.nvidia.com/en-us/software/nvidia-app/' 'NVIDIA_app_v[0-9.]+[0-9]') -replace '^NVIDIA_app_v', ''

    Write-VersionReport 'NVIDIA app' $versionOnDrive $latestVersion 'https://www.nvidia.com/en-us/software/nvidia-app/'

    # AMD Adrenalin: the version follows "edition-" in the installer's file name.
    $versionOnDrive = (Find-FirstMatch (Get-FileNamesInFolder (Join-RelativePath $installersFolder 'AMD')) 'edition-[0-9.]+[0-9]') -replace '^edition-', ''
    $latestVersion = (Find-LatestVersion 'https://www.amd.com/en/support/download/drivers.html' 'adrenalin-edition-[0-9]+\.[0-9]+\.[0-9]+') -replace '^adrenalin-edition-', ''

    Write-VersionReport 'AMD Adrenalin' $versionOnDrive $latestVersion 'https://www.amd.com/en/support/download/drivers.html'

    # AMD chipset: a four-part version number in the installer's file name.
    $versionOnDrive = Find-FirstMatch (Get-FileNamesInFolder (Join-RelativePath $installersFolder 'Chipset/AMD')) '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+'
    $latestVersion = (Find-LatestVersion 'https://www.amd.com/en/support/downloads/drivers.html/chipsets/am5/x870e.html' 'amd_chipset_software_[0-9.]+[0-9]') -replace '^amd_chipset_software_', ''

    Write-VersionReport 'AMD chipset' $versionOnDrive $latestVersion 'https://www.amd.com/en/support/downloads/drivers.html/chipsets/am5/x870e.html'

    # These two have no automatic version check, so the report always says to check them by hand.
    Write-VersionReport 'Intel graphics' (Find-FirstMatch (Get-FileNamesInFolder (Join-RelativePath $installersFolder 'Intel')) 'gfx_win_[0-9.]+[0-9]') '' 'https://www.intel.com/content/www/us/en/download/785597/intel-arc-graphics-windows.html'
    Write-VersionReport 'Intel chipset' (Find-FirstMatch (Get-FileNamesInFolder (Join-RelativePath $installersFolder 'Chipset/Intel')) '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+') '' 'https://www.intel.com/content/www/us/en/download/19347/chipset-inf-utility.html'

}


# Prints the usage text: the comment block at the top of this file, up to the first line that isn't a comment.
function Write-Usage {

    foreach ($scriptLine in [IO.File]::ReadAllLines($PSCommandPath)) {

        if (-not $scriptLine.StartsWith('#')) {
            break
        }

        Write-Host $scriptLine
    }

}


# Start

# The tests load this file with a dot (. build\make-usb.ps1) to reach the functions above, so nothing below runs for them.
if ($MyInvocation.InvocationName -eq '.') {
    return
}

# Each command and the function that runs it.
$commandFunctions = [ordered]@{
    'all'           = 'Invoke-AllCommand'
    'ventoy'        = 'Invoke-VentoyCommand'
    'scripts'       = 'Invoke-ScriptsCommand'
    'library'       = 'Invoke-LibraryCommand'
    'universal'     = 'Invoke-UniversalCommand'
    'tools'         = 'Invoke-ToolsCommand'
    'gpuz'          = 'Invoke-GpuZCommand'
    'linux'         = 'Invoke-LinuxCommand'
    'verify'        = 'Invoke-VerifyCommand'
    'check-updates' = 'Invoke-CheckUpdatesCommand'
}

if (-not $Command) {
    Write-Usage
    exit 1
}

if (-not $commandFunctions.Contains($Command)) {
    Write-Host "unknown command: $Command"
    Write-Usage
    exit 1
}

$configPath = Get-BuildConfigPath

if ($configPath -like '*config.example.env') {
    Write-Host 'note: build\config.env not found, using build\config.example.env (copy it and edit for your shop)'
}

# Every refusal and failure stops the command with a message, and the script exits with 1 so a calling script can tell.
try {
    $script:Config = Import-BuildConfig $configPath
    & $commandFunctions[$Command] @CommandArguments
}

catch {
    Write-Host $_.Exception.Message

    # This script's own refusals and failures explain themselves. Anything else is an error it did not expect, so where it happened is shown too.
    # An error thrown with plain text has that text as its ID, which is how the two are told apart.
    if ($_.FullyQualifiedErrorId -ne $_.Exception.Message) {

        Write-Host ''
        Write-Host "The '$Command' step stopped because of an error it did not expect. It is safe to run it again."
        Write-Host "  Error type: $($_.Exception.GetType().FullName) (0x$('{0:X8}' -f $_.Exception.HResult))"

        if ($_.Exception.InnerException) {
            Write-Host "  Caused by: $($_.Exception.InnerException.Message)"
        }

        Write-Host "  Where: make-usb.ps1, line $($_.InvocationInfo.ScriptLineNumber): $(([string]$_.InvocationInfo.Line).Trim())"
        Write-Host '  If the drive was unplugged, plug it back in. If it is full, free some space on it.'
    }

    exit 1
}

exit 0