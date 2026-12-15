
# Off-Windows checks: every script parses, and the pure logic behaves on real data.
$root = Split-Path -Parent $PSScriptRoot
$pc = Join-Path $root 'payload/PCSetup'
$fail = 0

function Check($name, $ok) {

    if ($ok) {
        Write-Host "ok   $name"
    }
    else {
        Write-Host "FAIL $name"
        $script:fail++
    }

}

foreach ($scriptFile in Get-ChildItem $pc -Recurse -Filter *.ps1) {
    $parseErrors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($scriptFile.FullName, [ref]$null, [ref]$parseErrors)
    Check "parse $($scriptFile.Name)" ($parseErrors.Count -eq 0)

    foreach ($parseError in $parseErrors) {
        Write-Host "  L$($parseError.Extent.StartLineNumber): $($parseError.Message)"
    }
}
. "$pc/lib/Common.ps1"
. "$pc/lib/Hardware.ps1"
. "$pc/lib/Drivers.ps1"

# A small fixture catalog: real board model names, with faked folder details. On a real drive, Get-BoardCatalog builds the catalog from the Library folders (tested further down).
$catalog = Get-Content (Join-Path $PSScriptRoot 'fixtures/boards.json') -Raw | ConvertFrom-Json

$cases = @(
 @('ASUSTeK COMPUTER INC.','ROG STRIX X870E-E GAMING WIFI','Motherboards/Asus/ROG STRIX X870E-E GAMING WIFI'),
 @('ASUSTeK COMPUTER INC.','ROG STRIX Z790-F GAMING WIFI II','Motherboards/Asus/ROG STRIX Z790-F GAMING WIFI II'),
 @('ASUSTeK COMPUTER INC.','ROG STRIX Z790-F GAMING WIFI','Motherboards/Asus/ROG STRIX Z790-F GAMING WIFI'),
 @('ASUSTeK COMPUTER INC.','TUF GAMING B550-PLUS WIFI II','Motherboards/Asus/ASUS TUF GAMING B550-PLUS WIFI II'),
 @('ASUSTeK COMPUTER INC.','ProArt X870E-CREATOR WIFI','Motherboards/Asus/ASUS ProArt X870E-CREATOR WIFI'),
 @('Micro-Star International Co., Ltd.','MAG X870E TOMAHAWK WIFI (MS-7E59)','Motherboards/MSI/MSI MAG X870E TOMAHAWK WIFI'),
 @('Micro-Star International Co., Ltd.','MAG X670E TOMAHAWK WIFI (MS-7E12)','Motherboards/Gigabyte/MAG X670E Tomahawk Wifi'),
 @('Micro-Star International Co., Ltd.','PRO Z890-S WIFI (MS-7E34)','Motherboards/MSI/MSI PRO Z890-S WiFi'),
 @('Gigabyte Technology Co., Ltd.','X870E AORUS MASTER','Motherboards/Gigabyte/X870E AORUS MASTER'),
 @('Gigabyte Technology Co., Ltd.','B650 GAMING X AX V2','Motherboards/Gigabyte/B650 Gaming X AX V2'),
 @('ASRock','A520M-HDV','Motherboards/Asrock/A520M-HDV')
)

foreach ($testCase in $cases) {
    $boardMatch = Get-BoardMatch $testCase[0] $testCase[1] $catalog
    Check "board $($testCase[1]) -> $($boardMatch.folder)" ($boardMatch.folder -eq $testCase[2])
}

Check 'unknown board gives null' ($null -eq (Get-BoardMatch 'ASUSTeK COMPUTER INC.' 'H110M-K' $catalog))
Check 'empty folder never auto-matched' ($null -eq (Get-BoardMatch 'Micro-Star International Co., Ltd.' 'PRO X670E-P WIFI (MS-7E12)' $catalog) -or -not (Get-BoardMatch 'Micro-Star International Co., Ltd.' 'PRO X670E-P WIFI (MS-7E12)' $catalog).empty)

$newest = @(Select-NewestDrivers @('DRV_Bluetooth_MTK_MT7925_27_TP_W11_64_V110410492_20250107B','DRV_Bluetooth_MTK_MT7925_27_TP_W11_64_V111470610_20260706R.zip'))
Check 'newest bluetooth wins' (($newest.Count -eq 1) -and ($newest[0] -match '20260706'))

$newest = @(Select-NewestDrivers @('DRV_VGA_AMD_AM5_TP_TSD_W11_64_V20261012_20261102R.zip','DRV_VGA_AMD_AM5_TP_TSD_W11_64_V320110242_20240806B'))
Check 'newest VGA wins' (($newest.Count -eq 1) -and ($newest[0] -match '20261102'))

$newest = @(Select-NewestDrivers @('mb_driver_612_realtekdch_6.0.9927.1','mb_driver_612_realtekdch_6.0.9927.1.exe'))
Check 'folder preferred over same-named exe' (($newest.Count -eq 1) -and ($newest[0] -notmatch '\.exe$'))

$newest = @(Select-NewestDrivers @('mb_bios_b650_f4','GCC_24.02.07.01','MSI-Center.zip','DRV_LAN_Realtek_8125_x'))
Check 'BIOS and utilities skipped' (($newest.Count -eq 1) -and ($newest[0] -match 'LAN'))

$newest = @(Select-NewestDrivers @('DRV_WiFi_MTK_MT7925_27_TP_W11_64_V5706054_20260706R.zip','DRV_Bluetooth_MTK_MT7925_27_TP_W11_64_V111470610_20260706R.zip'))
Check 'different drivers both kept' ($newest.Count -eq 2)

# Customer details on the build sheet are shown as text, never run as HTML or script
$newest = @(Select-NewestDrivers @('mb_driver_2686_qualcomm_3.1.0.1571','mb_driver_2687_qualcomm_3.1.0.1571'))
Check 'different Gigabyte IDs both kept' ($newest.Count -eq 2)


# Setup window helpers
foreach ($testCase in @(@('F5-6000J3038F16G', 6000), @('KF560C30-16', 6000), @('CMK32GX5M2B6000C36', 6000), @('CMH32GX5M2E6000C36', 6000),
                 @('CP16G60C36U5B.M8D1', 6000), @('FF3D532G6400HC32A01', 6400), @('F4-3600C16-16GTZNC', 3600), @('M425R1GB4BB0-CQKOD', 0))) {
    Check "RAM rated $($testCase[0]) = $($testCase[1])" ((Get-RamRatedSpeed $testCase[0]) -eq $testCase[1])
}

Check 'RAM below rating warns' ((Get-RamWarning @(@{ part = 'F5-6000J3038F16G'; configured = 4800; type = 34 })) -match 'EXPO')
Check 'RAM at rating is quiet' ($null -eq (Get-RamWarning @(@{ part = 'F5-6000J3038F16G'; configured = 6000; type = 34 })))
Check 'unknown DDR5 at 4800 warns' ((Get-RamWarning @(@{ part = 'M425R1GB4BB0-CQKOD'; configured = 4800; type = 34 })) -match 'default')
Check 'unknown DDR5 at 5600 is quiet' ($null -eq (Get-RamWarning @(@{ part = 'M425R1GB4BB0-CQKOD'; configured = 5600; type = 34 })))
Check 'ASUS BIOS older warns' ((Get-BiosWarning '1663' 'ASUS' @('ROG-STRIX-Z790-F-GAMING-WIFI-ASUS-2801', 'DRV_LAN_Intel_I226_TP_W11_64_V21510_20260330R')) -match '2801')
Check 'ASUS BIOS current is quiet' ($null -eq (Get-BiosWarning '2801' 'ASUS' @('ROG-STRIX-Z790-F-GAMING-WIFI-ASUS-2801')))
Check 'ASUS BIOS newer than folder is quiet' ($null -eq (Get-BiosWarning '3001' 'ASUS' @('ROG-STRIX-Z790-F-GAMING-WIFI-ASUS-2801')))
Check 'Gigabyte BIOS older warns' ((Get-BiosWarning 'F20' 'GIGABYTE' @('mb_bios_z690-aorus-master_8aadl003_f27')) -match 'f27')
Check 'Gigabyte letter suffix newer' ((Get-BiosWarning 'F20' 'GIGABYTE' @('mb_bios_x670-aorus-elite-ax_8arpl005_f20a')) -match 'f20a')
Check 'Gigabyte F27 current is quiet' ($null -eq (Get-BiosWarning 'F27' 'GIGABYTE' @('mb_bios_z690-aorus-master_8aadl003_f27')))
Check 'Gigabyte odd version skipped' ($null -eq (Get-BiosWarning 'FCa' 'GIGABYTE' @('mb_bios_b450m-ds3h-wifi_8a16bg0w_fcb')))
Check 'MSI BIOS older warns' ((Get-BiosWarning '1.G0' 'MSI' @('7E12v1G2')) -match '7E12v1G2')
Check 'MSI BIOS current is quiet' ($null -eq (Get-BiosWarning '1.G2' 'MSI' @('7E12v1G2')))
Check 'MSI H8 vs H.70 warns' ((Get-BiosWarning 'H.70' 'MSI' @('7D91vH8')) -match 'H8')
Check 'drivers are not BIOS' ($null -eq (Get-BiosWarning '0001' 'ASUS' @('DRV_Audio_RTK_USB_SZ_W11_64_V6402422_20251110R')))

$rules = Get-Content "$pc/config/rgb-detect.json" -Raw | ConvertFrom-Json
$why = Get-RgbReasons @('USB\VID_1B1C&PID_1B8B\1') 'ASUS' @('CMH32GX5M2E6000C36') $rules

Check 'RGB: Corsair USB and RAM both explain iCUE' ($why['icue'] -match 'USB' -and $why['icue'] -match 'RAM')
Check 'RGB: ASUS board suggests Armoury Crate' ($why['armoury'] -eq 'ASUS motherboard')
Check 'RGB: a USB reason names the device that matched' ($why['icue'] -match '\(VID_1B1C&PID_1B8B\)')
Check 'RGB: non-RGB Corsair RAM not suggested' (-not (Get-RgbSuggestions @() '' @('CMK32GX5M2B6000C36') $rules))
Check 'RGB: G.Skill RAM suggests Trident Z' ((Get-RgbSuggestions @() '' @('F5-6000J3038F16G') $rules) -contains 'gskill')

$bb = Get-BoardBest 'ASUSTeK COMPUTER INC.' 'ROG STRIX Z790-F GAMING WIFI II' $catalog

Check "board score reported ($([math]::Round($bb.score * 100))%)" ($bb.score -ge 0.6 -and $bb.board.name -eq 'ROG STRIX Z790-F GAMING WIFI II')

# Board list read from the folders on the drive

# A fake USB drive with a Library: a board with drivers loose and zipped, a maker setup doesn't know, an empty folder that has vendor downloads, and things that are not boards.
$fakeUsbRoot = Join-Path ([IO.Path]::GetTempPath()) ("board-catalog-tests-" + [guid]::NewGuid().ToString('N'))
$fakeMotherboards = Join-Path (Get-LibraryFolder $fakeUsbRoot) 'Motherboards'
$asusBoardFolder = Join-Path (Join-Path $fakeMotherboards 'Asus') 'ROG STRIX X870E-E GAMING WIFI'
$zipSourceFolder = Join-Path $fakeUsbRoot 'zip-source'

foreach ($folderToCreate in @((Join-Path $asusBoardFolder 'DRV_Audio'), (Join-Path (Join-Path $fakeMotherboards 'Biostar') 'B650MT'), (Join-Path (Join-Path $fakeMotherboards 'Gigabyte') 'X870E AORUS MASTER'), (Join-Path (Join-Path $fakeMotherboards 'MSI') '.hidden'), (Join-Path (Join-Path $fakeMotherboards '.Trashes') 'Old'), (Join-Path (Join-Path (Join-Path (Join-Path (Join-Path $fakeUsbRoot 'Installers') 'Boards') 'Motherboards') 'Gigabyte') 'X870E AORUS MASTER'), $zipSourceFolder)) {
    [void][IO.Directory]::CreateDirectory($folderToCreate)
}

Set-Content -LiteralPath (Join-Path (Join-Path $asusBoardFolder 'DRV_Audio') 'audio.inf') -Value 'driver'
Set-Content -LiteralPath (Join-Path $asusBoardFolder '._DRV_LAN.zip') -Value 'macOS metadata'
Set-Content -LiteralPath (Join-Path (Join-Path (Join-Path $fakeMotherboards 'Biostar') 'B650MT') 'DRV_LAN.zip') -Value 'not really a zip'
Set-Content -LiteralPath (Join-Path (Join-Path $fakeMotherboards 'MSI') 'notes.txt') -Value 'a loose file, not a board'
Set-Content -LiteralPath (Join-Path (Join-Path (Join-Path (Join-Path (Join-Path (Join-Path $fakeUsbRoot 'Installers') 'Boards') 'Motherboards') 'Gigabyte') 'X870E AORUS MASTER') 'mb_driver_lan.exe') -Value 'vendor download'

# A real zip holding two drivers and a readme, so the driver count reads inside zips.
Set-Content -LiteralPath (Join-Path $zipSourceFolder 'lan.inf') -Value 'driver'
Set-Content -LiteralPath (Join-Path $zipSourceFolder 'wifi.INF') -Value 'driver'
Set-Content -LiteralPath (Join-Path $zipSourceFolder 'readme.txt') -Value 'readme'
Add-Type -AssemblyName System.IO.Compression.FileSystem
[IO.Compression.ZipFile]::CreateFromDirectory($zipSourceFolder, (Join-Path $asusBoardFolder 'DRV_LAN.zip'))

