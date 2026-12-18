# Hardware detection. The Get-*Match / Normalize functions are pure so they can be unit-tested off Windows.

function Get-NameTokens {

    param([string]$Name)

    $cleanName = $Name.ToUpperInvariant() -replace '\(.*?\)', ' '
    $cleanName = $cleanName -replace 'ASUSTEK COMPUTER INC\.?|MICRO-STAR INTERNATIONAL CO\.?,? ?LTD\.?|GIGABYTE TECHNOLOGY CO\.?,? ?LTD\.?|ASROCK|\bASUS\b|\bMSI\b|\bGIGABYTE\b', ' '
    $cleanName = $cleanName -replace 'DDR5', ' DDR5 ' -replace 'WI-FI', 'WIFI'
    
    return @(($cleanName -split '[^A-Z0-9-]+') | Where-Object { $_ -and $_ -ne '-' } | Select-Object -Unique)
}

function Get-VendorKey {

    param([string]$Manufacturer)

    switch -Regex ($Manufacturer) {
        'ASUS' { return 'ASUS' }
        'Micro-Star|^MSI' { return 'MSI' }
        'GIGABYTE' { return 'GIGABYTE' }
        'ASRock' { return 'ASROCK' }
        'NZXT' { return 'NZXT' }
        'Acer' { return 'ACER' }
    }

    return ''
}

# Best catalog entry for a board and its score (shared words / all words, 0..1).
function Get-BoardBest {

    param([string]$Manufacturer, [string]$Product, $Catalog)

    $vendor = Get-VendorKey $Manufacturer
    $want = Get-NameTokens $Product
    $best = $null
    $bestScore = 0.0

    foreach ($board in $Catalog) {

        if ($board.empty) {
            continue
        }

        if ($vendor -and $board.vendor -ne $vendor) {
            continue
        }

        $have = Get-NameTokens $board.name
        $common = @($want | Where-Object { $have -contains $_ }).Count
        $union = @($want + $have | Select-Object -Unique).Count

        if ($union -eq 0) {
            continue
        }

        $score = $common / $union

        # On a tied score, the folder with more driver packages wins.
        if ($score -gt $bestScore -or ($score -eq $bestScore -and $best -and $board.itemCount -gt $best.itemCount)) {
            $best = $board
            $bestScore = $score
        }

    }

    return @{ board = $best; score = $bestScore }
}

# Returns the best catalog entry, or $null when nothing scores at least 0.6.
function Get-BoardMatch {

    param([string]$Manufacturer, [string]$Product, $Catalog)

    $best = Get-BoardBest $Manufacturer $Product $Catalog

    if ($best.score -ge 0.6) {
        return $best.board
    }

    return $null
}

function Get-GpuVendor {

    # Discrete card wins over integrated graphics.
    param($Controllers)

    $found = @()

    foreach ($controller in $Controllers) {

        $id = [string]$controller.PNPDeviceID
        $name = [string]$controller.Name

        if ($id -match 'VEN_10DE') {
            $found += 'NVIDIA'
        }
        elseif ($id -match 'VEN_1002' -and $name -notmatch '^AMD Radeon(\(TM\))? Graphics$') {
            $found += 'AMD'
        }
        elseif ($id -match 'VEN_8086' -and $name -match 'Arc') {
            $found += 'INTEL'
        }
    }

    if ($found -contains 'NVIDIA') {
        return 'NVIDIA'
    }

    if ($found -contains 'AMD') {
        return 'AMD'
    }

    if ($found -contains 'INTEL') {
        return 'INTEL'
    }

    return 'NONE'
}

# RGB software suggested by the hardware. Returns @(@{ app; why }), one entry per rule hit.
function Get-RgbDetails {

    param([string[]]$UsbIds, [string]$BoardVendor, [string[]]$RamParts, $Rules)

    $hits = New-Object System.Collections.ArrayList

    foreach ($rule in @($Rules.usb)) {
        # The matched device's ID goes in the reason, so a wrong suggestion can be traced to the device that caused it.
        $matchedId = @($UsbIds | Where-Object { $_ -match "VID_$($rule.vid)" }) | Select-Object -First 1

        if ($matchedId) {
            [void]$hits.Add(@{ app = $rule.app; why = "$($rule.why) ($((([string]$matchedId) -split '\\')[1]))" })
        }
    }

    foreach ($rule in @($Rules.board)) {
        if ($rule.vendor -eq $BoardVendor) {
            [void]$hits.Add(@{ app = $rule.app; why = $rule.why })
        }
    }

    foreach ($rule in @($Rules.ram)) {
        if ($RamParts | Where-Object { $_ -match $rule.regex }) {
            [void]$hits.Add(@{ app = $rule.app; why = $rule.why })
        }
    }

    return @($hits)

}

