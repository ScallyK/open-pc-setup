# Tests for build/make-usb.ps1, the Windows drive builder.
# They run on any system with PowerShell: Windows' disk commands and curl are replaced with stand-ins, and every command writes to a fake drive (a temporary folder) instead of a real USB drive.
# Run it on its own, or through tests/run-tests.ps1. The exit code is the number of failed checks.

$ErrorActionPreference = 'Stop'

$projectRoot = Split-Path -Parent $PSScriptRoot
$failureCount = 0

function Check {

    param([string]$CheckName, [bool]$Passed)

    if ($Passed) {
        Write-Host "ok   make-usb: $CheckName"
    }
    else {
        Write-Host "FAIL make-usb: $CheckName"
        $script:failureCount++
    }

}


# True when the script block stops with an error whose message matches the pattern.
function Test-Throws {

    param([scriptblock]$CodeToRun, [string]$MessagePattern)

    try {
        & $CodeToRun | Out-Null
    }
    catch {
        return ($_.Exception.Message -match $MessagePattern)
    }

    return $false

}


# Loads the functions from build/make-usb.ps1. The dot makes it stop before running a command.
. (Join-Path $projectRoot 'build/make-usb.ps1')

# Everything the tests write goes under one temporary folder, removed at the end.
$testFolder = Join-Path ([IO.Path]::GetTempPath()) ("make-usb-tests-" + [guid]::NewGuid().ToString('N'))
$fakeDrive = Join-Path $testFolder 'drive'
[void][IO.Directory]::CreateDirectory($fakeDrive)


# Stand-ins for Windows' disk commands

# The disk the fake drive appears to be on. Tests change one property at a time to check each refusal.
$script:FakeDisk = @{ Number = 7; FriendlyName = 'Test USB'; BusType = 'USB'; IsBoot = $false; IsSystem = $false; Size = 256000000000 }

# The volume names of the fake disk's partitions, in partition order: Ventoy's data partition, then VTOYEFI.
$script:FakePartitionVolumeNames = @('Ventoy', 'VTOYEFI')

# The drives Get-Volume lists when it is not given partitions (used to find the drive named Ventoy).
$script:FakeVentoyVolumes = @()

function Get-Partition {

    [CmdletBinding()]
    param([string]$DriveLetter, [int]$DiskNumber)

    # With a disk number, every partition on that disk; with a drive letter, the partition behind it.
    if ($PSBoundParameters.ContainsKey('DiskNumber')) {

        for ($partitionIndex = 0; $partitionIndex -lt $script:FakePartitionVolumeNames.Count; $partitionIndex++) {
            [pscustomobject]@{ DiskNumber = $DiskNumber; PartitionNumber = $partitionIndex + 1 }
        }

        return
    }

    return [pscustomobject]@{ DiskNumber = $script:FakeDisk.Number; PartitionNumber = 1 }

}

function Get-Disk {

    [CmdletBinding()]
    param([int]$Number)

    return [pscustomobject]$script:FakeDisk

}

function Get-Volume {

    [CmdletBinding()]
    param([Parameter(ValueFromPipeline = $true)]$Partition)

    process {

        if ($Partition) {
            [pscustomobject]@{ FileSystemLabel = $script:FakePartitionVolumeNames[$Partition.PartitionNumber - 1] }
        }
        else {
            $script:FakeVentoyVolumes
        }
    }

}


# A stand-in for curl

# Each URL the fake curl can "download", and the local file it copies for it. Any other URL fails like curl does (exit code 22).
$script:FakeDownloads = @{}
$script:FakeCurlCallCount = 0

function Invoke-FakeCurl {

    $outputPath = $null
    $downloadUrl = $args[$args.Count - 1]

    for ($argumentIndex = 0; $argumentIndex -lt $args.Count - 1; $argumentIndex++) {

        if ($args[$argumentIndex] -eq '-o') {
            $outputPath = $args[$argumentIndex + 1]
        }
    }

    $script:FakeCurlCallCount++

    if ($script:FakeDownloads.ContainsKey($downloadUrl)) {
        Copy-Item -LiteralPath $script:FakeDownloads[$downloadUrl] -Destination $outputPath -Force
        $global:LASTEXITCODE = 0
    }
    else {
        $global:LASTEXITCODE = 22
    }

}

$script:CurlProgram = 'Invoke-FakeCurl'