try {

    $folderCatalog = @(Get-BoardCatalog $fakeUsbRoot)
    $asusBoard = $folderCatalog | Where-Object { $_.name -eq 'ROG STRIX X870E-E GAMING WIFI' }
    $biostarBoard = $folderCatalog | Where-Object { $_.name -eq 'B650MT' }
    $gigabyteBoard = $folderCatalog | Where-Object { $_.name -eq 'X870E AORUS MASTER' }

    Check 'drive boards: one per board folder, nothing else' ($folderCatalog.Count -eq 3)
    Check 'drive boards: folder path as setup uses it' ($asusBoard.folder -eq 'Motherboards/Asus/ROG STRIX X870E-E GAMING WIFI')
    Check 'drive boards: known maker folder gets the PC vendor name' ($asusBoard.vendor -eq 'ASUS' -and $gigabyteBoard.vendor -eq 'GIGABYTE')
    Check 'drive boards: any other maker folder works' ($biostarBoard.vendor -eq 'BIOSTAR')
    Check 'drive boards: macOS metadata files are not counted' ($asusBoard.itemCount -eq 2)
    Check 'drive boards: vendor downloads fill an empty folder' (-not $gigabyteBoard.empty -and $gigabyteBoard.extraItems -eq 1)
    Check 'drive boards: PC matched to a folder on the drive' ((Get-BoardMatch 'ASUSTeK COMPUTER INC.' 'ROG STRIX X870E-E GAMING WIFI' $folderCatalog).folder -eq $asusBoard.folder)
    Check 'drive boards: unknown maker matched by name' ((Get-BoardMatch 'BIOSTAR Group' 'B650MT' $folderCatalog).name -eq 'B650MT')

    $asusMeasurement = Measure-BoardFolder @($asusBoardFolder, (Join-Path $fakeUsbRoot 'missing'))
    Check 'drive boards: drivers counted loose and inside zips' ($asusMeasurement.infCount -eq 3)
    Check 'drive boards: unreadable zip counts no drivers' ((Measure-BoardFolder @((Join-Path (Join-Path $fakeMotherboards 'Biostar') 'B650MT'))).infCount -eq 0)

    # Removing a folder from the drive removes the board, with nothing to rebuild.
    Remove-Item -LiteralPath (Join-Path $fakeMotherboards 'Biostar') -Recurse -Force
    Check 'drive boards: deleted folder is gone from the list' (@(Get-BoardCatalog $fakeUsbRoot).Count -eq 2)

    Check 'drive boards: drive without a Library gives no boards' (@(Get-BoardCatalog (Join-Path $fakeUsbRoot 'missing')).Count -eq 0)
}
finally {
    Remove-Item -LiteralPath $fakeUsbRoot -Recurse -Force -ErrorAction SilentlyContinue
}

$kre = '^[A-Z0-9]{5}(-[A-Z0-9]{5}){4}$'

Check 'key format accepts a real-shaped key' ('ABCDE-12345-FGHIJ-67890-KLMNO' -match $kre)
Check 'key format rejects short key' (-not ('ABCDE-12345-FGHIJ' -match $kre))

. "$pc/lib/Tweaks.ps1"
foreach ($testCase in @(@('JORDAN-DESKTOP', $true), @('-DESKTOP', $false), @('DESKTOP', $false), @('12345', $false), @('BAD NAME', $false), @('O''BRIEN-DESKTOP', $false), @('CHRISTOPHER-DESKTOP', $true))) {
    Check "PC name '$($testCase[0])' usable = $($testCase[1])" (($null -eq (Test-ComputerName $testCase[0])) -eq $testCase[1])
}

Check 'RAM check works on module objects' ((Get-RamWarning @([pscustomobject]@{ part = 'F5-6000J3038F16G'; configured = 4800; type = 34 })) -match '4800 MT/s')

. "$pc/lib/Build.ps1"
$okLog = "Running BKT:  Passed  Test Speed: 2.6`nRunning FFTv4:  Passed`nRunning VT3:  Passed"
$steady = @(1..60 | ForEach-Object { 118 + ($_ % 3) })

$result = Test-StressResult -Perf $steady -Temps @(60, 72, 74) -LogText $okLog -WheaCount 0
Check 'stress: clean run passes' ($result.passed)

$result = Test-StressResult -Perf $steady -Temps @() -LogText "Running BKT:  Passed`nRunning FFTv4:  Failed  (Error: Coefficient is too large)" -WheaCount 0
Check 'stress: y-cruncher error fails' (-not $result.passed -and ($result.lines -match 'reported an error'))

$result = Test-StressResult -Perf $steady -Temps @() -LogText $okLog -WheaCount 2
Check 'stress: WHEA errors fail' (-not $result.passed -and ($result.lines -match 'WHEA'))

# A real y-cruncher log (a real build, all 8 tests passed): its settings menu says "Stop on Error: Enabled", which once failed the test.
$real = Get-Content -LiteralPath (Join-Path $root 'tests/ycruncher-stress-real.txt') -Raw

$result = Test-StressResult -Perf $steady -Temps @() -LogText $real -WheaCount 0
Check 'stress: real y-cruncher log with all tests passed passes' ($result.passed -and ($result.lines -match '8 test\(s\) passed'))

$result = Test-StressResult -Perf $steady -Temps @() -LogText ($real + "`nRunning N63: Failed  (Error: Coefficient is too large)") -WheaCount 0
Check 'stress: real log with a failed test fails' (-not $result.passed)

$throttle = @(1..30 | ForEach-Object { 120 }) + @(1..30 | ForEach-Object { 85 })
$result = Test-StressResult -Perf $throttle -Temps @() -LogText $okLog -WheaCount 0
Check 'stress: clock drop fails as throttling' (-not $result.passed -and ($result.lines -match 'throttling'))

# BKT and BBP drive a CPU to its 95 C+ limit, where it lowers its clocks: the worst case, warned about but not failed.
$result = Test-StressResult -Perf $throttle -Temps @() -LogText $okLog -WheaCount 0 -CpuTemps @(70, 88, 97)
Check 'stress: clock drop at the CPU temperature limit warns but passes' ($result.passed -and ($result.lines -match '^WARNING CPU clocks') -and -not ($result.lines -match '^FAIL'))

$result = Test-StressResult -Perf $throttle -Temps @() -LogText $okLog -WheaCount 0 -CpuTemps @(70, 80)
Check 'stress: clock drop below the temperature limit still fails' (-not $result.passed -and ($result.lines -match 'throttling'))

$result = Test-StressResult -Perf $throttle -Temps @() -LogText "Running BKT:  Failed  (Error: Coefficient is too large)" -WheaCount 0 -CpuTemps @(97)
Check 'stress: an error at the temperature limit still fails' (-not $result.passed)

$result = Test-StressResult -Perf $steady -Temps @() -LogText '' -WheaCount 0
Check 'stress: no output fails' (-not $result.passed)

$result = Test-StressResult -Perf $steady -Temps @(96) -LogText $okLog -WheaCount 0
Check 'stress: high ACPI temp warns but passes' ($result.passed -and ($result.lines -match 'WARNING'))

Check 'stress: error-detection text is not an error' ((Test-StressResult -Perf $steady -Temps @() -LogText ($okLog + "`nError-Detection: Enabled") -WheaCount 0).passed)
Check 'csv: plain field' ((ConvertTo-CsvField 'Jordan') -eq 'Jordan')
Check 'csv: formula text is neutralized' ((ConvertTo-CsvField '=HYPERLINK("x")') -eq '"''=HYPERLINK(""x"")"' -and (ConvertTo-CsvField '@SUM(A1)') -eq "'@SUM(A1)")
Check 'csv: plain numbers stay numbers' ((ConvertTo-CsvField '-3') -eq '-3' -and (ConvertTo-CsvField '24.52') -eq '24.52')
Check 'csv: comma and quote escaped' ((ConvertTo-CsvField 'Smith, "JJ"') -eq '"Smith, ""JJ"""')

$sum = [pscustomobject]@{ customer = '<Jordan>'; orderNo = '1042'; pcName = 'JORDAN-PC'; date = '2026-11-08'; version = 'v1.0'; cpu = 'AMD Ryzen 7 9800X3D'; board = 'ASUS ROG STRIX B650-A'; gpu = 'NVIDIA GeForce RTX 5080'; ram = '32 GB'; storage = 'Samsung 990 PRO (2000 GB)'; windows = 'Windows 11 Home'; activation = 'activated' }
$html = Get-HandoffHtml -Summary $sum -Stress ([pscustomobject]@{ ran = $true; passed = $true; minutes = 10; benchSeconds = 24.5; benchSize = '1b' }) -Mark $null -Serials @([pscustomobject]@{ item = 'GPU'; serial = '123' }) -Oem ([pscustomobject]@{ supportPhone = '555'; supportUrl = '' }) -LogoDataUri 'data:,' -QrScript ''

Check 'sheet: customer name is HTML-escaped' ($html -match '&lt;Jordan&gt;' -and $html -notmatch '<Jordan>')
Check 'sheet: shows stress result and order' ($html -match 'Passed</span> <span class="dim">\(10 minutes\)' -and $html -match 'Order 1042')
Check 'sheet: no QR without a support URL' ($html -notmatch 'id=qr')
Check 'drive: size added in decimal TB when missing' ((Format-DriveName 'WD Blue SN580' 1000204886016) -eq 'WD Blue SN580 (1 TB)' -and (Format-DriveName 'Samsung SSD 990 PRO 2TB' 2000398934016) -eq 'Samsung SSD 990 PRO 2TB' -and (Format-DriveName 'Crucial P3' 500107862016) -eq 'Crucial P3 (500 GB)')

Check 'sheet: maker names tidied for customers' ((ConvertTo-FriendlyName 'ASUSTeK COMPUTER INC. ROG STRIX B650-A GAMING WIFI') -eq 'ASUS ROG STRIX B650-A GAMING WIFI' -and (ConvertTo-FriendlyName 'Microsoft Windows 11 Home') -eq 'Windows 11 Home' -and (ConvertTo-FriendlyName 'Intel(R) Core(TM) Ultra 7 265K') -eq 'Intel Core Ultra 7 265K')
$bench = [pscustomobject]@{ cinebench = [pscustomobject]@{ score = 2346 }; disk = [pscustomobject]@{ read = 7120; write = 6480 }; gpu = [pscustomobject]@{ ran = $true; passed = $true; minutes = 5; gpuMaxC = 71 } }
$html = Get-HandoffHtml -Summary $sum -Stress ([pscustomobject]@{ ran = $true; passed = $true; minutes = 10; cpuMaxC = 82 }) -Bench $bench -Mark $null -Serials @() -Oem ([pscustomobject]@{}) -LogoDataUri 'data:,' -QrScript ''
Check 'sheet: shows GPU test, temps, Cinebench and SSD speed' ($html -match 'Graphics card stress test' -and $html -match 'CPU 82&deg;C, GPU 71&deg;C' -and $html -match '>2346<' -and $html -match '7,120 / 6,480 MB/s')

# 3DMark result files are zips; Arielle.xml inside keeps each value as <result><name>..</name><value>..</value></result>.
$markFolder = Join-Path ([IO.Path]::GetTempPath()) ('3dmark-tests-' + [guid]::NewGuid().ToString('N'))
$markZipSource = Join-Path $markFolder 'src'
[void](New-Item -ItemType Directory -Path $markZipSource -Force)
Set-Content -LiteralPath (Join-Path $markZipSource 'Arielle.xml') -Value "<benchmark><results><result><name>DandiaTestPass</name><value>1</value></result><result><name>DandiaFpsStability</name><description/><value>98.7</value></result><result><name>SteelNomadPerformanceGraphicsScore</name>`n  <value>8123.4</value></result></results></benchmark>"
Add-Type -AssemblyName System.IO.Compression.FileSystem
[IO.Compression.ZipFile]::CreateFromDirectory($markZipSource, (Join-Path $markFolder 'SteelNomad.3dmark-result'))
$markRead = Get-3DMarkResult -Folder $markFolder
Check '3dmark: name/value results give score and stability' ($markRead.score -eq '8123' -and $markRead.stability -eq '98.7%' -and $markRead.scoreName -eq 'SteelNomadPerformanceGraphicsScore')
Remove-Item -LiteralPath $markFolder -Recurse -Force

. "$pc/lib/Bench.ps1"
$ds = "Total IO`nthread |       bytes     |     I/Os     |    MiB/s   |  I/O per s |  file`n-----`n     0 |      5368709120 |         5120 |     511.95 |     511.95 | C:\x.dat (2GiB)`n-----`ntotal:       21474836480 |        20480 |    2047.80 |    2047.80`n`nRead IO`ntotal:       21474836480 |        20480 |    2047.80 |    2047.80"

Check 'diskspd: MiB/s converted to MB/s' ((Get-DiskSpdMBps $ds) -eq 2147)
Check 'diskspd: no total gives null' ($null -eq (Get-DiskSpdMBps 'error: could not open file'))
Check 'cinebench: CB line parsed' ((Get-CinebenchScore "Running...`nCB 2345.67 (0.00)`nDone") -eq 2346)
Check 'cinebench: no score gives null' ($null -eq (Get-CinebenchScore 'Rendering failed'))
Check 'rebar: 256 MiB BAR1 read' ((Get-Bar1MiB "    BAR1 Memory Usage`n        Total                             : 256 MiB`n        Used : 2 MiB") -eq 256)
Check 'rebar: RTX 30/40/50 and RTX PRO cards can use it' ((Test-RebarCapable 'NVIDIA GeForce RTX 3060') -and (Test-RebarCapable 'NVIDIA GeForce RTX 5080') -and (Test-RebarCapable 'NVIDIA RTX PRO 6000 Blackwell'))
Check 'rebar: GTX 16 and RTX 20 cards are not flagged' (-not (Test-RebarCapable 'NVIDIA GeForce GTX 1660 SUPER') -and -not (Test-RebarCapable 'NVIDIA GeForce RTX 2070'))
Check 'rebar: 16 GiB BAR1 read' ((Get-Bar1MiB "    BAR1 Memory Usage`r`n        Total                             : 16384 MiB") -eq 16384)

