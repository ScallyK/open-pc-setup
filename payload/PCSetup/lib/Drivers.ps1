
# Driver selection and installation.
# Strategy: pnputil every INF (silent, reliable, driver-only), then run only the few vendor installers known to take silent switches and to add services that INFs alone do not.

$script:SkipNameRegex = 'bios|^mb_utility|utility|AIDA64|CPU_Z|^GCC|Control ?Center|ArmouryCrate|MSI-Center|Dynamic-Lighting|MB_ModelApp|DriverHub|firmware|\.pdf$|^7D[0-9A-Z]{2}v|^7E[0-9A-Z]{2}v|^ROG-|^TUF-|^PRIME-|^ProArt-|^\._'

# Sort key: trailing yyyymmdd date if present, then the numeric version runs. Higher is newer.
function Get-VersionKey {

    param([string]$Name)

    $date = 0
    $dateMatches = [regex]::Matches($Name, '(?<![0-9])(20[12][0-9][01][0-9][0-3][0-9])(?![0-9])')

    if ($dateMatches.Count -gt 0) {
        $date = [int]$dateMatches[$dateMatches.Count - 1].Value
    }

    $nums = @([regex]::Matches(($Name -replace '20[12][0-9][01][0-9][0-3][0-9]', ''), '[0-9]+') | ForEach-Object { [int64]($_.Value.PadLeft(12, '0').Substring([math]::Max(0, $_.Value.PadLeft(12, '0').Length - 12))) })
    
    return ('{0:D8}|' -f $date) + (($nums | ForEach-Object { '{0:D12}' -f $_ }) -join '.')

}

function Get-DriverFamily {

    # Same driver in two versions must collapse to one family; different chips must not.
    param([string]$Name)

    $familyName = $Name -replace '\.(zip|rar|7z|exe)$', ''
    $familyName = $familyName -replace '_?[vV]\.?[0-9][0-9._-]*.*$', ''
    $familyName = $familyName -replace '(_|-)?20[12][0-9][01][0-9][0-3][0-9].*$', ''
    $familyName = $familyName -replace '[0-9]+(\.[0-9]+)+.*$', ''
    $familyName = $familyName -replace '_(TP|SZ|TSD|SZ-TSD|TP_TSD)(_|$)', '_' -replace '_W(IN)?1[01](_64)?', '' -replace '_64', ''

    return $familyName.ToUpperInvariant().TrimEnd('_', '-', '.', ' ')

}

# Picks the newest item per family. A folder and its own same-named archive/exe count once.
function Select-NewestDrivers {

    param([string[]]$Names)

    $keep = @{}

    foreach ($name in $Names) {

        if ($name -match $script:SkipNameRegex) {
            continue
        }

        $base = $name -replace '\.(zip|rar|7z|exe)$', ''
        $family = Get-DriverFamily $name
        $key = Get-VersionKey $base

        if (-not $keep.ContainsKey($family) -or $key -gt $keep[$family].key -or ($key -eq $keep[$family].key -and $name -notmatch '\.(zip|rar|7z|exe)$')) {
            $keep[$family] = @{ key = $key; name = $name }
        }

    }

    return @($keep.Values | ForEach-Object { $_.name } | Sort-Object)

}