function Get-RgbSuggestions {

    param([string[]]$UsbIds, [string]$BoardVendor, [string[]]$RamParts, $Rules)

    return @(Get-RgbDetails $UsbIds $BoardVendor $RamParts $Rules | ForEach-Object { $_.app } | Select-Object -Unique)

}

# app id -> "reason; reason" for the setup window.
function Get-RgbReasons {

    param([string[]]$UsbIds, [string]$BoardVendor, [string[]]$RamParts, $Rules)

    $reasons = @{}

    foreach ($hit in (Get-RgbDetails $UsbIds $BoardVendor $RamParts $Rules)) {
        if ($reasons.ContainsKey($hit.app)) {
            if ($reasons[$hit.app] -notmatch [regex]::Escape($hit.why)) {
                $reasons[$hit.app] += "; $($hit.why)"
            }
        }
        else {
            $reasons[$hit.app] = $hit.why
        }
    }

    return $reasons

}

# Build health checks. The parsers are pure so they can be tested off Windows.

# Rated speed (MT/s) from a RAM part number, 0 when it cannot be read.
function Get-RamRatedSpeed {

    param([string]$Part)

    $partNumber = ([string]$Part).Trim().ToUpperInvariant()

    if (-not $partNumber) {
        return 0
    }

    if ($partNumber -match '^F[3-6]-(\d{4})') {
        return [int]$Matches[1]
    }                  # G.Skill F5-6000J3038F16G

    if ($partNumber -match '^KF[3-6](\d{2})C') {
        return [int]$Matches[1] * 100
    }           # Kingston KF560C30-16

    if ($partNumber -match '^(CP|CT|BL)\d+G(\d{2})C') {
        return [int]$Matches[2] * 100
    }    # Crucial CP16G60C36U5B

    $known = '2133|2400|2666|2933|3000|3200|3466|3600|3733|3866|4000|4133|4266|4400|4600|4800|5200|5600|6000|6200|6400|6600|6800|7000|7200|7600|8000|8200|8400'
    
    if ($partNumber -match "(?<![0-9])($known)(?![0-9])") {
        return [int]$Matches[1]
    }      # Corsair, TeamGroup and most others
    
    return 0

}

# Modules: @(@{ part; configured; type }) with type 26 = DDR4, 34 = DDR5. Returns warning text or $null.
function Get-RamWarning {

    param($Modules)

    $mods = @($Modules | Where-Object { $_.configured -gt 0 })

    if (-not $mods.Count) {
        return $null
    }
    
    $configured = (@($mods | ForEach-Object { [int]$_.configured }) | Measure-Object -Minimum).Minimum
    $rated = (@($mods | ForEach-Object { Get-RamRatedSpeed $_.part }) | Measure-Object -Maximum).Maximum
    
    if ($rated -gt 0 -and $configured -lt ($rated - 100)) {
        return "RAM runs at $configured MT/s but is rated $rated MT/s. Turn on EXPO or XMP in the BIOS."
    }
    
    if ($rated -eq 0) {
        
        $ddr5 = @($mods | Where-Object { $_.type -eq 34 }).Count -gt 0

        if ($ddr5 -and $configured -le 4800) {
            return "DDR5 runs at $configured MT/s, the default speed. EXPO or XMP is probably off in the BIOS."
        }
        
        $ddr4 = @($mods | Where-Object { $_.type -eq 26 }).Count -gt 0

        if ($ddr4 -and $configured -le 2666) {
            return "DDR4 runs at $configured MT/s, the default speed. XMP is probably off in the BIOS."
        }
    
    }
    
    return $null

}

# Comparable BIOS version from a version string or a BIOS file/folder name. Returns @{ num; tail } or $null.
function Get-BiosKey {

    param([string]$Text, [string]$Vendor)

    $biosText = ([string]$Text).Trim()

    switch ($Vendor) {

        'ASUS' {
            $yearMatches = [regex]::Matches($biosText, '(?<![0-9])([0-9]{4})(?![0-9])')

            if ($yearMatches.Count) {
                return @{ num = [int]$yearMatches[$yearMatches.Count - 1].Value; tail = '' }
            }
        }
        'GIGABYTE' {
            if ($biosText -match '(?i)(?:^|_)F([0-9]+)([A-Z]?)(?:_N)?(?:\.[A-Z0-9]+)?$') {
                return @{ num = [int]$Matches[1]; tail = $Matches[2].ToUpperInvariant() }
            }
        }
        'MSI' {
            if ($biosText -match '(?i)^7[A-Z0-9]{3}v([0-9A-Z]{2,3})$') {
                return @{ num = 0; tail = $Matches[1].ToUpperInvariant() }
            }

            if ($biosText -match '^([0-9A-Z])\.([0-9A-Z])([0-9A-Z]?)') {
                return @{ num = 0; tail = ($Matches[1] + $Matches[2] + $Matches[3]).ToUpperInvariant() }
            }
        }

    }

    return $null

}