$igpuOn = @([pscustomobject]@{ Name = 'NVIDIA GeForce RTX 5080'; PNPDeviceID = 'PCI\VEN_10DE&DEV_2C02'; CurrentHorizontalResolution = $null }, [pscustomobject]@{ Name = 'AMD Radeon(TM) Graphics'; PNPDeviceID = 'PCI\VEN_1002&DEV_13C0'; CurrentHorizontalResolution = 2560 })
Check 'display: monitor on motherboard warned' ((Get-DisplayWarning $igpuOn) -match 'plugged into the motherboard')

$cardOn = @([pscustomobject]@{ Name = 'NVIDIA GeForce RTX 5080'; PNPDeviceID = 'PCI\VEN_10DE&DEV_2C02'; CurrentHorizontalResolution = 2560 }, [pscustomobject]@{ Name = 'AMD Radeon(TM) Graphics'; PNPDeviceID = 'PCI\VEN_1002&DEV_13C0'; CurrentHorizontalResolution = $null })
Check 'display: monitor on graphics card is fine' ($null -eq (Get-DisplayWarning $cardOn))

Check 'display: no graphics card, no warning' ($null -eq (Get-DisplayWarning @($igpuOn[1])))

$gpuResult = Test-GpuStressResult -RanSeconds 300 -ExpectedSeconds 300 -Tdr 0 -Whea 0 -GpuTemps @(60, 71) -HotTemps @(80, 86)
Check 'gpu: full clean run passes' ($gpuResult.passed -and ($gpuResult.lines -match '71 C, hot spot 86 C'))
Check 'gpu: early stop fails' (-not (Test-GpuStressResult -RanSeconds 90 -ExpectedSeconds 300 -Tdr 0 -Whea 0).passed)
Check 'gpu: driver reset fails' (-not (Test-GpuStressResult -RanSeconds 300 -ExpectedSeconds 300 -Tdr 1 -Whea 0).passed)
Check 'gpu: hot card warns but passes' ((Test-GpuStressResult -RanSeconds 300 -ExpectedSeconds 300 -Tdr 0 -Whea 0 -GpuTemps @(88)) | ForEach-Object { $_.passed -and ($_.lines -match 'WARNING') })

$result = Test-StressResult -Perf $steady -Temps @(60) -LogText $okLog -WheaCount 0 -CpuTemps @(70, 96)
Check 'stress: real CPU temp preferred and warns at limit' ($result.passed -and ($result.lines -match 'Highest CPU temperature: 96 C - WARNING') -and -not ($result.lines -match 'ACPI'))

$driveResult = Test-DriveHealth -Name 'Samsung SSD 990 PRO 2TB' -Health 'Healthy' -WearPct 0 -PowerOnHours 6 -ReadErrors 0 -WriteErrors 0 -TempC 41 -CurGen 4 -MaxGen 4 -CurWidth 4 -MaxWidth 4

Check 'drive: new healthy drive is good' ($driveResult.ok -and $driveResult.line -eq 'Samsung SSD 990 PRO 2TB: good (0% worn, 6 h, 41 C, PCIe Gen4 x4)')
Check 'drive: 0 C means not reported' ((Test-DriveHealth -Name 'X' -Health 'Healthy' -WearPct 0 -PowerOnHours 3 -TempC 0).line -eq 'X: good (0% worn, 3 h)')
Check 'drive: used drive flagged by wear and hours' ((Test-DriveHealth -Name 'X' -Health 'Healthy' -WearPct 12 -PowerOnHours 5400).problems.Count -eq 2)
Check 'drive: uncorrected errors flagged' (-not (Test-DriveHealth -Name 'X' -Health 'Healthy' -ReadErrors 3 -WriteErrors 0).ok)
Check 'drive: unhealthy status flagged' (-not (Test-DriveHealth -Name 'X' -Health 'Warning').ok)
Check 'drive: narrower link is a problem' (-not (Test-DriveHealth -Name 'X' -Health 'Healthy' -CurGen 4 -MaxGen 4 -CurWidth 2 -MaxWidth 4).ok)

$slow = Test-DriveHealth -Name 'X' -Health 'Healthy' -CurGen 3 -MaxGen 5 -CurWidth 4 -MaxWidth 4
Check 'drive: slower link generation is only a note' ($slow.ok -and ($slow.notes -match 'Gen3'))

$gz = '<?xml version="1.0"?><gpuz_dump><card><cardname>NVIDIA GeForce RTX 5080</cardname><subvendor>ASUS</subvendor><biosversion>98.03.2B.00.4C</biosversion><businterface>PCIe x16 5.0 @ x16 1.1</businterface><memsize>16384</memsize><memtype>GDDR7 (Samsung)</memtype><resizablebar>Enabled</resizablebar></card></gpuz_dump>'
$gf = Get-GpuzFindings (Get-GpuzFields $gz)

Check 'tool drivers: GPU-Z and WinRing0 leftovers matched' ((Test-ToolDriver 'GPU-Z-v2' 'C:\Users\x\AppData\Local\Temp\GPU-Z-v2.sys') -and (Test-ToolDriver 'WinRing0_1_2_0' 'C:\Tools\WinRing0x64.sys') -and (Test-ToolDriver 'svc' 'C:\Temp\gpuz.sys'))
Check 'tool drivers: real device drivers never matched' (-not (Test-ToolDriver 'nvlddmkm' 'C:\Windows\System32\DriverStore\FileRepository\nv.inf_amd64\nvlddmkm.sys') -and -not (Test-ToolDriver 'stornvme' 'C:\Windows\System32\drivers\stornvme.sys') -and -not (Test-ToolDriver 'gpuz' 'C:\Windows\System32\DriverStore\x\gpuz.sys'))
Check 'gpu-z: fields read from the dump' ($gf.line -eq 'Graphics card (GPU-Z): NVIDIA GeForce RTX 5080, made by ASUS, 16384 MB GDDR7 (Samsung), BIOS 98.03.2B.00.4C, PCIe x16 5.0 @ x16 1.1, Resizable BAR Enabled' -and -not $gf.problems.Count)
Check 'gpu-z: Resizable BAR disabled is a problem' ((Get-GpuzFindings (Get-GpuzFields ($gz -replace 'Enabled', 'Disabled'))).problems -match 'Resizable BAR')
Check 'gpu-z: fake card is a problem' ((Get-GpuzFindings (Get-GpuzFields ($gz -replace 'NVIDIA GeForce RTX 5080', '[FAKE] NVIDIA GeForce RTX 4090'))).problems -match 'FAKE')
Check 'gpu-z: bad XML gives an empty report, not an error' ((Get-GpuzFindings (Get-GpuzFields 'not xml')).line -eq 'Graphics card (GPU-Z): unknown')
Check 'rgb: HyperX and Elgato suggested' ((@(Get-RgbSuggestions @('USB\VID_0951&PID_16C4', 'USB\VID_0FD9&PID_0080') '' @() (Get-Content "$pc/config/rgb-detect.json" -Raw | ConvertFrom-Json)) -join ',') -eq 'ngenuity,streamdeck,camerahub')

# Config consistency: every app can be installed somehow, rules point at real apps and defaults only on optional apps.
$appsCfg = Get-Content "$pc/config/apps.json" -Raw | ConvertFrom-Json
$appIds = @($appsCfg | ForEach-Object { $_.id })

Check 'apps: ids are unique' ($appIds.Count -eq @($appIds | Select-Object -Unique).Count)
Check 'apps: each has a winget id, USB file, URL, board file or portable copy' (-not @($appsCfg | Where-Object { -not ($_.winget -or $_.usb -or $_.url -or $_.boardFile -or $_.portable) }).Count)

$rgbRules = Get-Content "$pc/config/rgb-detect.json" -Raw | ConvertFrom-Json

Check 'rgb rules: every rule names a real app' (-not @(@($rgbRules.usb) + @($rgbRules.board) + @($rgbRules.ram) | Where-Object { $appIds -notcontains $_.app }).Count)
Check 'rgb: Logitech, Razer and ASRock suggested' ((@(Get-RgbSuggestions @('USB\VID_046D&PID_C547', 'USB\VID_1532&PID_0099') 'ASROCK' @() $rgbRules) -join ',') -eq 'ghub,synapse,polychrome')
Check 'apps: off-by-default only on optional groups' (-not @($appsCfg | Where-Object { $_.default -eq $false -and $_.group -notin 'gaming', 'utility' }).Count)

# Branding: colours from branding.json replace the default palette in one pass. Bad values are ignored.
. "$pc/lib/Common.ps1"
$pal = Get-Palette ([pscustomobject]@{ colors = [pscustomobject]@{ background = '#112233'; accent1 = '#abcdef'; text = 'red"><x'; surface = '#0E1016' } })

Check 'palette: valid colours applied, others default' ($pal.background -eq '#112233' -and $pal.accent1 -eq '#ABCDEF' -and $pal.text -eq '#E7EAF1')
Check 'palette: one-pass swap (no chain reactions)' ((Convert-Palette '<a c="#0E1016"/><b c="#161A23"/>' $pal) -eq '<a c="#112233"/><b c="#0E1016"/>')
Check 'palette: default branding changes nothing' ((Convert-Palette 'x #3B82F6 y' (Get-Palette $null)) -eq 'x #3B82F6 y')
Check 'contrast: black on white is 21, a colour on itself is 1' ([math]::Round((Get-ColorContrast '#000000' '#FFFFFF'), 2) -eq 21 -and (Get-ColorContrast '#3B82F6' '#3B82F6') -eq 1)
Check 'contrast: the default accents keep white text' ((Get-AccentTextColor (Get-Palette $null)) -eq '#FFFFFF')
Check 'contrast: light accents get dark text' ((Get-AccentTextColor @{ accent1 = '#FFFF99'; accent2 = '#FFFFFF'; accent3 = '#F59E0B' }) -eq '#0E1016')
Check 'contrast: dark accents get white text' ((Get-AccentTextColor @{ accent1 = '#000000'; accent2 = '#101010'; accent3 = '#202020' }) -eq '#FFFFFF')
$themeXml = [xml][regex]::Match([IO.File]::ReadAllText("$pc/lib/Gui.ps1"), "(?s)\`$script:Style = @'(.+?)'@").Groups[1].Value.Trim()
Check 'contrast: the theme is valid XML with one text colour to fill in' ([regex]::Matches($themeXml.OuterXml, 'BRAND_TEXT_COLOR').Count -eq 1)
Check 'colorref: #0E1016 -> 0x0016100E' ((ConvertTo-ColorRef '#0E1016') -eq 0x0016100E)
Check 'branding: shipped file parses and has no company set' (((Get-Content "$pc/config/branding.json" -Raw | ConvertFrom-Json).company) -eq '')

# Windows PowerShell 5.1 hands a JSON array over as one object; Expand-JsonArray must unroll exactly one level.
. "$pc/lib/Common.ps1"
$asIn51 = , @([pscustomobject]@{ id = 'a' }, [pscustomobject]@{ id = 'b' }, [pscustomobject]@{ id = 'c' })
Check 'json: a 5.1-style single array object is unrolled into its items' (@(Expand-JsonArray $asIn51[0]).Count -eq 3 -and @(Expand-JsonArray $asIn51[0])[1].id -eq 'b')

$tweaks = @(@('HKCU:\A', 'x', 1), @('HKCU:\B', 'y', 0))
$out = @(Expand-JsonArray $tweaks)

Check 'json: nested arrays (tweak rows) stay intact' ($out.Count -eq 2 -and $out[0].Count -eq 3 -and $out[1][1] -eq 'y')
Check 'json: an object passes through unchanged' ((Expand-JsonArray ([pscustomobject]@{ k = 1 })).k -eq 1)

$script:Bin = Join-Path $root 'payload/PCSetup'

Check 'json: apps.json reads as one item per app' (@(Read-Config 'apps.json').Count -gt 20 -and @(Read-Config 'apps.json')[0].id)
Check 'json: user-tweaks rows read as 3-item arrays' (@(Read-Config 'user-tweaks.json')[0].Count -eq 3)

# Installers dropped into Library/Apps/Extra on the drive

. "$pc/lib/Apps.ps1"

# A fake USB drive with an .msi, an .exe, a second file with the same name but another type, and files that are not installers.
$fakeAppsUsbRoot = Join-Path ([IO.Path]::GetTempPath()) ("extra-apps-tests-" + [guid]::NewGuid().ToString('N'))
$extraInstallersFolder = Join-Path (Join-Path (Get-LibraryFolder $fakeAppsUsbRoot) 'Apps') 'Extra'
[void][IO.Directory]::CreateDirectory($extraInstallersFolder)

foreach ($extraFileName in @('Shop Tool 2.1.msi', 'setup.exe', 'setup.msi', '._setup.exe', 'readme.txt')) {
    Set-Content -LiteralPath (Join-Path $extraInstallersFolder $extraFileName) -Value 'pretend installer'
}