function Expand-Package {

    param([string]$Archive, [string]$Dest, [string]$SevenZip)

    New-Item -ItemType Directory -Path $Dest -Force | Out-Null

    return (Invoke-Installer -File $SevenZip -Arguments "x -y -bd `"-o$Dest`" `"$Archive`"" -TimeoutMinutes 20 -Hidden)

}

# Builds the list of motherboards setup can pick from by reading the board folders on the USB drive. Each folder in Library\Motherboards\<Vendor>\ is one board, so copying a folder onto the drive adds a board and deleting it removes the board, with no list to rebuild.
# Each board also gets the items from its matching folder in Installers\Boards\Motherboards\<Vendor>\, the vendor downloads that fill gaps in an incomplete Library folder.
function Get-BoardCatalog {

    param([string]$UsbRoot)

    $motherboardsFolder = Join-Path (Get-LibraryFolder $UsbRoot) 'Motherboards'
    $vendorDownloadsFolder = Join-Path (Join-Path (Join-Path $UsbRoot 'Installers') 'Boards') 'Motherboards'

    # A drive without a Library still works: setup offers no boards and Windows Update finds the drivers.
    if (-not (Test-Path -LiteralPath $motherboardsFolder)) {
        return @()
    }

    # Names starting with a dot are hidden folders and the "._" metadata files macOS leaves on USB drives, so they are never boards or drivers.
    $vendorFolders = @(Get-ChildItem -LiteralPath $motherboardsFolder -Directory | Where-Object { -not $_.Name.StartsWith('.') } | Sort-Object Name)

    foreach ($vendorFolder in $vendorFolders) {

        # The vendor folder's name is turned into the same vendor name the PC reports (Asus and ASUSTeK both become ASUS), so the PC's own maker's boards are matched first. A maker setup doesn't know, such as Biostar, keeps its folder name.
        $vendorName = Get-VendorKey $vendorFolder.Name

        if (-not $vendorName) {
            $vendorName = $vendorFolder.Name.ToUpperInvariant()
        }

        $boardFolders = @(Get-ChildItem -LiteralPath $vendorFolder.FullName -Directory | Where-Object { -not $_.Name.StartsWith('.') } | Sort-Object Name)

        foreach ($boardFolder in $boardFolders) {

            $libraryItems = @(Get-ChildItem -LiteralPath $boardFolder.FullName | Where-Object { -not $_.Name.StartsWith('.') })
            $vendorDownloadItems = @()
            $vendorDownloadBoardFolder = Join-Path (Join-Path $vendorDownloadsFolder $vendorFolder.Name) $boardFolder.Name

            if (Test-Path -LiteralPath $vendorDownloadBoardFolder) {
                $vendorDownloadItems = @(Get-ChildItem -LiteralPath $vendorDownloadBoardFolder | Where-Object { -not $_.Name.StartsWith('.') })
            }

            $itemCount = $libraryItems.Count + $vendorDownloadItems.Count

            [pscustomobject]@{
                folder = "Motherboards/$($vendorFolder.Name)/$($boardFolder.Name)"
                vendor = $vendorName
                name = $boardFolder.Name
                empty = ($itemCount -eq 0)
                itemCount = $itemCount
                extraItems = $vendorDownloadItems.Count
            }
        }
    }

}


# Counts the driver files (.inf, including those inside zips) and the total size of a board's folders, for the setup window. Only the board on screen is measured, because reading every board's zips would slow down opening the window.
# Missing folders are skipped, so the Library folder and its vendor downloads folder can both be passed whether or not the second exists.
function Measure-BoardFolder {

    param([string[]]$BoardFolders)

    Add-Type -AssemblyName System.IO.Compression.FileSystem

    $driverFileCount = 0
    $totalBytes = [int64]0

    foreach ($boardFolder in $BoardFolders) {

        if (-not (Test-Path -LiteralPath $boardFolder)) {
            continue
        }

        foreach ($boardFile in Get-ChildItem -LiteralPath $boardFolder -Recurse -File | Where-Object { -not $_.Name.StartsWith('._') }) {

            $totalBytes += $boardFile.Length

            if ($boardFile.Extension -eq '.inf') {
                $driverFileCount++
            }
            elseif ($boardFile.Extension -eq '.zip') {

                # Only the zip's list of contents is read, which is quick even for large packages. A zip that cannot be read counts as having no drivers.
                try {
                    $zipArchive = [System.IO.Compression.ZipFile]::OpenRead($boardFile.FullName)

                    try {
                        $driverFileCount += @($zipArchive.Entries | Where-Object { $_.Name -like '*.inf' }).Count
                    }
                    finally {
                        $zipArchive.Dispose()
                    }
                }
                catch {
                    Write-Verbose "Could not read the zip $($boardFile.FullName): $_"
                }
            }
        }
    }

    return @{ infCount = $driverFileCount; sizeMB = [int64][math]::Floor($totalBytes / 1048576) }

}


# Copies the newest driver items for a board into Downloads and extracts them. Returns folder paths.
# BoardPath can list several folders (the Library board folder, then Installers\Boards extras): all items compete for "newest", and an item in a later folder replaces a same-named earlier one.
function Copy-BoardDrivers {

    param([string[]]$BoardPath, [string]$Dest, [string]$SevenZip)

    New-Item -ItemType Directory -Path $Dest -Force | Out-Null

    $srcMap = @{}

    foreach ($bp in $BoardPath) {
        if (-not $bp -or -not (Test-Path -LiteralPath $bp)) {
            continue
        }

        Get-ChildItem -LiteralPath $bp -Force | Where-Object { $_.Name -notlike "._*" -and $_.Name -ne ".DS_Store" } | ForEach-Object { $srcMap[$_.Name] = $_.FullName }
    }

    $pick = Select-NewestDrivers @($srcMap.Keys)

    foreach ($name in $pick) {

        $src = $srcMap[$name]
        $base = $name -replace '\.(zip|rar|7z|exe)$', ''
        $out = Join-Path $Dest $base

        if ((Get-Item -LiteralPath $src).PSIsContainer) {
            Write-Log "Copy driver folder $name"
            & robocopy.exe $src $out /E /R:1 /W:1 /NFL /NDL /NJH /NJS /NP /XF ._* .DS_Store | Out-Null
        }

        else {

            Write-Log "Extract $name"

            $tmp = Join-Path $Dest $name

            Copy-Item -LiteralPath $src -Destination $tmp -Force

            [void](Expand-Package $tmp $out $SevenZip)

            Remove-Item -LiteralPath $tmp -Force
        }

        # Gigabyte packages hold a single self-extracting exe with no INFs (loose or inside a zip).
        if (-not (Get-ChildItem -LiteralPath $out -Recurse -Filter *.inf -ErrorAction SilentlyContinue | Select-Object -First 1)) {

            Get-ChildItem -LiteralPath $out -Filter *.exe -ErrorAction SilentlyContinue | ForEach-Object {
                if ((Expand-Package $_.FullName $out $SevenZip) -eq 0) {
                    Remove-Item -LiteralPath $_.FullName -Force
                }
            }

        }
    }

    # Nested archives (Asus zips-in-folders, MSI drivers.rar contents).
    # Filter on Extension, not -Include: Windows PowerShell 5.1 ignores -Include with -LiteralPath, which ran 7-Zip on every file (DLLs open as archives too), endlessly. The list is taken once so new files are not revisited.
    $nested = @(Get-ChildItem -LiteralPath $Dest -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in '.zip', '.rar' })
    
    $nested | ForEach-Object {
        $unpackedFolder = Join-Path $_.DirectoryName $_.BaseName

        if ((Expand-Package $_.FullName $unpackedFolder $SevenZip) -eq 0) {
            Remove-Item -LiteralPath $_.FullName -Force
        }
    }

    return @(Get-ChildItem -LiteralPath $Dest -Directory | ForEach-Object { $_.FullName })

}