function Compare-BiosKey {

    param($FirstKey, $SecondKey)   # -1, 0, 1

    if ($FirstKey.num -ne $SecondKey.num) {
        return [math]::Sign($FirstKey.num - $SecondKey.num)
    }

    $ta = [string]$FirstKey.tail
    $tb = [string]$SecondKey.tail

    if ($ta.Length -ne $tb.Length) {
        $tailLength = [math]::Max($ta.Length, $tb.Length)
        $ta = $ta.PadRight($tailLength, '0')
        $tb = $tb.PadRight($tailLength, '0')
    }
    
    return [math]::Sign([string]::CompareOrdinal($ta, $tb))
    
}

# Current BIOS against BIOS files in the board folder. Returns warning text, or $null when current or unknown.
function Get-BiosWarning {

    param([string]$Current, [string]$Vendor, [string[]]$FolderNames)

    $cur = Get-BiosKey $Current $Vendor

    if (-not $cur) {
        return $null
    }

    $newest = $null
    $newestName = ''

    foreach ($folderName in @($FolderNames | Where-Object { $_ -match '(?i)bios|^7[A-Z0-9]{3}v|-ASUS-[0-9]{4}$|^[A-Z0-9-]+-[0-9]{4}$' })) {

        $base = $folderName -replace '(?i)\.(zip|rar|7z|cap|exe)$', ''
        $folderKey = Get-BiosKey $base $Vendor

        if ($folderKey -and (-not $newest -or (Compare-BiosKey $folderKey $newest) -gt 0)) {
            $newest = $folderKey
            $newestName = $folderName
        }

    }

    if ($newest -and (Compare-BiosKey $newest $cur) -gt 0) {
        return "BIOS $Current is older than the one in the board folder ($newestName). Consider updating it."
    }
    
    return $null

}

# Live checks on this PC. Returns @{ ram; secureBoot; tpm; gpuLink; bios } (text or $null each).
function Get-PlatformWarnings {

    param($Hw)

    $warnings = @{}
    $warnings.ram = Get-RamWarning $Hw.ramModules

    try {
        $sb = Confirm-SecureBootUEFI -ErrorAction Stop

        if (-not $sb) {
            $warnings.secureBoot = 'Secure Boot is off. Turn it on in the BIOS.'
        }
    }
    catch {
        $warnings.secureBoot = 'Secure Boot could not be checked (legacy/CSM boot?). Check the BIOS.'
    }

    try {
        $tpm = Get-Tpm -ErrorAction Stop

        if (-not $tpm.TpmPresent) {
            $warnings.tpm = 'TPM is off. Turn on fTPM / PTT in the BIOS.'
        }
        elseif (-not $tpm.TpmReady) {
            $warnings.tpm = 'TPM is present but not ready.'
        }
    }
    catch {
        $warnings.tpm = 'TPM could not be checked.'
    }
   
    foreach ($gpuDevice in @($Hw.gpuDevices)) {

        try {
            $cur = (Get-PnpDeviceProperty -InstanceId $gpuDevice.id -KeyName 'DEVPKEY_PciDevice_CurrentLinkWidth' -ErrorAction Stop).Data
            $max = (Get-PnpDeviceProperty -InstanceId $gpuDevice.id -KeyName 'DEVPKEY_PciDevice_MaxLinkWidth' -ErrorAction Stop).Data

            if ($cur -and $max -and [int]$cur -lt [int]$max) {
                $warnings.gpuLink = "$($gpuDevice.name) runs at PCIe x$cur but supports x$max. Check it is in the top slot and fully seated."
            }
        
        } 
        
        catch { }
    }

    return $warnings

}