try {

    $extraApps = @(Get-ExtraInstallerApps $fakeAppsUsbRoot)
    $shopToolApp = $extraApps | Where-Object { $_.name -eq 'Shop Tool 2.1' }
    $setupExeApp = $extraApps | Where-Object { $_.id -eq 'extra-setup-exe' }

    Check 'extra apps: one per .msi and .exe, nothing else' ($extraApps.Count -eq 3)
    Check 'extra apps: same name, different type stay apart' (@($extraApps.id | Select-Object -Unique).Count -eq 3)
    Check 'extra apps: .msi installs silently' ($shopToolApp.args -eq '/qn /norestart' -and -not $shopToolApp.interactive)
    Check 'extra apps: .exe goes on the checklist' ($setupExeApp.interactive -and -not $setupExeApp.args)
    Check 'extra apps: listed under Optional, unticked' (-not @($extraApps | Where-Object { $_.group -ne 'utility' -or $_.default -ne $false }).Count)
    Check 'extra apps: the installer is found on the drive' ([bool](Resolve-UsbFile $fakeAppsUsbRoot $shopToolApp.usb))
    $installAttempts = { [void](Install-App -App ([pscustomobject]@{ id = 'nowhere'; name = 'Nowhere'; winget = 'No.Where' }) -UsbRoot $fakeAppsUsbRoot -HasWinget $false); $script:InstallAttempts -join ' ' }
    Check 'errors: a failed app says what was tried' ((& $installAttempts) -match 'No installer on the setup drive.*could not be downloaded')
    Check 'extra apps: an .exe is handed to the technician' ((Install-App -App $setupExeApp -UsbRoot $fakeAppsUsbRoot -HasWinget $false) -eq 'manual')
    Check 'extra apps: ids never clash with apps.json' (-not @($extraApps | Where-Object { $appIds -contains $_.id }).Count)
    Check 'extra apps: no folder gives no apps' (@(Get-ExtraInstallerApps (Join-Path $fakeAppsUsbRoot 'missing')).Count -eq 0 -and @(Get-ExtraInstallerApps '').Count -eq 0)
}
finally {
    Remove-Item -LiteralPath $fakeAppsUsbRoot -Recurse -Force -ErrorAction SilentlyContinue
}

# PackageManagement cmdlets bootstrap NuGet from the internet and hang Windows setup when offline.
$pmHits = @(Get-ChildItem "$pc" -Recurse -Filter *.ps1 | Select-String -Pattern '\b(Get|Find|Install|Uninstall)-Package\b|Install-PackageProvider|Install-Module' | Where-Object { $_.Line -notmatch '^\s*#' })
Check 'setup scripts never call PackageManagement (offline hang)' (-not $pmHits.Count)

# OneDriveSetup /uninstall hangs during Windows setup (stalled it at "Installing 58%").
Check 'windows setup never runs the OneDrive uninstaller' (-not (Select-String -Path "$pc/Specialize.ps1", "$pc/lib/Tweaks.ps1" -Pattern '^[^#]*/uninstall'))

# Windows PowerShell 5.1 ignores -Include/-Exclude together with -LiteralPath (PowerShell 7 does not), which once ran 7-Zip on every driver file, endlessly. Console tools must run hidden, or each run flashes a window.
$liHits = @(Get-ChildItem "$pc" -Recurse -Filter *.ps1 | Select-String -Pattern '-LiteralPath\b.*-(Include|Exclude)\b|-(Include|Exclude)\b.*-LiteralPath\b' | Where-Object { $_.Line -notmatch '^\s*#' })
Check 'no -Include/-Exclude with -LiteralPath (ignored in 5.1)' (-not $liHits.Count)
Check '7-Zip extraction runs without a window' ([bool](Select-String -Path "$pc/lib/Drivers.ps1" -Pattern 'SevenZip.*-Hidden' -Quiet))

# The progress window polls status.json, so every update must carry the stage number, not just the first.
$script:StatusFile = Join-Path ([IO.Path]::GetTempPath()) "pcs-status-$PID.json"
$script:LogDir = [IO.Path]::GetTempPath()
$script:LogFile = Join-Path $script:LogDir "pcs-test-$PID.log"
$script:StatusIndex = $null

Set-Status -Stage 'Installing Windows updates' -Step 'Starting' -Index 10 -Total 17
Set-Status -Stage 'Installing Windows updates' -Step 'Downloading'

$st = Get-Content $script:StatusFile -Raw | ConvertFrom-Json
Check 'status: later updates keep the stage number (10 of 17)' ($st.index -eq 10 -and $st.total -eq 17 -and $st.step -eq 'Downloading')

Remove-Item $script:StatusFile, $script:LogFile -ErrorAction SilentlyContinue

# Errors are written out in full: what failed, why, what to do and the technical details.
try {
    [IO.File]::ReadAllText((Join-Path ([IO.Path]::GetTempPath()) 'no-such-folder/no-such-file.txt'))
}
catch {
    $fullProblem = Format-Problem -What 'App not installed: Test' -Why 'First reason', 'Second reason' -Fix 'Try this' -ErrorRecord $_ -Stage 'Testing'
}

Check 'errors: the first line says what failed' ((Get-ProblemTitle $fullProblem) -eq 'App not installed: Test')
Check 'errors: every reason, the fix, the cause and the place are listed' ($fullProblem -match '(?s)Why:\n  First reason\n  Second reason\n\nWhat to do:\n  Try this\n\nDetails:\n  Error: .*Caused by: .*Where: run-tests.ps1, line \d+.*During: Testing')
Check 'errors: parts with nothing in them are left out' ((Format-Problem -What 'Test') -notmatch 'Why:|What to do:|Error:')
Check 'errors: a Windows key never shows' ((Format-Problem -What 'Test' -Why 'Key ABCDE-12345-FGHIJ-67890-KLMNO refused') -match 'Key \[key\] refused')
Check 'errors: exit codes are explained' ((Format-ErrorCode 1603) -match '^1603 \(Windows Installer' -and (Format-ErrorCode -1978335215) -match '^0x8A150011 \(the download' -and (Format-ErrorCode 4242) -eq '4242')
Check 'errors: an error number inside a message is explained' ((Add-ErrorMeaning 'HRESULT: 0x8024402c') -match 'could not be found' -and (Add-ErrorMeaning 'no number') -eq 'no number')

$failureState = [pscustomobject]@{ failures = @() }

& {
    function Save-State {}
    Add-Failure $failureState 'Test failed' -Why 'A reason'
    Add-Failure $failureState 'Test failed again'
}

Check 'errors: each failure is kept as one entry' ($failureState.failures.Count -eq 2 -and $failureState.failures[0] -match 'A reason')

# Windows Update must never stall setup. A hung pass is abandoned at its limit, a failing update is skipped in later passes, and an error (offline) ends the updates. Stand-in passes replace the real COM pass here.
. "$pc/lib/Tweaks.ps1"
$script:LogDir = [IO.Path]::GetTempPath()
$script:LogFile = Join-Path $script:LogDir "pcs-wu-$PID.log"
$wuFail = New-Object System.Collections.Generic.List[string]
$hang = {
    param($SkipIds)
    Start-Sleep -Seconds 120
    @{ count = 0; results = @() }
}
$t0 = Get-Date

[void](Install-AllUpdates -MaxPasses 3 -PassTimeoutMinutes 0.05 -PollSeconds 1 -PassScript $hang -OnFailure {
    param($message)
    $wuFail.Add($message)
})

Check 'windows update: a hung pass is stopped at its limit' (((Get-Date) - $t0).TotalSeconds -lt 30 -and ($wuFail -join ' ') -match 'stopped after')

$wuFail.Clear()

$oneBad = { param($SkipIds)
    $result = @(@{ id = 'good'; title = 'Good update'; code = 2; hr = '0x00000000' })

    if ($SkipIds -notcontains 'bad') {
        $result += @{ id = 'bad'; title = 'Bad update'; code = 4; hr = '0x80070005' }
    }

    if ($SkipIds -contains 'bad') {
        return @{ count = 0; results = @() }
    }

    @{ count = $result.Count; reboot = $true; results = $result } }
$rb = Install-AllUpdates -MaxPasses 6 -PassTimeoutMinutes 1 -PollSeconds 1 -PassScript $oneBad -OnFailure {
    param($message)
    $wuFail.Add($message)
}

Check 'windows update: a failed update is reported once and skipped after' ($wuFail.Count -eq 1 -and $wuFail[0] -match 'Bad update' -and $rb -eq $true)

$wuFail.Clear()

$offline = {
    param($SkipIds)
    @{ error = 'Exception from HRESULT: 0x8024402C' }
}
[void](Install-AllUpdates -MaxPasses 6 -PassTimeoutMinutes 1 -PollSeconds 1 -PassScript $offline -OnFailure {
    param($message)
    $wuFail.Add($message)
})

Check 'windows update: an error (offline) ends updates with one report' ($wuFail.Count -eq 1 -and $wuFail[0] -match '8024402C')

$wuFail.Clear()

$waitingOnly = {
    param($SkipIds)
    @{ count = 0; results = @(); waiting = 2; reboot = $true }
}

$t0 = Get-Date
$rb = Install-AllUpdates -MaxPasses 6 -PassTimeoutMinutes 1 -PollSeconds 1 -PassScript $waitingOnly -OnFailure {
    param($message)
    $wuFail.Add($message)
}

Check 'windows update: updates waiting on a restart end the pass and ask for the restart' ($rb -eq $true -and $wuFail.Count -eq 0 -and ((Get-Date) - $t0).TotalSeconds -lt 30)
Remove-Item $script:LogFile -ErrorAction SilentlyContinue

# The fallback display driver shows code 10 once the real graphics driver is in, that alone shouldn't hold back the sheet.
. "$pc/lib/Hardware.ps1"

$basic = [pscustomobject]@{ name = 'Microsoft Basic Display Adapter'; code = 10 }
$audio = [pscustomobject]@{ name = 'High Definition Audio Device'; code = 28 }

Check 'devices: basic display adapter ignored next to a working GPU' (@(Select-ProblemDevices -Devices @($basic) -WorkingGpus @('NVIDIA GeForce RTX 5080')).Count -eq 0)
Check 'devices: basic display adapter counts when no real GPU driver works' (@(Select-ProblemDevices -Devices @($basic) -WorkingGpus @('Microsoft Basic Display Adapter')).Count -eq 1)
Check 'devices: other devices still count' ((Select-ProblemDevices -Devices @($basic, $audio) -WorkingGpus @('NVIDIA GeForce RTX 5080')) -eq 'High Definition Audio Device (code 28: it has no driver)')

# Toolbox: the setup panel reads state.json; every button's action exists in the worker; launchers point at real scripts.
$tbState = [pscustomobject]@{ done = @('collect', 'finish'); failures = @(); setupVersion = 'v1.31 (2026-11-10)'
    selection = [pscustomobject]@{ customer = 'Andy'; orderNo = '1042'; notes = '' }
    stress = [pscustomobject]@{ ran = $true; passed = $true; minutes = 10; cpuMaxC = 86 }
    gpuStress = [pscustomobject]@{ ran = $true; passed = $false; minutes = 5; gpuMaxC = 62 }
    disk = [pscustomobject]@{ read = 5798; write = 4650 }; cinebench = $null }

$tbRows = @(Get-ToolboxSetupRows -State $tbState -SsdVersion 'v1.31')
$tbGet = {
    param($label)
    @($tbRows | Where-Object { $_[0] -eq $label })[0]
}

Check 'toolbox: finished setup shows as finished' ((& $tbGet 'Status')[1] -eq 'Finished' -and (& $tbGet 'Status')[2] -eq 'ok')
Check 'toolbox: customer and order shown' ((& $tbGet 'PC owner')[1] -eq 'Andy, order 1042')
Check 'toolbox: CPU test passed with peak temperature' ((& $tbGet 'CPU and RAM test')[1] -eq 'Passed (10 min, CPU peak 86 C)')
Check 'toolbox: failed GPU test is marked bad' ((& $tbGet 'GPU test')[2] -eq 'bad')
Check 'toolbox: missing Cinebench reads as no score' ((& $tbGet 'Cinebench')[1] -eq 'No score')

$tbNone = @(Get-ToolboxSetupRows -State ([pscustomobject]@{ done = @(); failures = @(); selection = $null }) -SsdVersion 'v1.31')

Check 'toolbox: PC without setup says so' ($tbNone.Count -eq 2 -and $tbNone[0][1] -match 'No record of setup')
$tbAst = [System.Management.Automation.Language.Parser]::ParseFile("$pc/Toolbox-Action.ps1", [ref]$null, [ref]$null)
$tbValid = @($tbAst.ParamBlock.Parameters | Where-Object { $_.Name.VariablePath.UserPath -eq 'Action' } | ForEach-Object { $_.Attributes } | Where-Object { $_.TypeName.Name -eq 'ValidateSet' } | ForEach-Object { $_.PositionalArguments.Value })
$tbUi = Get-Content "$pc/Toolbox.ps1" -Raw
$tbUsed = @([regex]::Match($tbUi, '(?s)\$labels = @\{(.+?)\}').Groups[1].Value | Select-String -Pattern '(\w+) = ' -AllMatches | ForEach-Object { $_.Matches } | ForEach-Object { $_.Groups[1].Value } | ForEach-Object {
    if ($_ -eq 'Refresh') {
        'Info'
    }
    else {
        $_
    }
})

Check 'toolbox: every button runs an action the worker accepts' ($tbUsed.Count -ge 9 -and -not @($tbUsed | Where-Object { $tbValid -notcontains $_ }).Count)

foreach ($scriptFile in 'Toolbox.ps1', 'Toolbox-Action.ps1', 'Start-PCSetup.ps1') {
    $parseErrors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile("$pc/$scriptFile", [ref]$null, [ref]$parseErrors)
    Check "toolbox: $scriptFile parses" (-not $parseErrors.Count)

}

foreach ($cmd in Get-ChildItem (Join-Path $root 'payload/root') -Filter '*.cmd') {
    $launcherText = Get-Content -LiteralPath $cmd.FullName -Raw
    $target = [regex]::Match($launcherText, '%~dp0([^"]+)').Groups[1].Value -replace '\\', '/'
    Check "launcher '$($cmd.Name)' runs an existing script" ($target -and (Test-Path (Join-Path $root "payload/$target")) -and $launcherText -match "`r`n")
}

# Apps that were selected but are not on the PC