# Finds network drivers by what the INF declares, so vendor naming does not matter.
function Install-NetworkDrivers {

    # -All installs every network driver found, for a PC the matching ones did not get online.
    param([string]$Root, [switch]$All)
    
    $hits = Get-ChildItem -LiteralPath $Root -Recurse -Filter *.inf -ErrorAction SilentlyContinue |
    Where-Object { Select-String -LiteralPath $_.FullName -Pattern '^\s*Class\s*=\s*Net\s*$' -Quiet -ErrorAction SilentlyContinue }

    # Only INFs written for a device in this PC are installed. The universal pack holds about 200 network INFs, and installing every one took 4 to 9 minutes on real builds.
    $presentHardwareIds = @(Get-PresentHardwareIds)

    if ($presentHardwareIds.Count -and -not $All) {
        $hits = @(Select-InfsForHardware -Infs $hits -HardwareIds $presentHardwareIds)
    }
    
    foreach ($inf in $hits) {
        Write-Log "Network driver $($inf.FullName)"
        & pnputil.exe /add-driver $inf.FullName /install 2>&1 | Out-Null

        # 259 = already up to date, or no such device in this PC. 3010 = installed, restart needed.
        if ($LASTEXITCODE -notin 0, 259, 3010) {
            Write-Log "pnputil exit $LASTEXITCODE for $($inf.Name)" 'WARN'
        }
    }

    return @($hits).Count

}