function Get-HardwareReport {

    $bb = Get-CimInstance Win32_BaseBoard
    $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
    $vid = Get-CimInstance Win32_VideoController
    $usb = @(Get-CimInstance Win32_PnPEntity -Filter "PNPDeviceID LIKE 'USB%'" | ForEach-Object { $_.PNPDeviceID })
    $mem = @(Get-CimInstance Win32_PhysicalMemory)
    $ram = @($mem | ForEach-Object { ([string]$_.PartNumber).Trim() })
    $bios = Get-CimInstance Win32_BIOS
    $disks = @(Get-Disk -ErrorAction SilentlyContinue)
    $phys = @(Get-PhysicalDisk -ErrorAction SilentlyContinue)
    $blank = @($disks | Where-Object { $_.PartitionStyle -eq 'RAW' -and $_.BusType -ne 'USB' -and -not $_.IsBoot -and -not $_.IsSystem -and $_.Size -gt 0 })
    
    # Driver and tool choices key off the CPU maker.
    $cpuVendor = if ($cpu.Manufacturer -match 'AMD') {
        'AMD'
    }
    else {
        'INTEL'
    }

    [pscustomobject]@{

        boardMaker  = [string]$bb.Manufacturer
        boardName   = [string]$bb.Product

        cpuName     = ([string]$cpu.Name).Trim()
        cpuVendor   = $cpuVendor

        gpuVendor   = Get-GpuVendor $vid
        gpuNames    = @($vid | ForEach-Object { $_.Name })
        gpuDevices  = @($vid | Where-Object { [string]$_.PNPDeviceID -match 'VEN_10DE|VEN_1002|VEN_8086' -and [string]$_.Name -notmatch '^AMD Radeon(\(TM\))? Graphics$|UHD|Iris' } | ForEach-Object { @{ id = [string]$_.PNPDeviceID; name = [string]$_.Name } })


        usbIds      = $usb

        ramParts    = $ram
        ramModules  = @($mem | ForEach-Object { @{ part = ([string]$_.PartNumber).Trim(); configured = [int]$_.ConfiguredClockSpeed; type = [int]$_.SMBIOSMemoryType } })
        ramGB       = [math]::Round((($mem | Measure-Object Capacity -Sum).Sum) / 1GB)
        
        biosVersion = ([string]$bios.SMBIOSBIOSVersion).Trim()
        
        samsung     = [bool]($phys | Where-Object { $_.FriendlyName -match 'Samsung' -and $_.BusType -eq 'NVMe' })
        
        blankDisks  = @($blank | ForEach-Object { [pscustomobject]@{ number = $_.Number; name = $_.FriendlyName; gb = [math]::Round($_.Size / 1GB) } })
    
    }

}

function Get-ProblemDevices {

    $devices = @(Get-CimInstance Win32_PnPEntity | Where-Object { $_.ConfigManagerErrorCode -ne 0 } | ForEach-Object { [pscustomobject]@{ name = [string]$_.Name; code = [int]$_.ConfigManagerErrorCode; id = [string]$_.PNPDeviceID } })
    $gpus = @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'OK' } | ForEach-Object { [string]$_.Name })
    
    return @(Select-ProblemDevices -Devices $devices -WorkingGpus $gpus)
}

# What Device Manager's error codes mean.
$script:DeviceErrorMeanings = @{
    1 = 'it is not set up correctly'
    3 = 'its driver may be damaged'
    10 = 'it could not start'
    12 = 'it needs resources another device is using'
    14 = 'it needs a restart to work'
    18 = 'its driver needs to be installed again'
    19 = 'its settings in Windows are damaged'
    22 = 'it is turned off in Device Manager'
    24 = 'it is missing or not working'
    28 = 'it has no driver'
    29 = 'it is turned off in the BIOS'
    31 = 'Windows could not load its driver'
    32 = 'its driver is turned off'
    37 = 'its driver failed to start'
    39 = 'its driver is damaged or missing'
    43 = 'it reported a problem and Windows stopped it'
    45 = 'it is not connected'
    48 = 'Windows blocked its driver'
    52 = 'Windows could not verify its driver''s signature'
}

# Describes a device with a problem: its name, Windows' error code and what it means, and its hardware ID, which finds the right driver in a web search.
function Format-DeviceProblem {

    param($Device)

    # A device with no driver often has no name either.
    $deviceName = if ($Device.name) {
        $Device.name
    }
    else {
        'Unknown device'
    }

    $meaning = if ($script:DeviceErrorMeanings.ContainsKey([int]$Device.code)) {
        ": $($script:DeviceErrorMeanings[[int]$Device.code])"
    }
    else {
        ''
    }

    $hardwareId = if ($Device.id) {
        ". Hardware ID: $($Device.id)"
    }
    else {
        ''
    }

    return "$deviceName (code $($Device.code)$meaning)$hardwareId"

}

# "Microsoft Basic Display Adapter (code 10)" next to a working graphics card (seen on a real build: Ryzen 7 9850X3D with an RTX 5080) is usually the CPU's built-in graphics with no driver of its own, or Windows' fallback driver left over. It doesn't affect a PC whose graphics card works, so it only counts when no real graphics driver is working. Pure, so it is unit-tested.
function Select-ProblemDevices {

    param($Devices, [string[]]$WorkingGpus = @())

    $realGpu = @($WorkingGpus | Where-Object { $_ -and $_ -notmatch '^Microsoft Basic' }).Count -gt 0

    @($Devices | Where-Object { $_ -and -not ($realGpu -and $_.name -match '^Microsoft Basic (Display Adapter|Render Driver)$') } |
        ForEach-Object { Format-DeviceProblem $_ })

}