$installedTestApps = @(Read-Config 'apps.json')
$installedTestSelection = [pscustomobject]@{ skipApps = @('discord'); rgb = @('kanali', 'msicenter', 'icue'); xtu = $true; ryzen = $false; samsung = $false }
$installedTestNames = @($installedTestApps | Where-Object { $_.group -in 'core', 'gaming', 'utility' -and $_.id -notin 'discord', 'firefox', 'ea', 'steam' } | ForEach-Object { $_.name }) + @('CORSAIR iCUE 5 Software', 'Xbox', 'EA app', 'Steam', 'GOG GALAXY', 'VLC media player')
$missingTestIds = @(Get-MissingApps -Apps $installedTestApps -Selection $installedTestSelection -InstalledNames $installedTestNames | ForEach-Object { $_.id })

Check 'missing apps: selected apps that are not there, and only those' (($missingTestIds -join ',') -eq 'firefox,xtu,msicenter,kanali')
Check 'missing apps: none when nothing is selected' (@(Get-MissingApps -Apps $installedTestApps -Selection ([pscustomobject]@{ skipApps = @($installedTestApps.id); rgb = @() }) -InstalledNames @('x')).Count -eq 0)

# Which graphics driver setup installs

# Each case: the graphics adapters Windows reports (device ID, name), and the driver setup should pick. A graphics card wins over the processor's built-in graphics.
# A case with one adapter starts with a comma, because PowerShell would otherwise flatten @(@(id, name)) into two separate texts.
$gpuVendorCases = @(
    @{ Adapters = @(@('PCI\VEN_10DE&DEV_2C02', 'NVIDIA GeForce RTX 5080'), @('PCI\VEN_1002&DEV_13C0', 'AMD Radeon(TM) Graphics')); Expected = 'NVIDIA'; CaseName = 'NVIDIA card with AMD built-in graphics' }
    @{ Adapters = @(,@('PCI\VEN_1002&DEV_7550', 'AMD Radeon RX 9070 XT')); Expected = 'AMD'; CaseName = 'AMD card' }
    @{ Adapters = @(,@('PCI\VEN_1002&DEV_13C0', 'AMD Radeon(TM) Graphics')); Expected = 'NONE'; CaseName = 'AMD built-in graphics only' }
    @{ Adapters = @(,@('PCI\VEN_1002&DEV_13C0', 'AMD Radeon Graphics')); Expected = 'NONE'; CaseName = 'AMD built-in graphics without (TM)' }
    @{ Adapters = @(,@('PCI\VEN_8086&DEV_A780', 'Intel(R) UHD Graphics 770')); Expected = 'NONE'; CaseName = 'Intel built-in graphics only' }
    @{ Adapters = @(,@('PCI\VEN_8086&DEV_E20B', 'Intel(R) Arc(TM) B580 Graphics')); Expected = 'INTEL'; CaseName = 'Intel Arc card' }
    @{ Adapters = @(@('PCI\VEN_8086&DEV_E20B', 'Intel(R) Arc(TM) B580 Graphics'), @('PCI\VEN_10DE&DEV_2C02', 'NVIDIA GeForce RTX 5080')); Expected = 'NVIDIA'; CaseName = 'Intel Arc and NVIDIA cards' }
    @{ Adapters = @(); Expected = 'NONE'; CaseName = 'no graphics adapters' }
)

foreach ($gpuVendorCase in $gpuVendorCases) {

    $reportedAdapters = @($gpuVendorCase.Adapters | ForEach-Object { [pscustomobject]@{ PNPDeviceID = $_[0]; Name = $_[1] } })

    Check "gpu: $($gpuVendorCase.CaseName) -> $($gpuVendorCase.Expected)" ((Get-GpuVendor $reportedAdapters) -eq $gpuVendorCase.Expected)
}


# The platform checks in the setup window (Secure Boot, TPM, graphics card slot)

# Stand-ins for the Windows commands the checks use. Each test sets what they report.
$script:FakeSecureBoot = $true
$script:FakeSecureBootFails = $false
$script:FakeTpm = [pscustomobject]@{ TpmPresent = $true; TpmReady = $true }
$script:FakeLinkWidths = @{ DEVPKEY_PciDevice_CurrentLinkWidth = 16; DEVPKEY_PciDevice_MaxLinkWidth = 16 }

function Confirm-SecureBootUEFI {

    [CmdletBinding()]
    param()

    if ($script:FakeSecureBootFails) {
        throw 'Cmdlet not supported on this platform.'
    }

    return $script:FakeSecureBoot

}

function Get-Tpm {

    [CmdletBinding()]
    param()

    return $script:FakeTpm

}

function Get-PnpDeviceProperty {

    [CmdletBinding()]
    param([string]$InstanceId, [string]$KeyName)

    return [pscustomobject]@{ Data = $script:FakeLinkWidths[$KeyName] }

}

$platformHardware = @{ ramModules = @(); gpuDevices = @(@{ id = 'PCI\VEN_10DE&DEV_2C02\4&1'; name = 'NVIDIA GeForce RTX 5080' }) }
$platformWarnings = Get-PlatformWarnings $platformHardware
Check 'platform: a correctly set up PC has no warnings' (-not $platformWarnings.secureBoot -and -not $platformWarnings.tpm -and -not $platformWarnings.gpuLink -and -not $platformWarnings.ram)

$script:FakeSecureBoot = $false
Check 'platform: Secure Boot off is warned' ((Get-PlatformWarnings $platformHardware).secureBoot -match 'Secure Boot is off')
$script:FakeSecureBoot = $true

$script:FakeSecureBootFails = $true
Check 'platform: Secure Boot that cannot be checked is warned' ((Get-PlatformWarnings $platformHardware).secureBoot -match 'could not be checked')
$script:FakeSecureBootFails = $false

$script:FakeTpm = [pscustomobject]@{ TpmPresent = $false; TpmReady = $false }
Check 'platform: TPM off is warned' ((Get-PlatformWarnings $platformHardware).tpm -match 'TPM is off')
$script:FakeTpm = [pscustomobject]@{ TpmPresent = $true; TpmReady = $false }
Check 'platform: TPM not ready is warned' ((Get-PlatformWarnings $platformHardware).tpm -match 'not ready')
$script:FakeTpm = [pscustomobject]@{ TpmPresent = $true; TpmReady = $true }

$script:FakeLinkWidths.DEVPKEY_PciDevice_CurrentLinkWidth = 8
Check 'platform: graphics card running at x8 in an x16 slot is warned' ((Get-PlatformWarnings $platformHardware).gpuLink -match 'x8 but supports x16')
$script:FakeLinkWidths.DEVPKEY_PciDevice_CurrentLinkWidth = 16

$slowRamHardware = @{ ramModules = @(@{ part = 'F5-6000J3038F16G'; configured = 4800; type = 34 }); gpuDevices = @() }
Check 'platform: RAM below its rated speed is warned' ((Get-PlatformWarnings $slowRamHardware).ram -match 'EXPO')


# Copying a board's drivers from its Library folder and its vendor downloads

# Stand-ins for the log, robocopy and 7-Zip. The 7-Zip stand-in records what it unpacked and leaves a driver behind; the LAN package also holds a zip inside it, as many Asus packages do.
$script:UnpackedPackages = New-Object System.Collections.ArrayList

function Write-Log {

    param([string]$Message, [string]$Level = 'INFO')

}

function robocopy.exe {

    $robocopySource = $args[0]
    $robocopyTarget = $args[1]

    [void][IO.Directory]::CreateDirectory($robocopyTarget)
    Copy-Item -Path (Join-Path $robocopySource '*') -Destination $robocopyTarget -Recurse -Force

}

function Expand-Package {

    param([string]$Archive, [string]$Dest, [string]$SevenZip)

    [void]$script:UnpackedPackages.Add(@{ Name = (Split-Path -Leaf $Archive); Text = [IO.File]::ReadAllText($Archive).Trim() })
    [void][IO.Directory]::CreateDirectory($Dest)
    Set-Content -LiteralPath (Join-Path $Dest 'driver.inf') -Value 'driver'

    if ((Split-Path -Leaf $Archive) -like 'DRV_LAN*') {
        Set-Content -LiteralPath (Join-Path $Dest 'inner.zip') -Value 'a package inside the package'
    }

    return 0

}

$driverTestFolder = Join-Path ([IO.Path]::GetTempPath()) ("board-driver-tests-" + [guid]::NewGuid().ToString('N'))
$boardLibraryFolder = Join-Path $driverTestFolder 'Library board'
$boardVendorDownloadsFolder = Join-Path $driverTestFolder 'Vendor downloads'
$driverDestinationFolder = Join-Path $driverTestFolder 'Downloads'

foreach ($folderToCreate in @((Join-Path $boardLibraryFolder 'DRV_Audio_RTK_USB_SZ_W11_64_V6402422_20251110R'), $boardVendorDownloadsFolder)) {
    [void][IO.Directory]::CreateDirectory($folderToCreate)
}

# The Library has an older LAN driver, an audio driver as a folder, a chipset package, a BIOS file and macOS metadata. The vendor downloads have a newer LAN driver and their own copy of the chipset package.
Set-Content -LiteralPath (Join-Path (Join-Path $boardLibraryFolder 'DRV_Audio_RTK_USB_SZ_W11_64_V6402422_20251110R') 'audio.inf') -Value 'driver'
Set-Content -LiteralPath (Join-Path $boardLibraryFolder 'DRV_LAN_Intel_I226_TP_W11_64_V21510_20250330R.zip') -Value 'older LAN'
Set-Content -LiteralPath (Join-Path $boardLibraryFolder 'DRV_Chipset_AMD_AM5_TP_W11_64_V61022_20250101R.zip') -Value 'chipset from the Library'
Set-Content -LiteralPath (Join-Path $boardLibraryFolder 'mb_bios_b650_f4.zip') -Value 'BIOS'
Set-Content -LiteralPath (Join-Path $boardLibraryFolder '._DRV_LAN_Intel_I226_TP_W11_64_V21510_20250330R.zip') -Value 'macOS metadata'
Set-Content -LiteralPath (Join-Path $boardVendorDownloadsFolder 'DRV_LAN_Intel_I226_TP_W11_64_V21610_20260330R.zip') -Value 'newer LAN'
Set-Content -LiteralPath (Join-Path $boardVendorDownloadsFolder 'DRV_Chipset_AMD_AM5_TP_W11_64_V61022_20250101R.zip') -Value 'chipset from the vendor downloads'

try {

    $copiedDriverFolders = @(Copy-BoardDrivers -BoardPath @($boardLibraryFolder, $boardVendorDownloadsFolder, (Join-Path $driverTestFolder 'missing')) -Dest $driverDestinationFolder -SevenZip '7z')
    $unpackedNames = @($script:UnpackedPackages | ForEach-Object { $_.Name })
    $chipsetUnpack = $script:UnpackedPackages | Where-Object { $_.Name -like 'DRV_Chipset*' }
    $lanFolder = Join-Path $driverDestinationFolder 'DRV_LAN_Intel_I226_TP_W11_64_V21610_20260330R'

    Check 'board drivers: newest LAN driver from either folder' ($unpackedNames -contains 'DRV_LAN_Intel_I226_TP_W11_64_V21610_20260330R.zip' -and $unpackedNames -notcontains 'DRV_LAN_Intel_I226_TP_W11_64_V21510_20250330R.zip')
    Check 'board drivers: vendor download replaces the same-named Library file' (@($chipsetUnpack).Count -eq 1 -and $chipsetUnpack.Text -eq 'chipset from the vendor downloads')
    Check 'board drivers: BIOS and macOS metadata are left out' (-not @($unpackedNames | Where-Object { $_ -match 'bios|^\._' }).Count)
    Check 'board drivers: driver folders are copied' (Test-Path (Join-Path (Join-Path $driverDestinationFolder 'DRV_Audio_RTK_USB_SZ_W11_64_V6402422_20251110R') 'audio.inf'))
    Check 'board drivers: package inside a package is unpacked' ((Test-Path (Join-Path (Join-Path $lanFolder 'inner') 'driver.inf')) -and -not (Test-Path (Join-Path $lanFolder 'inner.zip')))
    Check 'board drivers: no copied archives left behind' (-not @(Get-ChildItem -LiteralPath $driverDestinationFolder -File).Count)
    Check 'board drivers: returns one folder per driver' ((@($copiedDriverFolders | ForEach-Object { Split-Path -Leaf $_ } | Sort-Object) -join ',') -eq 'DRV_Audio_RTK_USB_SZ_W11_64_V6402422_20251110R,DRV_Chipset_AMD_AM5_TP_W11_64_V61022_20250101R,DRV_LAN_Intel_I226_TP_W11_64_V21610_20260330R')
}
finally {
    Remove-Item -LiteralPath $driverTestFolder -Recurse -Force -ErrorAction SilentlyContinue
}


# Customer details on the build sheet are shown as text, never run as HTML or script

Check 'html: special characters escaped' ((ConvertTo-HtmlText '<a href="x">Tom & Jo''s</a>') -eq '&lt;a href=&quot;x&quot;&gt;Tom &amp; Jo&#39;s&lt;/a&gt;')

# Every field a technician or the branding file fills in gets a tag in it. None may reach the sheet as a tag.
$taggedSummary = [pscustomobject]@{ customer = '<zz1>'; orderNo = '<zz2>'; pcName = '<zz3>'; date = '<zz4>'; version = '<zz5>'; cpu = '<zz6>'; board = '<zz7>'; gpu = '<zz8>'; ram = '<zz9>'; storage = '<zz10>'; windows = '<zz11>'; activation = '<zz12>' }
$taggedSerials = @([pscustomobject]@{ item = '<zz13>'; serial = '<zz14>' })
$taggedHtml = Get-HandoffHtml -Summary $taggedSummary -Stress ([pscustomobject]@{ ran = $true; passed = $true; minutes = 10 }) -Mark $null -Serials $taggedSerials -Oem ([pscustomobject]@{ supportPhone = '<zz15>'; supportUrl = 'https://example.com/<zz16>' }) -LogoDataUri 'data:,' -QrScript 'var qrcode;'

Check 'sheet: no customer or branding field reaches the page as a tag' ($taggedHtml -notmatch '<zz\d+>')