# The short PCI and USB IDs of every device Windows can see (PCI\VEN_8086&DEV_2725, USB\VID_0BDA&PID_8832), with or without a driver.
function Get-PresentHardwareIds {

    $hardwareIds = foreach ($device in @(Get-CimInstance Win32_PnPEntity -ErrorAction SilentlyContinue)) {

        foreach ($hardwareId in @($device.HardwareID)) {

            if ([string]$hardwareId -match '^(PCI\\VEN_[0-9A-F]{4}&DEV_[0-9A-F]{4}|USB\\VID_[0-9A-F]{4}&PID_[0-9A-F]{4})') {
                $Matches[1].ToUpperInvariant()
            }
        }
    }

    return @($hardwareIds | Select-Object -Unique)

}

# Keeps the INFs that name at least one of the given hardware IDs. Select-String reads UTF-16 INFs too, and ignores case. Pure apart from reading the files, so it is unit-tested.
function Select-InfsForHardware {

    param($Infs, [string[]]$HardwareIds)

    @($Infs | Where-Object { $_ -and (Select-String -LiteralPath $_.FullName -Pattern $HardwareIds -SimpleMatch -Quiet -ErrorAction SilentlyContinue) })

}

function Install-InfFolder {

    param([string]$Folder)

    if (-not (Get-ChildItem -LiteralPath $Folder -Recurse -Filter *.inf -ErrorAction SilentlyContinue | Select-Object -First 1)) {
        return $false
    }

    Write-Log "pnputil $Folder"

    $out = & pnputil.exe /add-driver (Join-Path $Folder '*.inf') /subdirs /install 2>&1
    $code = $LASTEXITCODE

    Add-Content -Path (Join-Path $script:LogDir 'pnputil.log') -Value ($out | Out-String)
    Write-Log "pnputil exit $code"

    return $true

}

$script:VendorInstallers = @(

    @{ file = 'AMD_Chipset_Software.exe'; args = '/S' },
    @{ file = 'SetupChipset.exe'; args = '-s -norestart' },   # Install-VendorInstallers swaps in the newer switches for 10.1.20000 and later
    @{ file = 'SetupME.exe'; args = '-s -norestart' },
    @{ file = 'SetupSerialIO.exe'; args = '-s -norestart' }

)

function Install-VendorInstallers {

    param([string]$Folder, [int]$TimeoutMinutes = 30, [string[]]$Skip = @())

    foreach ($vendorInstaller in $script:VendorInstallers) {

        if ($vendorInstaller.file -in $Skip) {
            Write-Log "Skipping board copy of $($vendorInstaller.file); a newer generic package is used"
            continue
        }

        $hit = Get-ChildItem -LiteralPath $Folder -Recurse -Filter $vendorInstaller.file -ErrorAction SilentlyContinue | Select-Object -First 1

        if ($hit) {

            $installerArguments = $vendorInstaller.args

            if ($vendorInstaller.file -eq 'SetupChipset.exe') {
                $installerArguments = Get-IntelChipsetArguments ([string]$hit.VersionInfo.ProductVersion)
            }

            [void](Invoke-Installer -File $hit.FullName -Arguments $installerArguments -TimeoutMinutes $TimeoutMinutes)
        }
    }

}