# Makes a zip holding the given files (name -> text) and returns its path.
function New-TestZip {

    param([string]$ZipPath, [hashtable]$ZipFiles)

    $zipSourceFolder = "$ZipPath.source"
    [void][IO.Directory]::CreateDirectory($zipSourceFolder)

    foreach ($zipFileName in $ZipFiles.Keys) {
        Write-Utf8File (Join-Path $zipSourceFolder $zipFileName) $ZipFiles[$zipFileName]
    }

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::CreateFromDirectory($zipSourceFolder, $ZipPath)

    return $ZipPath

}


try {

    # Settings

    $configFile = Join-Path $testFolder 'config.env'

    Write-Utf8File $configFile (@(
        '# A comment line, and a blank line next.'
        ''
        'LIBRARY_DIR=""'
        "INSTALLERS_DIR='$testFolder/installers'"
        "VENTOY_MOUNT=`"$fakeDrive`""
        'DRIVE_MIN_GB=16'
        'TIME_ZONE="Central Standard Time"'
        '#EDITION_KEY="commented out, so the default stays"'
    ) -join "`n")

    $script:Config = Import-BuildConfig $configFile

    Check 'config: double-quoted value' ($script:Config.TIME_ZONE -eq 'Central Standard Time')
    Check 'config: single-quoted value' ($script:Config.INSTALLERS_DIR -eq (Resolve-FullPath "$testFolder/installers"))
    Check 'config: bare number' ($script:Config.DRIVE_MIN_GB -eq 16)
    Check 'config: empty value keeps the default' ($script:Config.LIBRARY_DIR -eq '')
    Check 'config: commented-out line is ignored' ($script:Config.EDITION_KEY -eq 'YTMG3-N6DKC-DKB77-7M9GH-8HVX7')
    Check 'config: missing setting gets its default' ($script:Config.LINUX_IMAGES -eq 'memtest')

    Write-Utf8File (Join-Path $testFolder 'bad.env') 'DRIVE_MAX_GB="lots"'
    Check 'config: a size that is not a number is refused' (Test-Throws { Import-BuildConfig (Join-Path $testFolder 'bad.env') } 'not a whole number')

    # The example settings must load too, since they are used when config.env is missing.
    $exampleConfig = Import-BuildConfig (Join-Path $projectRoot 'build/config.example.env')
    Check 'config: the example settings load' ($exampleConfig.LOCALE -eq 'en-US' -and $exampleConfig.DRIVE_MAX_GB -eq 4096)

    # The tests below need no Installers folder unless they set one.
    $script:Config.INSTALLERS_DIR = ''


    # Answer file

    $answerFile = Join-Path $testFolder 'autounattend.xml'
    New-AnswerFile $answerFile
    $answerFileText = [IO.File]::ReadAllText($answerFile)

    Check 'answer file: placeholders filled' ($answerFileText.Contains('Central Standard Time') -and -not $answerFileText.Contains('{{'))
    Check 'answer file: valid XML' (-not (Test-Throws { [xml]$answerFileText } '.'))
    Check 'answer file: written without a byte order mark' ([IO.File]::ReadAllBytes($answerFile)[0] -eq [byte][char]'<')

    $savedEditionKey = $script:Config.EDITION_KEY
    $script:Config.EDITION_KEY = 'ytmg3-n6dkc-dkb77-7m9gh-8hvx7'
    Check 'answer file: lower-case key refused' (Test-Throws { New-AnswerFile $answerFile } 'EDITION_KEY')
    $script:Config.EDITION_KEY = $savedEditionKey

    $savedTimeZone = $script:Config.TIME_ZONE
    $script:Config.TIME_ZONE = 'UTC</TimeZone><x>'
    Check 'answer file: XML in a value refused' (Test-Throws { New-AnswerFile $answerFile } 'TIME_ZONE')
    $script:Config.TIME_ZONE = $savedTimeZone


    #

    Check 'find: VENTOY_MOUNT used when it exists' ((Find-VentoyDataFolder $script:Config) -eq $fakeDrive)

    $script:Config.VENTOY_MOUNT = ''
    Check 'find: no Ventoy drive gives nothing' ($null -eq (Find-VentoyDataFolder $script:Config))

    $script:FakeVentoyVolumes = @([pscustomobject]@{ FileSystemLabel = 'Ventoy'; DriveLetter = 'E' }, [pscustomobject]@{ FileSystemLabel = 'Data'; DriveLetter = 'F' })
    Check 'find: the one drive named Ventoy' ((Find-VentoyDataFolder $script:Config) -eq 'E:\')

    $script:FakeVentoyVolumes += [pscustomobject]@{ FileSystemLabel = 'Ventoy'; DriveLetter = 'G' }
    Check 'find: two drives named Ventoy refused' (Test-Throws { Find-VentoyDataFolder $script:Config } 'more than one')

    $script:FakeVentoyVolumes = @()
    Check 'check: no drive refused' (Test-Throws { Assert-VentoyDrive } 'no Ventoy drive')

    $script:Config.VENTOY_MOUNT = $fakeDrive
    Assert-VentoyDrive
    Check 'check: a good USB drive passes' ($script:VentoyDataFolder -eq (Resolve-FullPath $fakeDrive))

    $script:FakeDisk.BusType = 'NVMe'
    Check 'check: internal drive refused' (Test-Throws { Assert-VentoyDrive } 'not a USB drive')
    $script:FakeDisk.BusType = 'USB'

    $script:FakeDisk.IsSystem = $true
    Check 'check: system drive refused' (Test-Throws { Assert-VentoyDrive } 'system')
    $script:FakeDisk.IsSystem = $false

    $script:FakePartitionVolumeNames = @('Ventoy', 'EFI')
    Check 'check: drive without VTOYEFI refused' (Test-Throws { Assert-VentoyDrive } 'VTOYEFI')
    $script:FakePartitionVolumeNames = @('Ventoy', 'VTOYEFI')

    $script:FakeDisk.Size = 8000000000
    Check 'check: drive below DRIVE_MIN_GB refused' (Test-Throws { Assert-VentoyDrive } 'outside DRIVE_MIN_GB')
    $script:FakeDisk.Size = 9000000000000
    Check 'check: drive above DRIVE_MAX_GB refused' (Test-Throws { Assert-VentoyDrive } 'outside DRIVE_MIN_GB')
    $script:FakeDisk.Size = 256000000000

    $script:Config.LIBRARY_DIR = Join-Path $fakeDrive 'Library'
    Check 'check: Library on the target refused' (Test-Throws { Assert-VentoyDrive } 'LIBRARY_DIR is on the target')
    $script:Config.LIBRARY_DIR = ''

    $savedProjectRoot = $script:ProjectRoot
    $script:ProjectRoot = Join-Path $fakeDrive 'open-pc-setup'
    Check 'check: project on the target refused' (Test-Throws { Assert-VentoyDrive } 'project is on the target')
    $script:ProjectRoot = $savedProjectRoot

    Check 'paths: a sibling folder with a longer name is not inside' (-not (Test-PathInsideFolder (Join-Path $testFolder 'drive2/x') $fakeDrive))


    # Copying 

    $syncSource = Join-Path $testFolder 'sync-source'
    $syncTarget = Join-Path $testFolder 'sync-target'

    foreach ($sourceFile in @('a.txt', 'sub/b.txt', 'config/wifi.json', 'config/settings.json', '._a.txt', '.DS_Store', 'System Volume Information/c.txt', 'name [1].txt')) {
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName((Join-RelativePath $syncSource $sourceFile)))
        Write-Utf8File (Join-RelativePath $syncSource $sourceFile) "text of $sourceFile"
    }

    $copiedFiles = @(Sync-Folder $syncSource $syncTarget -ExcludedNames (Get-LibraryExcludedNames) -ExcludedPaths @('config/wifi.json'))

    Check 'sync: copies the wanted files' ($copiedFiles.Count -eq 4 -and (Test-Path -LiteralPath (Join-Path $syncTarget 'sub/b.txt')) -and (Test-Path -LiteralPath (Join-Path $syncTarget 'name [1].txt')))
    Check 'sync: skips excluded names and paths' (-not (Test-Path (Join-Path $syncTarget 'config/wifi.json')) -and -not (Test-Path -LiteralPath (Join-Path $syncTarget '._a.txt')) -and -not (Test-Path (Join-Path $syncTarget 'System Volume Information')))
    Check 'sync: leaves no .part files' (@(Get-ChildItem $syncTarget -Recurse -Filter '*.part').Count -eq 0)
    Check 'sync: keeps the modified time' ([IO.File]::GetLastWriteTimeUtc((Join-Path $syncSource 'a.txt')) -eq [IO.File]::GetLastWriteTimeUtc((Join-Path $syncTarget 'a.txt')))
    Check 'sync: a second run copies nothing' (@(Sync-Folder $syncSource $syncTarget -ExcludedNames (Get-LibraryExcludedNames) -ExcludedPaths @('config/wifi.json')).Count -eq 0)

    Write-Utf8File (Join-Path $syncSource 'a.txt') 'changed, and longer than before'
    $listedFiles = @(Sync-Folder $syncSource $syncTarget -ExcludedNames (Get-LibraryExcludedNames) -ExcludedPaths @('config/wifi.json') -ListOnly)

    Check 'sync: list-only finds the changed file' ($listedFiles.Count -eq 1 -and $listedFiles[0] -eq 'a.txt')
    Check 'sync: list-only copies nothing' ([IO.File]::ReadAllText((Join-Path $syncTarget 'a.txt')) -eq 'text of a.txt')

    [IO.File]::SetAttributes((Join-Path $syncTarget 'a.txt'), [IO.FileAttributes]::ReadOnly)
    [void](Sync-Folder $syncSource $syncTarget -ExcludedNames (Get-LibraryExcludedNames))
    Check 'sync: replaces a changed read-only file' ([IO.File]::ReadAllText((Join-Path $syncTarget 'a.txt')) -eq 'changed, and longer than before')


    # The ventoy, scripts and verify commands on the fake drive 

    $fakeIso = Join-Path $testFolder 'Win11.iso'
    Write-Utf8File $fakeIso 'not really an ISO'

    Check 'ventoy: no ISO given shows usage' (Test-Throws { Invoke-VentoyCommand } 'usage')

    Invoke-VentoyCommand $fakeIso

    Check 'ventoy: ISO copied' ([IO.File]::ReadAllText((Join-Path $fakeDrive 'ISO/1-Windows11.iso')) -eq 'not really an ISO')
    Check 'ventoy: boot menu copied' (Test-Path (Join-Path $fakeDrive 'ventoy/ventoy.json'))
    Check 'ventoy: answer file written' (Test-Path (Join-Path $fakeDrive 'ventoy/autounattend.xml'))

    # The winget ID check reads GitHub; here it is replaced so the tests run offline, and its parts are tested on their own.
    Check 'winget: catalog folder from the ID' ((Get-WingetManifestFolder 'MedalB.V.Medal') -eq 'manifests/m/MedalB/V/Medal')
    Check 'winget: a folder with versions is a package' (Test-WingetPackageListing @('4.2309.0', '2.6.0.890'))
    Check 'winget: a folder of other packages is not' (-not (Test-WingetPackageListing @('Synapse3', 'Synapse4')))
    function Get-MissingWingetIds { @() }

    Invoke-ScriptsCommand

    Check 'scripts: setup scripts copied' (Test-Path (Join-Path $fakeDrive 'PCSetup/Main.ps1'))
    Check 'scripts: root launchers copied' (Test-Path -LiteralPath (Join-Path $fakeDrive 'PC Setup.cmd'))
    Check 'scripts: version.txt written' ([IO.File]::ReadAllText((Join-Path $fakeDrive 'PCSetup/version.txt')) -match '\(\d{4}-\d{2}-\d{2}\)')

    Check 'verify: a complete drive passes' (-not (Test-Throws { Invoke-VerifyCommand } '.'))

    Write-Utf8File (Join-Path $fakeDrive 'PCSetup/Main.ps1') 'changed on the drive'
    Check 'verify: a changed script is found' (Test-Throws { Invoke-VerifyCommand } 'VERIFY FOUND PROBLEMS')

    Invoke-ScriptsCommand
    Remove-Item (Join-Path $fakeDrive 'ISO/1-Windows11.iso')
    Check 'verify: a missing ISO is found' (Test-Throws { Invoke-VerifyCommand } 'VERIFY FOUND PROBLEMS')

    Check 'library: an empty LIBRARY_DIR is skipped' (-not (Test-Throws { Invoke-LibraryCommand } '.'))

    $script:Config.LIBRARY_DIR = $syncSource
    Invoke-LibraryCommand
    Check 'library: copied to the drive' (Test-Path (Join-Path (Join-Path $fakeDrive (Get-LibraryFolderName)) 'sub/b.txt'))
    $script:Config.LIBRARY_DIR = ''


    # Shop settings: build/shop copied to the drive, the shop's boot art and region

    # A pretend project, so the tests never write into the real build/shop.
    $savedProjectRoot = $script:ProjectRoot
    $script:ProjectRoot = Join-Path $testFolder 'shop-project'
    $projectShopFolder = Join-Path $script:ProjectRoot 'build/shop'
    $driveShopSettings = Join-Path $fakeDrive 'PCSetup/shop/shop.json'

    Copy-ShopSettings
    Check 'shop: nothing copied without build/shop' (-not (Test-Path -LiteralPath $driveShopSettings))

    [void][IO.Directory]::CreateDirectory((Join-Path $projectShopFolder 'theme'))
    Write-Utf8File (Join-Path $projectShopFolder 'shop.json') '{ "branding": { "company": "Project copy" } }'
    Write-Utf8File (Join-Path $projectShopFolder 'theme/background.png') 'shop boot art'

    Copy-ShopSettings
    Check 'shop: build/shop copied to a drive without shop settings' ([IO.File]::ReadAllText($driveShopSettings) -match 'Project copy')

    # Settings saved on the drive after the project's copy are kept, and the scripts step says so.
    Write-Utf8File $driveShopSettings '{ "branding": { "company": "Drive copy" } }'
    [IO.File]::SetLastWriteTimeUtc($driveShopSettings, [DateTime]::UtcNow.AddHours(1))

    $keptMessage = Copy-ShopSettings 6>&1 | Out-String
    Check 'shop: newer settings on the drive are kept' ([IO.File]::ReadAllText($driveShopSettings) -match 'Drive copy' -and $keptMessage -match 'newer')

    [IO.File]::SetLastWriteTimeUtc($driveShopSettings, [DateTime]::UtcNow.AddHours(-1))
    Copy-ShopSettings
    Check 'shop: a newer build/shop replaces the drive copy' ([IO.File]::ReadAllText($driveShopSettings) -match 'Project copy')

    $script:ProjectRoot = $savedProjectRoot

    Copy-ShopBootArt
    Check 'shop: boot art laid over the default theme' ([IO.File]::ReadAllText((Join-Path $fakeDrive 'ventoy/theme/background.png')) -eq 'shop boot art')

    # The region in the drive's shop.json replaces config.env's; values it leaves out keep config.env's.
    Write-Utf8File $driveShopSettings '{ "region": { "timeZone": "Tokyo Standard Time", "locale": "" } }'
    New-AnswerFile $answerFile
    $shopAnswerFileText = [IO.File]::ReadAllText($answerFile)
    Check 'shop: region from shop.json used in the answer file' ($shopAnswerFileText.Contains('<TimeZone>Tokyo Standard Time</TimeZone>') -and $shopAnswerFileText.Contains("<UILanguage>$($script:Config.LOCALE)</UILanguage>"))

    Write-Utf8File $driveShopSettings '{ "region": { "timeZone": "Tokyo</TimeZone><x>" } }'
    Check 'shop: XML in a shop region value refused' (Test-Throws { New-AnswerFile $answerFile } 'TIME_ZONE')

    Write-Utf8File $driveShopSettings '{ broken'
    Check 'shop: an unreadable shop.json stops the answer file' (Test-Throws { New-AnswerFile $answerFile } 'shop.json')

    Remove-Item -LiteralPath (Join-Path $fakeDrive 'PCSetup/shop') -Recurse -Force

    # The Shop settings window draws the boot menu art with Windows' graphics, so the drawing is checked on Windows only: size, background, and the accent rule's first pixel.
    if ($env:OS -eq 'Windows_NT') {

        . (Join-Path $projectRoot 'payload/PCSetup/lib/Common.ps1')
        . (Join-Path $projectRoot 'payload/PCSetup/lib/Shop.ps1')

        $bootArtFolder = Join-Path $testFolder 'boot-art'
        New-BootArt ([pscustomobject]@{ logo = ''; colors = [pscustomobject]@{ background = '#101010'; accent1 = '#22C55E' } }) $bootArtFolder

        Add-Type -AssemblyName System.Drawing
        $bootArt = New-Object System.Drawing.Bitmap (Join-Path $bootArtFolder 'background.png')
        $edgeArt = New-Object System.Drawing.Bitmap (Join-Path $bootArtFolder 'select_w.png')

        Check 'shop: boot art is 1280x720 in the shop colours' ($bootArt.Width -eq 1280 -and $bootArt.Height -eq 720 -and $bootArt.GetPixel(10, 10).R -eq 0x10 -and $bootArt.GetPixel(340, 312).G -eq 0xC5)
        Check 'shop: highlight bar has its accent edge' ($edgeArt.Width -eq 4 -and $edgeArt.Height -eq 40 -and (Test-Path -LiteralPath (Join-Path $bootArtFolder 'select_c.png')))

        $bootArt.Dispose()
        $edgeArt.Dispose()
    }


    # Downloads and test tools

    $toolZip = New-TestZip (Join-Path $testFolder 'tool.zip') @{ 'Tool.exe' = 'MZ pretend program' }
    $toolSha256 = Get-FileSha256 $toolZip

    $script:FakeDownloads['https://example.com/tool.zip'] = $toolZip
    $script:FakeDownloads['https://example.com/setup.exe?token=1'] = $fakeIso

    Check 'tool: installs and unpacks' ((Install-TestTool 'Sample' 'https://example.com/tool.zip' $toolSha256) -and (Test-Path (Join-Path $fakeDrive 'Tools/Sample/Tool.exe')))
    Check 'tool: leaves no download behind' (-not (Test-Path (Join-Path $fakeDrive 'Tools/Sample.download')))

    $callsBefore = $script:FakeCurlCallCount
    Check 'tool: same version is not downloaded again' ((Install-TestTool 'Sample' 'https://example.com/tool.zip' $toolSha256) -and $script:FakeCurlCallCount -eq $callsBefore)

    Check 'tool: wrong checksum refused' (-not (Install-TestTool 'Bad' 'https://example.com/tool.zip' ('0' * 64)))
    Check 'tool: refused download deleted' (-not (Test-Path (Join-Path $fakeDrive 'Tools/Bad.download')) -and -not (Test-Path (Join-Path $fakeDrive 'Tools/Bad')))
    Check 'tool: no checksum refused' (-not (Install-TestTool 'Unpinned' 'https://example.com/tool.zip' ''))
    Check 'tool: failed download reported' (-not (Install-TestTool 'Missing' 'https://example.com/missing.zip' $toolSha256))
    Check 'tool: plain file keeps its name without the query' ((Install-TestTool 'Plain' 'https://example.com/setup.exe?token=1' (Get-FileSha256 $fakeIso) 'file') -and (Test-Path (Join-Path $fakeDrive 'Tools/Plain/setup.exe')))

    Write-Utf8File (Join-Path $fakeDrive 'Tools/Sample/old-file.txt') 'from an older version'
    $script:FakeDownloads['https://example.com/tool-v2.zip'] = $toolZip
    [void](Install-TestTool 'Sample' 'https://example.com/tool-v2.zip' $toolSha256)
    Check 'tool: a new version replaces the old folder' (-not (Test-Path (Join-Path $fakeDrive 'Tools/Sample/old-file.txt')))

    Check 'download: existing file kept' (-not (Test-Throws { Save-Download 'https://example.com/never-fetched' $fakeIso } '.'))
    Check 'download: failure stops the command' (Test-Throws { Save-Download 'https://example.com/missing.iso' (Join-Path $testFolder 'missing.iso') } 'failed')

    $imageCopy = Join-Path $testFolder 'image.iso'
    Copy-Item $fakeIso $imageCopy
    Check 'checksum: matching image passes' (Test-ImageChecksum $imageCopy (Get-FileSha256 $fakeIso).ToUpperInvariant())
    Check 'checksum: an image that cannot be checked is taken off the boot menu' (-not (Test-ImageChecksum $imageCopy '') -and (Test-Path "$imageCopy.unverified") -and -not (Test-Path $imageCopy))

    # It is put back next time, so it is checked again without a second download.
    $callsBefore = $script:FakeCurlCallCount
    Save-Download 'https://example.com/never-fetched' $imageCopy
    Check 'checksum: an unchecked image is not downloaded again' ((Test-Path $imageCopy) -and $script:FakeCurlCallCount -eq $callsBefore)
    Check 'checksum: wrong image renamed to .bad' (-not (Test-ImageChecksum $imageCopy ('0' * 64)) -and (Test-Path "$imageCopy.bad") -and -not (Test-Path $imageCopy))


    #  Memtest86+ 

    $memtestZip = New-TestZip (Join-Path $testFolder 'memtest.zip') @{ 'mt86plus.iso' = 'pretend memtest image'; 'README.txt' = 'readme' }
    $script:FakeDownloads["https://memtest.org/download/v$($script:MemtestVersion)/mt86plus_$($script:MemtestVersion)_x86_64.iso.zip"] = $memtestZip

    $script:MemtestSha256 = '0' * 64
    Check 'memtest: wrong checksum refused' (-not (Install-Memtest) -and -not (Test-Path (Join-Path $fakeDrive 'ISO/6-memtest86plus.iso')))

    $script:MemtestSha256 = Get-FileSha256 $memtestZip
    Check 'memtest: installed' ((Install-Memtest) -and [IO.File]::ReadAllText((Join-Path $fakeDrive 'ISO/6-memtest86plus.iso')) -eq 'pretend memtest image')
    Check 'memtest: zip removed afterwards' (-not (Test-Path (Join-Path $fakeDrive 'ISO/memtest.zip')))

    $callsBefore = $script:FakeCurlCallCount
    Check 'memtest: same version not downloaded again' ((Install-Memtest) -and $script:FakeCurlCallCount -eq $callsBefore)

    $script:Config.LINUX_IMAGES = 'memtest bogus'
    Check 'linux: an unknown image fails the command' (Test-Throws { Invoke-LinuxCommand } 'SOME IMAGES FAILED')
    $script:Config.LINUX_IMAGES = 'memtest'


    # GPU-Z

    $gpuzFolder = Join-Path $testFolder 'downloads'
    [void][IO.Directory]::CreateDirectory($gpuzFolder)
    Write-Utf8File (Join-Path $gpuzFolder 'GPU-Z.9.9.9.exe') 'MZ pretend GPU-Z'
    Write-Utf8File (Join-Path $gpuzFolder 'GPU-Z.9.9.8.exe') 'not a program'
    Write-Utf8File (Join-Path $gpuzFolder 'gpu-tool.exe') 'MZ something else'
    Write-Utf8File (Join-Path $gpuzFolder 'GPU-Z.2.71.0.exe') 'MZ but not the real 2.71.0'

    Check 'gpuz: wrong file name refused' (Test-Throws { Invoke-GpuZCommand (Join-Path $gpuzFolder 'gpu-tool.exe') } 'expected a file named')
    Check 'gpuz: non-program refused' (Test-Throws { Invoke-GpuZCommand (Join-Path $gpuzFolder 'GPU-Z.9.9.8.exe') } 'not a Windows program')
    Check 'gpuz: known version with a wrong checksum refused' (Test-Throws { Invoke-GpuZCommand (Join-Path $gpuzFolder 'GPU-Z.2.71.0.exe') } 'checksum does not match')

    Invoke-GpuZCommand (Join-Path $gpuzFolder 'GPU-Z.9.9.9.exe')
    Check 'gpuz: copied to the drive' (@(Get-ChildItem (Join-Path $fakeDrive 'Tools/GPU-Z')).Name -join ',' -eq 'GPU-Z.9.9.9.exe')


    # Update check helpers

    Check 'versions: numbers compared as numbers' ((Select-NewestVersion @('25.9.1', '25.10.0', '25.10.0', '25.8.3')) -eq '25.10.0')
    Check 'versions: four-part versions' ((Select-NewestVersion @('7.2.0.1', '7.11.26.2142')) -eq '7.11.26.2142')
    Check 'versions: nothing found gives empty' ((Select-NewestVersion @()) -eq '')
    Check 'first match across file names' ((Find-FirstMatch @('readme.txt', 'NVIDIA_app_v11.0.5.420.exe') 'v[0-9.]+[0-9]') -eq 'v11.0.5.420')


    # Running the script itself

    # The same PowerShell that runs the tests (Windows PowerShell 5.1 on Windows, PowerShell 7 elsewhere).
    $powerShellProgram = (Get-Process -Id $PID).Path
    $scriptPath = Join-Path $projectRoot 'build/make-usb.ps1'

    & $powerShellProgram -NoProfile -ExecutionPolicy Bypass -File $scriptPath *> $null
    Check 'script: no command exits with 1' ($LASTEXITCODE -eq 1)

    & $powerShellProgram -NoProfile -ExecutionPolicy Bypass -File $scriptPath 'no-such-command' *> $null
    Check 'script: unknown command exits with 1' ($LASTEXITCODE -eq 1)

    & $powerShellProgram -NoProfile -ExecutionPolicy Bypass -File $scriptPath 'ventoy' (Join-Path $testFolder 'missing.iso') *> $null
    Check 'script: a failing command exits with 1' ($LASTEXITCODE -eq 1)


    # The Build USB window (build/make-usb-gui.ps1)

    # Loading the window's functions loads make-usb.ps1 again, which resets its settings, so these tests come last.
    . (Join-Path $projectRoot 'build/make-usb-gui.ps1')

    Check 'window: paths with spaces are quoted' ((Join-ProcessArguments @('-File', 'C:\Users\Sam\Win 11.iso', 'ventoy', '')) -eq '-File "C:\Users\Sam\Win 11.iso" ventoy ""')
    Check 'window: only the ventoy step gets the ISO' ((Get-StepArguments 'ventoy' 'D:\Win11.iso') -like '* ventoy D:\Win11.iso' -and (Get-StepArguments 'scripts' 'D:\Win11.iso') -like '* scripts')
    Check 'window: every step is a make-usb.ps1 command' (-not @($script:BuildSteps | Where-Object { -not (Get-Command ("Invoke-{0}Command" -f ((Get-Culture).TextInfo.ToTitleCase($_.Command))) -ErrorAction SilentlyContinue) }).Count)
    Check 'window: steps in the order the all command runs them' ((@($script:BuildSteps | ForEach-Object { $_.Command }) -join ',') -eq 'ventoy,universal,scripts,library,tools,linux,verify')

    Check 'window: nothing ticked is refused' ((Test-BuildRequest @() '') -match 'at least one')
    Check 'window: ventoy without an ISO is refused' ((Test-BuildRequest @('ventoy', 'scripts') (Join-Path $testFolder 'missing.iso')) -match 'ISO')
    Check 'window: ventoy with an ISO can start' ((Test-BuildRequest @('ventoy') $fakeIso) -eq '')
    Check 'window: other steps need no ISO' ((Test-BuildRequest @('scripts', 'verify') '') -eq '')

    # The drive check is make-usb.ps1's own, run against the stand-in disk.
    $goodDriveStatus = Get-DriveStatus $configFile
    Check 'window: a good drive is described' ($goodDriveStatus.Ready -and $goodDriveStatus.Text -match 'Ventoy drive: disk 7 \(Test USB\)')

    $script:FakeDisk.BusType = 'NVMe'
    $refusedDriveStatus = Get-DriveStatus $configFile
    Check 'window: a refused drive says why' (-not $refusedDriveStatus.Ready -and $refusedDriveStatus.Text -match 'not a USB drive')
    $script:FakeDisk.BusType = 'USB'

    # The log is read in pieces as a step writes it.
    $growingLogPath = Join-Path $testFolder 'growing.log'
    $logReadPosition = [int64]0
    Write-Utf8File $growingLogPath "first line`n"
    $firstLogRead = Read-NewLogText $growingLogPath ([ref]$logReadPosition)
    [IO.File]::AppendAllText($growingLogPath, "second line`n")
    $secondLogRead = Read-NewLogText $growingLogPath ([ref]$logReadPosition)

    Check 'window: log read from the start' ($firstLogRead -eq "first line`n")
    Check 'window: log read again gives only the new text' ($secondLogRead -eq "second line`n")
    Check 'window: missing log reads as empty' ((Read-NewLogText (Join-Path $testFolder 'none.log') ([ref]$logReadPosition)) -eq '')

    # A real step run in the background, the way the window runs it: its output lands in the log file and its exit code comes back.
    $stepOutputLog = Join-Path $testFolder 'step.log'
    $stepErrorLog = Join-Path $testFolder 'step.errors.log'
    $stepProcess = Start-BuildStep 'no-such-step' '' $stepOutputLog $stepErrorLog
    $stepProcess.WaitForExit()

    Check 'window: a failed step reports exit code 1' ($stepProcess.ExitCode -eq 1)
    Check 'window: the step output reaches the log' ([IO.File]::ReadAllText($stepOutputLog) -match 'unknown command: no-such-step')

    # An ISO path with spaces must arrive as one argument; split up, make-usb.ps1 would answer with its usage line.
    $spacedIsoFolder = Join-Path $testFolder 'folder with spaces'
    [void][IO.Directory]::CreateDirectory($spacedIsoFolder)
    $spacedIsoPath = Join-Path $spacedIsoFolder 'Win 11 x64.iso'
    Write-Utf8File $spacedIsoPath 'not really an ISO'

    $stepProcess = Start-BuildStep 'ventoy' $spacedIsoPath $stepOutputLog $stepErrorLog
    $stepProcess.WaitForExit()
    Check 'window: an ISO path with spaces arrives whole' ([IO.File]::ReadAllText($stepOutputLog) -notmatch 'usage')

    # The layout is valid XML with every control the code looks up. On Windows it is also loaded into a real window, which catches layout mistakes before anyone opens it.
    $windowLayoutXml = [xml]$script:BuilderWindowLayout
    $namedLayoutControls = @($windowLayoutXml.SelectNodes('//*[@*[local-name()="Name"]]') | ForEach-Object { $_.GetAttribute('Name', 'http://schemas.microsoft.com/winfx/2006/xaml') })
    Check 'window: layout has every control the code uses' (-not @($script:BuilderControlNames | Where-Object { $namedLayoutControls -notcontains $_ }).Count)

    if ($env:OS -eq 'Windows_NT') {

        Add-Type -AssemblyName PresentationFramework
        $loadedWindow = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $windowLayoutXml))
        Check 'window: layout loads in WPF' (-not @($script:BuilderControlNames | Where-Object { -not $loadedWindow.FindName($_) }).Count)
    }

    # On Windows this would open the real window and wait for a click, so it only runs elsewhere.
    if ($env:OS -ne 'Windows_NT') {
        & $powerShellProgram -NoProfile -ExecutionPolicy Bypass -File (Join-Path $projectRoot 'build/make-usb-gui.ps1') *> $null

        Check 'window: says it needs Windows elsewhere' ($LASTEXITCODE -eq 1)
    }
}
finally {
    Remove-Item -LiteralPath $testFolder -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host "make-usb failures: $failureCount"

exit $failureCount