# The support web address also goes inside a script (for the QR code). A quote or a closing script tag in it must not end that script early.
$plainUrlHtml = Get-HandoffHtml -Summary $taggedSummary -Stress ([pscustomobject]@{ ran = $true; passed = $true; minutes = 10 }) -Mark $null -Serials @() -Oem ([pscustomobject]@{ supportPhone = ''; supportUrl = 'https://example.com/' }) -LogoDataUri 'data:,' -QrScript 'var qrcode;'
$hostileUrlHtml = Get-HandoffHtml -Summary $taggedSummary -Stress ([pscustomobject]@{ ran = $true; passed = $true; minutes = 10 }) -Mark $null -Serials @() -Oem ([pscustomobject]@{ supportPhone = ''; supportUrl = "https://example.com/');alert(1);//</script><zz17>" }) -LogoDataUri 'data:,' -QrScript 'var qrcode;'
$scriptEndCount = { param($pageHtml) ([regex]::Matches($pageHtml, '</script>', 'IgnoreCase')).Count }

Check 'sheet: support address cannot close the QR script' ((& $scriptEndCount $hostileUrlHtml) -eq (& $scriptEndCount $plainUrlHtml) -and $hostileUrlHtml -notmatch '<zz17>')
Check 'sheet: support address cannot end the QR text early' ($hostileUrlHtml -notmatch "addData\('https://example\.com/'\)")

# Shop settings: shop.json laid over the defaults, the software choices, and what the Shop settings window saves

. "$pc/lib/Common.ps1"
. "$pc/lib/Apps.ps1"
. "$pc/lib/Shop.ps1"

function Write-Log {}