# Intel changed the chipset installer's switches. Version 10.1.20000 and later (seen with 10.1.20658.8883) stop on an "invalid command line" box when given the old -s, and take /exenoui /qn /norestart instead (Intel's readme). Older packages keep -s -norestart.
function Get-IntelChipsetArguments {

    param([string]$Version)

    $versionParts = @([regex]::Matches($Version, '\d+') | ForEach-Object { [int64]$_.Value })

    if ($versionParts.Count -ge 3 -and ($versionParts[0] -gt 10 -or ($versionParts[0] -eq 10 -and ($versionParts[1] -gt 1 -or ($versionParts[1] -eq 1 -and $versionParts[2] -ge 20000))))) {
        return '/exenoui /qn /norestart'
    }

    return '-s -norestart'

}

# Newest generic chipset package for this CPU's vendor from the USB (Installers/Chipset/AMD or Intel).
# Board folders are often older or missing it. Returns $null when none applies.
function Get-GenericChipset {

    param([string]$UsbRoot)

    if (-not $UsbRoot) {
        return $null
    }

    $cpu = (Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1).Manufacturer

    $kind = if ($cpu -match 'AMD') {
        @{ glob = 'AMD\amd_chipset_software_*.exe'; prefix = '^amd_chipset_software_'; args = '/S'; skip = 'AMD_Chipset_Software.exe' }
    }
    elseif ($cpu -match 'Intel') {
        @{ glob = 'Intel\SetupChipset_*.exe'; prefix = '^SetupChipset_'; args = ''; skip = 'SetupChipset.exe' }
    }
    else {
        return $null
    }

    $chipsetFile = Get-ChildItem -Path (Join-Path $UsbRoot ('Installers\Chipset\' + $kind.glob)) -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -notlike '._*' } |
    Sort-Object { Get-VersionKey ($_.BaseName -replace $kind.prefix, '') } -Descending | Select-Object -First 1
    
    if (-not $chipsetFile) {
        return $null
    }
    
    $chipsetVendor = if ($cpu -match 'AMD') {
        'AMD'
    }
    else {
        'Intel'
    }

    $chipsetVersion = $chipsetFile.BaseName -replace $kind.prefix, ''
    $chipsetArguments = $kind.args

    if ($chipsetVendor -eq 'Intel') {
        $chipsetArguments = Get-IntelChipsetArguments $chipsetVersion
    }

    return @{ file = $chipsetFile.FullName; version = $chipsetVersion; args = $chipsetArguments; skip = $kind.skip; vendor = $chipsetVendor }

}

# 7-Zip is not bundled: build/make-usb.sh tools puts the official 7-Zip MSI in Tools\7-Zip on the USB.
# An administrative install (msiexec /a) only unpacks its files, so nothing is installed on the PC.
function Get-SevenZip {

    param([string]$UsbRoot)

    $dir = Join-Path $script:Work '7zip'
    $have = Get-ChildItem -LiteralPath $dir -Recurse -Filter 7z.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    
    if ($have) {
        return $have.FullName
    }

    $msi = if ($UsbRoot) {
        Get-ChildItem -LiteralPath (Join-Path $UsbRoot 'Tools\7-Zip') -Filter '*.msi' -ErrorAction SilentlyContinue | Where-Object { $_.Name -notlike '._*' } | Select-Object -First 1
    }
    
    if (-not $msi) {
        Write-Log '7-Zip MSI not found in Tools\7-Zip on the USB; driver archives cannot be unpacked' 'WARN'
        return $null
    }
    
    [void](Invoke-Installer -File 'msiexec.exe' -Arguments "/a `"$($msi.FullName)`" /qn TARGETDIR=`"$dir`"" -TimeoutMinutes 5)
    
    $exe = Get-ChildItem -LiteralPath $dir -Recurse -Filter 7z.exe -ErrorAction SilentlyContinue | Select-Object -First 1

    if ($exe) {
        return $exe.FullName
    }

    return $null

}