$shopTestFolder = Join-Path ([IO.Path]::GetTempPath()) ('shop-tests-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($shopTestFolder)
$script:ShopFolder = $shopTestFolder
$shopSettingsPath = Join-Path $shopTestFolder 'shop.json'

$defaultSetupSettings = Read-Config 'settings.json'
$defaultBrandingValues = Get-Branding
Check 'shop: no shop.json leaves the default settings' ($defaultSetupSettings.stress.minutes -eq 10 -and $defaultSetupSettings.checklist.malwarebytes -eq $true -and $defaultBrandingValues.productName -eq 'PC Setup')

Set-Content -LiteralPath $shopSettingsPath -Value '{ "settings": { "stress": { "minutes": 30 }, "checklist": { "zenTimings": false } }, "branding": { "company": "Acme PCs", "support": { "phone": "555-0100" } } }'
$shopSetupSettings = Read-Config 'settings.json'
$shopBrandingValues = Get-Branding
Check 'shop: a changed value replaces the default' ($shopSetupSettings.stress.minutes -eq 30 -and $shopBrandingValues.company -eq 'Acme PCs')
Check 'shop: values the shop left out keep their defaults' ($shopSetupSettings.stress.gpuMinutes -eq 5 -and $shopSetupSettings.checklist.malwarebytes -eq $true -and $shopSetupSettings.checklist.zenTimings -eq $false -and $shopBrandingValues.model -eq 'Custom PC')
Check 'shop: other config files are not changed by shop.json' (@(Read-Config 'apps.json').Count -eq @(Read-Json (Join-Path $pc 'config/apps.json')).Count)

Set-Content -LiteralPath $shopSettingsPath -Value '{ broken'
Check 'shop: an unreadable shop.json falls back to the defaults' ((Read-Config 'settings.json').stress.minutes -eq 10)

# The software choices: each one sets whether an app is always installed, ticked, offered or hidden.
$shopTestApps = @(
    [pscustomobject]@{ id = 'chrome'; name = 'Chrome'; group = 'core'; always = $true },
    [pscustomobject]@{ id = 'firefox'; name = 'Firefox'; group = 'core' },
    [pscustomobject]@{ id = 'discord'; name = 'Discord'; group = 'core' },
    [pscustomobject]@{ id = 'steam'; name = 'Steam'; group = 'core' },
    [pscustomobject]@{ id = 'obs'; name = 'OBS'; group = 'utility'; default = $false }
)
Check 'shop: default choices read from apps.json' ((@($shopTestApps | ForEach-Object { Get-AppChoice $_ }) -join ',') -eq 'always,ticked,ticked,ticked,offered')

$shopChoices = '{ "apps": { "chrome": "hidden", "firefox": "always", "discord": "offered", "obs": "ticked", "steam": "nonsense" }, "extraApps": [ { "name": "7-Zip", "winget": "7zip.7zip" }, { "name": "No ID" } ] }' | ConvertFrom-Json
$choiceApps = @(Set-ShopAppChoices $shopTestApps $shopChoices)
Check 'shop: software choices applied' ((@($choiceApps | Select-Object -First 5 | ForEach-Object { Get-AppChoice $_ }) -join ',') -eq 'hidden,always,offered,ticked,ticked')
Check 'shop: a winget app added by the shop is offered, unticked' ($choiceApps.Count -eq 6 -and $choiceApps[5].id -eq 'shop-7zip-7zip' -and $choiceApps[5].winget -eq '7zip.7zip' -and (Get-AppChoice $choiceApps[5]) -eq 'offered')
Check 'shop: no shop settings leave the app list alone' (@(Set-ShopAppChoices @([pscustomobject]@{ id = 'x'; name = 'X'; group = 'core' }) ([pscustomobject]@{})).Count -eq 1)

# What the window saves: only the values that differ from the defaults, which read back as the same settings.
$windowValues = @{
    branding  = [ordered]@{ company = 'Acme PCs'; tagline = ''; model = 'Custom PC'; support = [ordered]@{ phone = '555-0100'; email = '' } }
    settings  = [ordered]@{ updatePasses = 6; restorePoint = $false; stress = [ordered]@{ minutes = 10; gpuMinutes = 8 }; checklist = [ordered]@{ malwarebytes = $true; threeDMark = $false } }
    apps      = [ordered]@{ chrome = 'always'; firefox = 'hidden' }
    extraApps = @()
    region    = @{ timeZone = 'GMT Standard Time'; locale = ''; inputLocale = ''; editionKey = '' }
}
$windowDefaults = @{ branding = (Read-Json (Join-Path $pc 'config/branding.json')); settings = (Read-Json (Join-Path $pc 'config/settings.json')); apps = @{ chrome = 'always'; firefox = 'ticked' } }

$savedShopText = ConvertTo-ShopJson $windowValues $windowDefaults
$savedShop = $savedShopText | ConvertFrom-Json
Check 'shop: only changed values are saved' (@($savedShop.branding.PSObject.Properties.Name) -join ',' -eq 'company,support' -and @($savedShop.settings.stress.PSObject.Properties.Name) -join ',' -eq 'gpuMinutes' -and @($savedShop.apps.PSObject.Properties.Name) -join ',' -eq 'firefox' -and $savedShop.region.timeZone -eq 'GMT Standard Time' -and -not $savedShop.region.locale)

Set-Content -LiteralPath $shopSettingsPath -Value $savedShopText
$readBackSettings = Read-Config 'settings.json'
Check 'shop: saved settings read back the same' ($readBackSettings.restorePoint -eq $false -and $readBackSettings.stress.gpuMinutes -eq 8 -and $readBackSettings.stress.minutes -eq 10 -and $readBackSettings.checklist.threeDMark -eq $false -and (Get-Branding).support.phone -eq '555-0100')

$unchangedValues = @{ branding = [ordered]@{ company = ''; model = 'Custom PC' }; settings = [ordered]@{ updatePasses = 6 }; apps = [ordered]@{ chrome = 'always' } }
# Windows PowerShell 5.1 puts a blank line inside an empty object, so whitespace is ignored.
Check 'shop: nothing changed saves an empty file' (((ConvertTo-ShopJson $unchangedValues $windowDefaults) -replace '\s', '') -eq '{}')

# Values typed into shop.json by hand, with no field in the window, survive a save. One set back to its default in the window is removed.
$handTypedShop = '{ "branding": { "productName": "Acme Setup", "company": "Old name", "colors": { "background": "#101010", "accent1": "#000000" } }, "settings": { "libraryFolder": "UTILS", "updatePasses": 9, "stress": { "tempWarnC": 80, "gpuMinutes": 7 } }, "extraApps": [ { "name": "Gone", "winget": "Gone.Gone" } ], "extraInstallerSwitches": { "Other.exe": "/S", "Cleared.exe": "/S" }, "ownKey": 1 }' | ConvertFrom-Json
$overlayValues = @{
    branding  = [ordered]@{ company = 'New name'; colors = $script:ColorPresets['Green'] }
    settings  = [ordered]@{ updatePasses = 6; stress = [ordered]@{ gpuMinutes = 5 } }
    apps      = [ordered]@{ chrome = 'always' }
    extraApps = @()
    extraInstallerSwitches = [ordered]@{ 'Cleared.exe' = '' }
}
$overlaidShop = ConvertTo-ShopJson $overlayValues $windowDefaults $handTypedShop | ConvertFrom-Json
Check 'shop: hand-typed settings survive a save' ($overlaidShop.branding.productName -eq 'Acme Setup' -and $overlaidShop.branding.colors.background -eq '#101010' -and $overlaidShop.settings.libraryFolder -eq 'UTILS' -and $overlaidShop.settings.stress.tempWarnC -eq 80 -and $overlaidShop.ownKey -eq 1 -and $overlaidShop.extraInstallerSwitches.'Other.exe' -eq '/S')
Check 'shop: values changed in the window replace the saved ones' ($overlaidShop.branding.company -eq 'New name' -and $overlaidShop.branding.colors.accent1 -eq '#22C55E')
Check 'shop: values set back to the default are removed' (-not $overlaidShop.settings.PSObject.Properties['updatePasses'] -and -not $overlaidShop.settings.stress.PSObject.Properties['gpuMinutes'] -and -not $overlaidShop.PSObject.Properties['extraApps'] -and -not $overlaidShop.extraInstallerSwitches.PSObject.Properties['Cleared.exe'])

$customColors = Merge-CustomColors ([pscustomobject]@{ background = '#101010'; accent1 = '#111111' }) ([ordered]@{ accent1 = '#AA0000'; accent2 = '#6366F1' })
$customColorJson = ConvertTo-ShopJson @{ branding = [ordered]@{ colors = $customColors } } @{ branding = (Read-Json (Join-Path $script:Bin 'config/branding.json')) } | ConvertFrom-Json
Check 'shop: custom colours are saved and keep the ones typed by hand' ($customColorJson.branding.colors.accent1 -eq '#AA0000' -and $customColorJson.branding.colors.background -eq '#101010' -and -not $customColorJson.branding.colors.PSObject.Properties['accent2'])
Check 'shop: custom colours with none saved' ((Merge-CustomColors $null ([ordered]@{ accent1 = '#AA0000' })).accent1 -eq '#AA0000')

# The region goes into the answer file only after the same checks make-usb uses.
$shopAnswerFile = Join-Path $shopTestFolder 'autounattend.xml'
Copy-Item -LiteralPath (Join-Path $root 'boot/autounattend.template.xml') -Destination $shopAnswerFile
Set-AnswerFileRegion $shopAnswerFile @{ timeZone = 'GMT Standard Time'; locale = 'en-GB'; inputLocale = ''; editionKey = $script:EditionKeys['Windows 11 Pro'] }
$shopAnswerText = [IO.File]::ReadAllText($shopAnswerFile)
Check 'shop: region written into the answer file' ($shopAnswerText.Contains('<TimeZone>GMT Standard Time</TimeZone>') -and $shopAnswerText.Contains('<UserLocale>en-GB</UserLocale>') -and $shopAnswerText.Contains('<Key>VK7JG-NPHTM-C97JM-9MPGT-3V66T</Key>'))
Check 'shop: a blank region value leaves the answer file alone' ($shopAnswerText.Contains('<InputLocale>{{INPUT_LOCALE}}</InputLocale>'))
Check 'shop: XML in a region value refused' ((Test-RegionValues @{ timeZone = 'GMT</TimeZone><x>' }).Count -eq 1 -and -not [IO.File]::ReadAllText($shopAnswerFile).Contains('<x>'))
Check 'shop: valid region values give no problems' (@(Test-RegionValues @{ timeZone = 'Central Standard Time'; locale = 'en-US'; inputLocale = ''; editionKey = '' }).Count -eq 0)
Check 'shop: every keyboard in the list is valid' (@($script:Keyboards.Values | ForEach-Object { Test-RegionValues @{ inputLocale = $_ } }).Count -eq 0)
Check 'shop: the window lists each bad region value' ((@() + @(Test-RegionValues @{ locale = '!'; inputLocale = '!' })) -join '. ' -match "^Language and formats is '!'.*Keyboard is '!'")

# The start of Shop.ps1, up to where it loads the window, run with a folder to save to.
$shopStartFolder = Join-Path $shopTestFolder 'start'
[void][IO.Directory]::CreateDirectory((Join-Path $shopStartFolder 'lib'))
Copy-Item -LiteralPath (Join-Path $script:Bin 'lib/Common.ps1') -Destination (Join-Path $shopStartFolder 'lib')
$shopStartText = ([IO.File]::ReadAllText((Join-Path $script:Bin 'Shop.ps1')) -split 'foreach \(\$libraryName')[0]
[IO.File]::WriteAllText((Join-Path $shopStartFolder 'Start.ps1'), $shopStartText + '$script:ShopFolder; $script:RequestedShopFolder')
$requestedFolder = Join-Path $shopTestFolder 'requested'

Check 'shop: saves in the folder Build USB asks for' ((@(& (Get-Process -Id $PID).Path -NoProfile -ExecutionPolicy Bypass -File (Join-Path $shopStartFolder 'Start.ps1') -ShopFolder $requestedFolder) -join '|') -eq "$requestedFolder|$requestedFolder")
Check 'shop: a lower-case edition key refused' ((Test-RegionValues @{ editionKey = 'vk7jg-nphtm-c97jm-9mpgt-3v66t' }).Count -eq 1)

# A logo picked in the window is kept with the shop settings and found before one in assets.
Set-Content -LiteralPath (Join-Path $shopTestFolder 'logo.png') -Value 'pretend logo'
Check 'shop: logo found in the shop folder' ((Get-LogoPath ([pscustomobject]@{ logo = 'logo.png' })) -eq (Join-Path $shopTestFolder 'logo.png'))

# The window's layout is valid XML with every control the script looks up by name.
$shopWindowScript = Get-Content -LiteralPath (Join-Path $pc 'Shop.ps1') -Raw
$shopWindowLayout = [xml][regex]::Match($shopWindowScript, "(?s)\`$xaml = @'(.+?)'@").Groups[1].Value
$shopLayoutNames = @($shopWindowLayout.SelectNodes('//*[@*[local-name()="Name"]]') | ForEach-Object { $_.GetAttribute('Name', 'http://schemas.microsoft.com/winfx/2006/xaml') })
$shopLookedUpNames = @([regex]::Matches($shopWindowScript, "FindName\('(\w+)'\)") | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
Check 'shop: window layout has every control the script uses' ($shopLookedUpNames.Count -ge 9 -and -not @($shopLookedUpNames | Where-Object { $shopLayoutNames -notcontains $_ }).Count)

Remove-Item -LiteralPath $shopTestFolder -Recurse -Force
$script:ShopFolder = Join-Path $script:Bin 'shop'


# Fixes from the test bench build (2026-12-08)

. "$pc/lib/Drivers.ps1"
. "$pc/lib/Tweaks.ps1"
. "$pc/lib/Shop.ps1"

Check 'chipset: Intel 10.1.20658 gets the new silent switches' ((Get-IntelChipsetArguments '10.1.20658.8883') -eq '/exenoui /qn /norestart')
Check 'chipset: an older Intel package keeps -s -norestart' ((Get-IntelChipsetArguments '10.1.19444.8378') -eq '-s -norestart')
Check 'chipset: an unknown version keeps -s -norestart' ((Get-IntelChipsetArguments '') -eq '-s -norestart')

# Network INFs: only the ones naming a device in this PC are installed. INFs are often UTF-16, so one fixture is.
$infTestFolder = Join-Path ([IO.Path]::GetTempPath()) ('inf-tests-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($infTestFolder)
[IO.File]::WriteAllText((Join-Path $infTestFolder 'wifi.inf'), "[Version]`r`nClass=Net`r`n[Models]`r`n%Name% = Install, PCI\VEN_8086&DEV_2725&SUBSYS_00248086`r`n", [Text.Encoding]::Unicode)
[IO.File]::WriteAllText((Join-Path $infTestFolder 'other.inf'), "[Version]`r`nClass=Net`r`n[Models]`r`n%Name% = Install, PCI\VEN_10EC&DEV_8125`r`n")
$selectedInfs = @(Select-InfsForHardware -Infs @(Get-ChildItem -LiteralPath $infTestFolder -Filter *.inf) -HardwareIds @('PCI\VEN_8086&DEV_2725', 'USB\VID_0BDA&PID_8832'))
Check 'wifi: the connected network picks its saved profile' ((Select-WifiProfileName 'Shop' @('Home', 'Shop')) -eq 'Shop' -and (Select-WifiProfileName 'Shop 2' @('Home', 'Shop')) -eq 'Shop')
Check 'wifi: an unknown network picks nothing' ($null -eq (Select-WifiProfileName 'Cafe' @('Home', 'Shop')) -and $null -eq (Select-WifiProfileName '' @('Home')))
Check 'network drivers: only INFs for present hardware are kept (UTF-16 read too)' ($selectedInfs.Count -eq 1 -and $selectedInfs[0].Name -eq 'wifi.inf')
Remove-Item -LiteralPath $infTestFolder -Recurse -Force

$displayModes = @(
    [pscustomobject]@{ width = 1920; height = 1080; frequency = 240; bits = 32; interlaced = $false },
    [pscustomobject]@{ width = 2560; height = 1440; frequency = 60; bits = 32; interlaced = $false },
    [pscustomobject]@{ width = 2560; height = 1440; frequency = 144; bits = 32; interlaced = $false },
    [pscustomobject]@{ width = 2560; height = 1440; frequency = 165; bits = 32; interlaced = $true },
    [pscustomobject]@{ width = 3840; height = 2160; frequency = 30; bits = 16; interlaced = $false }
)
$bestDisplayMode = Select-BestDisplayMode $displayModes
Check 'display: highest resolution first, then its highest refresh rate' ($bestDisplayMode.width -eq 2560 -and $bestDisplayMode.frequency -eq 144)
$cinemaModes = @(
    [pscustomobject]@{ width = 4096; height = 2160; frequency = 60; bits = 32; interlaced = $false },
    [pscustomobject]@{ width = 3840; height = 2160; frequency = 144; bits = 32; interlaced = $false }
)
Check 'display: a 4K monitor gets 3840 x 2160, not the cinema size' ((Select-BestDisplayMode $cinemaModes).frequency -eq 144)
Check 'display: no modes gives nothing' ($null -eq (Select-BestDisplayMode @()))

# The Library folder name comes from settings.json, so a drive that keeps it under another name (such as UTILS) needs no code change.
$promptTestApps = @(Read-Json (Join-Path $pc 'config/apps.json'))
Check 'prompts: Afterburner has no switches, so an unknown drive copy falls back to winget' ($null -eq (Get-InstallerSwitches ($promptTestApps | Where-Object { $_.id -eq 'afterburner' }) (Join-Path ([IO.Path]::GetTempPath()) 'MSIAfterburnerInstaller466.exe')))
Check 'prompts: location prompts are off in every new account' (@(Read-Json (Join-Path $pc 'config/user-tweaks.json') | Where-Object { $_[1] -eq 'ShowGlobalPrompts' -and $_[2] -eq 0 }).Count -eq 1)
Check 'prompts: KANALI, Synapse and Medal are left for the technician' (@($promptTestApps | Where-Object { $_.id -in 'kanali', 'synapse', 'medal' -and (Install-App -App $_ -UsbRoot '' -HasWinget $true) -eq 'manual' }).Count -eq 3)
Check 'library: folder named by settings.json' ((Split-Path -Leaf (Get-LibraryFolder 'X')) -eq (Read-Json (Join-Path $pc 'config/settings.json')).libraryFolder)

# Cards current NVIDIA drivers dropped get the older driver; newer cards keep the current one.
$legacyNvidiaNames = @('NVIDIA GeForce GTX 970', 'NVIDIA GeForce GTX 1080 Ti', 'NVIDIA GeForce GT 1030', 'NVIDIA GeForce GTX 750 Ti', 'NVIDIA TITAN Xp', 'NVIDIA TITAN X (Pascal)', 'NVIDIA TITAN V')
$currentNvidiaNames = @('NVIDIA GeForce GTX 1660 SUPER', 'NVIDIA GeForce RTX 3060', 'NVIDIA GeForce RTX 5090', 'NVIDIA TITAN RTX', 'NVIDIA GeForce GTX 1650')
Check 'nvidia: GTX 900 and 10 series use the older driver' (@($legacyNvidiaNames | Where-Object { -not (Test-LegacyNvidiaGpu $_) }).Count -eq 0)
Check 'nvidia: GTX 16 and RTX cards use the current driver' (@($currentNvidiaNames | Where-Object { Test-LegacyNvidiaGpu $_ }).Count -eq 0)

# Each app's own folder on the drive, and the silent switches for what is in it

$fakeAppDrive = Join-Path ([IO.Path]::GetTempPath()) ("app-folder-tests-" + [guid]::NewGuid().ToString('N'))
$steamTestApp = [pscustomobject]@{ id = 'steam'; name = 'Steam'; winget = 'Valve.Steam'; args = '/S' }
$steamFolder = Get-AppFolder $fakeAppDrive $steamTestApp
[void][IO.Directory]::CreateDirectory($steamFolder)

try {

    Check 'app folder: none on the drive gives nothing' ($null -eq (Find-AppInstaller $steamTestApp $fakeAppDrive))
    Check 'internet: a winget app with no copy on the drive needs it' (Test-AppNeedsInternet $steamTestApp $fakeAppDrive)
    Check 'internet: an app winget cannot install does not need it' (-not (Test-AppNeedsInternet ([pscustomobject]@{ id = 'hyte'; name = 'HYTE' }) $fakeAppDrive))

    foreach ($installerName in @('SteamSetup 2.9.exe', 'SteamSetup 2.10.exe', '._SteamSetup 3.0.exe', 'readme.txt')) {
        Set-Content -LiteralPath (Join-Path $steamFolder $installerName) -Value 'x'
    }

    Check 'internet: an app with a copy on the drive does not need it' (-not (Test-AppNeedsInternet $steamTestApp $fakeAppDrive))
    Check 'app folder: newest installer by version, not by name' ((Split-Path -Leaf (Find-AppInstaller $steamTestApp $fakeAppDrive)) -eq 'SteamSetup 2.10.exe')
    Check 'app folder: apps.json args when there is no manifest' ((Get-InstallerSwitches $steamTestApp (Join-Path $steamFolder 'SteamSetup 2.10.exe')) -eq '/S')
    Check 'app folder: an .msi with no args installs silently' ((Get-InstallerSwitches ([pscustomobject]@{ id = 'x' }) (Join-Path $steamFolder 'Tool.msi')) -eq '/qn /norestart')
    Check 'app folder: an .exe with no args has no known switch' ($null -eq (Get-InstallerSwitches ([pscustomobject]@{ id = 'x' }) (Join-Path $steamFolder 'SteamSetup 2.10.exe')))

    # A manifest saved by winget download beats apps.json, because the file came from winget and its switches match it.
    Set-Content -LiteralPath (Join-Path $steamFolder 'Steam_2.10.yaml') -Value "PackageIdentifier: Valve.Steam`nInstallers:`n- InstallerType: nullsoft`n  InstallerSwitches:`n    Silent: '/S /Quiet'"
    Check 'app folder: switches from the saved winget manifest' ((Get-InstallerSwitches $steamTestApp (Join-Path $steamFolder 'SteamSetup 2.10.exe')) -eq '/S /Quiet')
}
finally {
    Remove-Item -LiteralPath $fakeAppDrive -Recurse -Force -ErrorAction SilentlyContinue
}

Check 'manifest: installer type from the download name' ((Get-ManifestSwitches 'PackageIdentifier: X' 'Tool_1.0_Machine_X64_inno_en-US.exe') -eq '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP-')
Check 'manifest: custom switches are added' ((Get-ManifestSwitches "InstallerType: burn`nCustom: --no-launch" 'tool.exe') -eq '/quiet /norestart --no-launch')
Check 'manifest: a plain exe with no switches has none' ($null -eq (Get-ManifestSwitches 'InstallerType: exe' 'tool.exe'))

# Switches typed in the Shop settings window make an .exe in Apps\Extra install silently instead of going on the checklist.
$switchTestDrive = Join-Path ([IO.Path]::GetTempPath()) ("extra-switch-tests-" + [guid]::NewGuid().ToString('N'))
$switchTestExtraFolder = Join-Path (Join-Path (Get-LibraryFolder $switchTestDrive) 'Apps') 'Extra'
$savedShopFolder = $script:ShopFolder
$script:ShopFolder = Join-Path $switchTestDrive 'shop'
[void][IO.Directory]::CreateDirectory($switchTestExtraFolder)
[void][IO.Directory]::CreateDirectory($script:ShopFolder)

try {

    Set-Content -LiteralPath (Join-Path $switchTestExtraFolder 'Quiet Tool.exe') -Value 'x'
    Set-Content -LiteralPath (Join-Path $switchTestExtraFolder 'Loud Tool.exe') -Value 'x'
    Set-Content -LiteralPath (Join-Path $script:ShopFolder 'shop.json') -Value '{ "extraInstallerSwitches": { "Quiet Tool.exe": "/S" } }'

    $switchTestApps = @(Get-ExtraInstallerApps $switchTestDrive)
    $quietToolApp = $switchTestApps | Where-Object { $_.name -eq 'Quiet Tool' }
    $loudToolApp = $switchTestApps | Where-Object { $_.name -eq 'Loud Tool' }

    Check 'extra switches: an .exe with shop switches installs silently' ($quietToolApp.args -eq '/S' -and -not $quietToolApp.interactive)
    Check 'extra switches: an .exe without them is still clicked through' ($loudToolApp.interactive -and -not $loudToolApp.args)
    Check 'extra switches: saved to shop.json' ((ConvertTo-ShopJson @{ extraInstallerSwitches = [ordered]@{ 'Quiet Tool.exe' = '/S' } } @{}) -match '"Quiet Tool.exe":\s*"/S"')
}
finally {
    $script:ShopFolder = $savedShopFolder
    Remove-Item -LiteralPath $switchTestDrive -Recurse -Force -ErrorAction SilentlyContinue
}

# The Shop settings window lists apps with no winget package and no installer on the drive, and puts a downloaded file into the app's folder.
$missingTestDrive = Join-Path ([IO.Path]::GetTempPath()) ("missing-installer-tests-" + [guid]::NewGuid().ToString('N'))
$missingTestApps = @(
    [pscustomobject]@{ id = 'hyte'; name = 'HYTE Nexus'; url = 'https://hyte.com/nexus' },
    [pscustomobject]@{ id = '3dmark'; name = '3DMark'; url = 'https://benchmarks.ul.com/3dmark'; usb = 'Apps/3dmark/3dmark-setup.exe' },
    [pscustomobject]@{ id = 'steam'; name = 'Steam'; winget = 'Valve.Steam'; url = 'https://store.steampowered.com' }
)

try {

    Check 'missing installers: apps without winget or a drive copy are listed' ((@(Get-AppsWithoutInstaller $missingTestApps $missingTestDrive | ForEach-Object { $_.id }) -join ',') -eq 'hyte,3dmark')

    $downloadedHyte = Join-Path $missingTestDrive 'HYTE Nexus Setup 1.5.exe'
    [void][IO.Directory]::CreateDirectory($missingTestDrive)
    Set-Content -LiteralPath $downloadedHyte -Value 'x'
    Add-AppInstaller $missingTestApps[0] $missingTestDrive $downloadedHyte

    # A zip holding one folder, the way 3DMark's download does, is unpacked with that folder's contents moved up.
    $zipSourceRoot = Join-Path $missingTestDrive 'zip-source'
    $zipInnerFolder = Join-Path $zipSourceRoot '3DMark-v2-28'
    [void][IO.Directory]::CreateDirectory($zipInnerFolder)
    Set-Content -LiteralPath (Join-Path $zipInnerFolder '3dmark-setup.exe') -Value 'x'
    Set-Content -LiteralPath (Join-Path $zipInnerFolder 'data_x64.msi') -Value 'x'
    $downloadedZip = Join-Path $missingTestDrive '3DMark.zip'
    [IO.Compression.ZipFile]::CreateFromDirectory($zipSourceRoot, $downloadedZip)
    Add-AppInstaller $missingTestApps[1] $missingTestDrive $downloadedZip

    Check 'missing installers: a copied installer lands in the app folder' (Test-Path -LiteralPath (Join-Path (Get-AppFolder $missingTestDrive $missingTestApps[0]) 'HYTE Nexus Setup 1.5.exe'))
    Check 'missing installers: a zip with one folder is unpacked into the app folder' (Test-Path -LiteralPath (Join-Path (Get-AppFolder $missingTestDrive $missingTestApps[1]) '3dmark-setup.exe'))
    Check 'missing installers: added apps leave the list' (@(Get-AppsWithoutInstaller $missingTestApps $missingTestDrive).Count -eq 0)
}
finally {
    Remove-Item -LiteralPath $missingTestDrive -Recurse -Force -ErrorAction SilentlyContinue
}

# A 1 x 1 PNG header is enough to check the .ico wrapper: 6-byte header, one entry, then the PNG.
$pngHeader = [byte[]](0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52, 0, 0, 0, 48, 0, 0, 1, 0, 8, 6, 0, 0, 0)
$iconBytes = ConvertTo-IcoBytes $pngHeader
Check 'start icons: PNG wrapped as a one-image .ico' ($iconBytes.Length -eq 22 + $pngHeader.Length -and $iconBytes[2] -eq 1 -and $iconBytes[4] -eq 1 -and $iconBytes[6] -eq 48 -and $iconBytes[7] -eq 0 -and [BitConverter]::ToUInt32($iconBytes, 18) -eq 22 -and $iconBytes[22] -eq 0x89)

$bootMenuText = Get-Content -LiteralPath (Join-Path $root 'boot/ventoy/ventoy.json') -Raw
$renamedBootMenu = Set-WindowsMenuName $bootMenuText 'Acme "Fast" Setup'
$renamedBootMenuValues = $renamedBootMenu | ConvertFrom-Json
Check 'boot menu: default Windows entry name' (($bootMenuText | ConvertFrom-Json).menu_alias[0].alias -eq 'Windows 11 Automated Setup')
Check 'boot menu: the Windows entry is renamed, quotes dropped, other entries kept' ($renamedBootMenuValues.menu_alias[0].alias -eq 'Acme Fast Setup' -and $renamedBootMenuValues.menu_alias[1].alias -eq 'Ubuntu 26.04 LTS')
Check 'boot menu: a blank name changes nothing' ((Set-WindowsMenuName $bootMenuText '  ') -eq $bootMenuText)
Check 'boot menu: branding.json default matches ventoy.json' ((Read-Json (Join-Path $pc 'config/branding.json')).bootMenuName -eq 'Windows 11 Automated Setup')

$startFolderNames = @((Read-Json (Join-Path $pc 'config/start-folders.json')).PSObject.Properties | ForEach-Object { $_.Value })
Check 'start folders: every game launcher setup installs has a place' (@(@('Battle.net', 'Epic Games Launcher', 'EA', 'Ubisoft Connect', 'GOG GALAXY', 'Riot Client', 'Xbox', 'Game Bar') | Where-Object { $startFolderNames -notcontains $_ }).Count -eq 0)
Check 'taskbar: File Explorer is pinned' ([bool](Select-String -LiteralPath (Join-Path $pc 'config/LayoutModification.xml') -SimpleMatch 'Microsoft.Windows.Explorer' -Quiet))
Check 'start: no pins' ([bool](Select-String -LiteralPath (Join-Path $pc 'Specialize.ps1') -SimpleMatch '{"pinnedList":[]}' -Quiet))

# Saving setup's progress: a crash part-way through a save must not lose it.
$savedStateFile = $script:StateFile
$savedLogPaths = @($script:LogDir, $script:LogFile)
$stateTestFolder = Join-Path ([IO.Path]::GetTempPath()) "pcsetup-state-$([guid]::NewGuid().ToString('N'))"
[void][IO.Directory]::CreateDirectory($stateTestFolder)

$script:StateFile = Join-Path $stateTestFolder 'state.json'
$script:LogDir = $stateTestFolder
$script:LogFile = Join-Path $stateTestFolder 'setup.log'

Check 'state: no file gives a new state' (@((Get-State).done).Count -eq 0)

Save-State ([pscustomobject]@{ done = @('collect') })
Save-State ([pscustomobject]@{ done = @('collect', 'network') })
Check 'state: the newest save is read back' (@((Get-State).done) -contains 'network')

Set-Content -LiteralPath $script:StateFile -Value '{ "done": [ "coll'
Check 'state: a half-written file falls back to the copy before it' ((@((Get-State).done) -join ',') -eq 'collect')

Set-Content -LiteralPath $script:StateFile -Value ''
Check 'state: an empty file falls back to the copy before it' ((@((Get-State).done) -join ',') -eq 'collect')

# A PC that already had Windows keeps its desktop files and its own Wi-Fi networks.
$savedExistingPCFile = $script:ExistingPCFile
$savedUserProfile = $env:USERPROFILE
$savedPublic = $env:PUBLIC

$script:ExistingPCFile = Join-Path $stateTestFolder 'existing-pc'
$env:USERPROFILE = Join-Path $stateTestFolder 'user'
$env:PUBLIC = Join-Path $stateTestFolder 'public'
$ownersFile = Join-Path (Join-Path $env:USERPROFILE 'Desktop') 'photos.txt'

[void][IO.Directory]::CreateDirectory((Split-Path -Parent $ownersFile))
Set-Content -LiteralPath $ownersFile -Value 'x'

# Stand-ins, so the test never touches this computer's Recycle Bin or Wi-Fi networks.
function Clear-RecycleBin {}

$script:SavedNetworks = @('Home', 'Shop', 'Stuck')

function Get-WifiProfileNames {

    $script:SavedNetworks

}

# Windows refuses to forget the network called Stuck.
function netsh.exe {

    $deletedName = $args[-1]
    $script:SavedNetworks = @($script:SavedNetworks | Where-Object { $_ -eq 'Stuck' -or "name=$_" -ne $deletedName })

}

Set-Content -LiteralPath $script:ExistingPCFile -Value ''
Clear-Desktops
Check 'existing PC: desktop files are kept' (Test-Path -LiteralPath $ownersFile)

Remove-Item -LiteralPath $script:ExistingPCFile
Clear-Desktops
Check 'new PC: the desktop is cleared' (-not (Test-Path -LiteralPath $ownersFile))

$networksNotForgotten = @(Remove-AllWifi -Keep @('Home'))
Check 'existing PC: only networks joined during setup are forgotten' ($script:SavedNetworks -contains 'Home' -and $script:SavedNetworks -notcontains 'Shop')
Check 'wifi: a network Windows would not forget is reported' (($networksNotForgotten -join ',') -eq 'Stuck')

Remove-Item -Path Function:\netsh.exe, Function:\Get-WifiProfileNames, Function:\Clear-RecycleBin
$script:ExistingPCFile = $savedExistingPCFile
$env:USERPROFILE = $savedUserProfile
$env:PUBLIC = $savedPublic
$script:StateFile = $savedStateFile
$script:LogDir, $script:LogFile = $savedLogPaths
Remove-Item -LiteralPath $stateTestFolder -Recurse -Force

# Functions and the step loop taken out of Main.ps1, which cannot be run whole off a PC being set up.
$mainSyntax = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $pc 'Main.ps1'), [ref]$null, [ref]$null)
$mainFunctions = @($mainSyntax.FindAll({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true))

. ([scriptblock]::Create(($mainFunctions | Where-Object { $_.Name -eq 'Get-KeepRegex' }).Extent.Text))

$apps = @(Read-Json (Join-Path $pc 'config/apps.json'))

function Get-Selection {

    [pscustomobject]@{ rgb = @('icue'); skipApps = @('ea') }

}

$keepRegex = Get-KeepRegex
Check 'startup: selected apps that must start with Windows are kept' ('FanControl' -match $keepRegex -and 'Riot Vanguard' -match $keepRegex -and 'Corsair iCUE' -match $keepRegex)
Check 'startup: apps that were not selected are not kept' ('EADesktop' -notmatch $keepRegex -and 'Razer' -notmatch $keepRegex)
Remove-Item -Path Function:\Get-Selection, Function:\Get-KeepRegex

# The checkbox for forgetting Wi-Fi, run in its own PowerShell scope with stand-ins for Windows' side of it.
$clearSetupWifi = ($mainFunctions | Where-Object { $_.Name -eq 'Clear-SetupWifi' }).Extent.Text
$wifiTest = {

    param($Selection, [string[]]$NotForgotten = @())

    . ([scriptblock]::Create($clearSetupWifi))

    $state = [pscustomobject]@{ failures = @(); wifiToKeep = 'Home' }
    $script:WifiKeepList = $null

    function Get-Selection { $Selection }
    function Write-Log {}
    function Add-Failure { $args[0].failures += $args[1] }

    function Remove-AllWifi {
        param($Keep)

        $script:WifiKeepList = $Keep
        $NotForgotten
    }

    # Twice, as when the last step fails part-way.
    Clear-SetupWifi
    Clear-SetupWifi

    [pscustomobject]@{ forgot = ($null -ne $script:WifiKeepList); keep = $script:WifiKeepList; failures = @($state.failures) }

}

Check 'wifi box: ticked forgets, keeping the networks from before setup' ((& $wifiTest ([pscustomobject]@{ forgetWifi = $true })).keep -contains 'Home')
Check 'wifi box: unticked keeps every network' (-not (& $wifiTest ([pscustomobject]@{ forgetWifi = $false })).forgot)
Check 'wifi box: a build from before the checkbox still forgets' ((& $wifiTest ([pscustomobject]@{ remember = $true })).forgot)
Check 'wifi box: a network left behind is listed once for review' (((& $wifiTest ([pscustomobject]@{ forgetWifi = $true }) @('Stuck')).failures -join ',') -eq 'Wi-Fi network not forgotten: Stuck')

# The step loop, run in its own PowerShell scope with stand-ins for everything a step uses.
$stepLoop = ($mainSyntax.FindAll({ param($node) $node -is [System.Management.Automation.Language.ForEachStatementAst] -and $node.Variable.VariablePath.UserPath -eq 'step' }, $true) | Select-Object -First 1).Extent.Text
$loopTest = {

    param($StepLoop, [bool]$Fails)

    $state = [pscustomobject]@{ done = @(); postPasses = 0 }
    $script:cleanedUp = $false
    $script:forgotWifi = $false
    $stepNumber = 0

    $steps = @(@{ id = 'finish'; title = 'Final cleanup'; run = {
                if ($Fails) {
                    throw 'USB unplugged'
                }
            } })

    function Set-Status {}
    function Save-State {}
    function Add-Failure {}
    function Complete-Setup { $script:cleanedUp = $true }
    function Clear-SetupWifi { $script:forgotWifi = $true }

    # The message box is taken out, because it would wait for a click.
    . ([scriptblock]::Create(($StepLoop -replace '\[void\]\[Windows\.MessageBox\][^\r\n]*', '')))

    [pscustomobject]@{ cleanedUp = $script:cleanedUp; forgotWifi = $script:forgotWifi; done = @($state.done) }

}

$failedFinish = & $loopTest $stepLoop $true
Check 'finish: a failed last step still cleans up and is not marked done' ($failedFinish.cleanedUp -and $failedFinish.done -notcontains 'finish')
Check 'finish: a failed last step still forgets Wi-Fi' $failedFinish.forgotWifi
Check 'finish: a successful last step is marked done' ((& $loopTest $stepLoop $false).done -contains 'finish')

# A space after a comma in an unquoted argument splits it into several, which nvidia-smi refuses.
Check 'nvidia-smi: no spaces after commas in its arguments' (-not (Select-String -Path (Join-Path $pc 'lib/*.ps1') -Pattern '--(query-gpu|format)=[^''"|]*, '))

# The Python build scripts have their own tests (tests/test_*.py). They need Python 3; without it they are skipped with a note, since the Windows setup scripts don't use Python.
$pythonCommand = Get-Command python3 -ErrorAction SilentlyContinue

if ($pythonCommand) {

    & $pythonCommand.Source -m unittest discover -s $PSScriptRoot -p 'test_*.py'
    Check 'python: build script tests pass' ($LASTEXITCODE -eq 0)
}
else {
    Write-Host 'note: python3 not found, so the Python build script tests were skipped'
}

# The Windows drive builder has its own tests, with stand-ins for Windows' disk commands, so they run here too.
& (Join-Path $PSScriptRoot 'make-usb-tests.ps1')
$fail += $LASTEXITCODE

Write-Host "failures: $fail"
exit $fail