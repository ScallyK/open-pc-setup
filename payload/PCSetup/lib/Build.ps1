
# Build quality and customer handoff: stress test, serial numbers, your branding in Windows, driver updates policy, factory restore point, handoff sheet (PDF) and the order log.
# Windows PowerShell 5.1 compatible; keep this file ASCII.
# Test-StressResult, ConvertTo-CsvField, ConvertTo-HtmlText and Get-HandoffHtml are pure so they can be unit-tested off Windows.

function ConvertTo-HtmlText {

    param([string]$Text)

    return [System.Net.WebUtility]::HtmlEncode([string]$Text)

}

function ConvertTo-CsvField {

    param([string]$Value)
    $fieldText = [string]$Value -replace "`r?`n", ' '

    # Excel runs cells starting with = + - @ as formulas; a leading apostrophe keeps them as text.
    if ($fieldText -match '^[=+\-@\t\r]' -and $fieldText -notmatch '^-?\d+(\.\d+)?$') {
        $fieldText = "'" + $fieldText
    }

    if ($fieldText -match '[",]' -or $fieldText -ne $fieldText.Trim()) {
        return '"' + ($fieldText -replace '"', '""') + '"'
    }

    return $fieldText

}

function Get-Median {

    param([double[]]$Values)

    $sorted = @($Values | Sort-Object)

    if ($sorted.Count -eq 0) {
        return $null
    }

    if ($sorted.Count % 2) {
        return $sorted[[int][math]::Floor($sorted.Count / 2)]
    }

    return ($sorted[$sorted.Count / 2 - 1] + $sorted[$sorted.Count / 2]) / 2

}

# Pass/fail from what was measured. Perf is '% Processor Performance' sampled every 10 s.
# Fails on: y-cruncher reporting an error, hardware (WHEA) errors, or clocks dropping by more than ClockDropFail while the CPU is below its
# temperature limit. Heat alone (95 C and up, with the clocks it costs) is only a warning, so it does not hold back the build sheet.
function Test-StressResult {

    param([double[]]$Perf, [double[]]$Temps, [string]$LogText, [int]$WheaCount, [double]$ClockDropFail = 0.15, [double]$TempWarnC = 90, [int]$ExitCode = 0, [bool]$TimedOut = $false,
        [double[]]$CpuTemps = @(), [double]$CpuTempWarnC = 95)

    $lines = New-Object System.Collections.ArrayList
    $fail = $false

    # Only the part after the settings menu counts: the menu has a "Stop on Error: Enabled" line.
    $runStart = ([string]$LogText).IndexOf('Allocating Memory')

    if ($runStart -ge 0) {
        $LogText = ([string]$LogText).Substring($runStart)
    }

    $passedTests = ([regex]::Matches([string]$LogText, '(?i)\bpassed\b')).Count
    $errs = @(([string]$LogText -split "`r?`n") | Where-Object { $_ -match '(?i)\b(failed|error|errors|mismatch|unstable)\b' -and $_ -notmatch '(?i)\b0 errors?\b|error[- ]?(detect|check|correct)' })
    
    if ($errs.Count) {
        $fail = $true
        [void]$lines.Add("FAIL y-cruncher reported an error ($($errs.Count) line(s) in its log): $(($errs | Select-Object -First 5 | ForEach-Object { $_.Trim() }) -join ' | ')")
    }
    elseif ($passedTests -eq 0) {
        $fail = $true
        [void]$lines.Add("FAIL y-cruncher did not report any passed tests (it may have crashed). Exit code: $(Format-ErrorCode $ExitCode)")
    }
    else {
        [void]$lines.Add("y-cruncher: $passedTests test(s) passed, no errors")
    }

    if ($TimedOut) {
        [void]$lines.Add('Note: y-cruncher ran past its time limit and was stopped')
    }

    if ($WheaCount -gt 0) {
        $fail = $true
        [void]$lines.Add("FAIL $WheaCount hardware error(s) logged by Windows (WHEA) during the test")
    }
    
    # Real CPU temperature (LibreHardwareMonitor) when available; the ACPI zone is only a motherboard estimate.
    $ct = @($CpuTemps | Where-Object { $_ -gt 0 -and $_ -lt 150 })
    $tempSamples = @($Temps | Where-Object { $_ -gt 0 -and $_ -lt 150 })
    $cpuMax = $null
    $acpiMax = $null

    if ($ct.Count) {
        $cpuMax = ($ct | Measure-Object -Maximum).Maximum
    }

    if ($tempSamples.Count) {
        $acpiMax = ($tempSamples | Measure-Object -Maximum).Maximum
    }

    # y-cruncher's BKT and BBP tests are the heaviest load a CPU will ever see, and a modern CPU is meant to run at its
    # temperature limit (95 C and up) under them, lowering its clocks to stay there. That worst case is reported, but it is not a failure.
    $atTempLimit = if ($null -ne $cpuMax) {
        $cpuMax -ge $CpuTempWarnC
    }
    else {
        ($null -ne $acpiMax) -and ($acpiMax -ge $TempWarnC)
    }

    $perfSamples = @($Perf | Where-Object { $_ -gt 0 })

    if ($perfSamples.Count -ge 12) {

        $early = Get-Median @($perfSamples | Select-Object -Skip 3 -First 9)
        $late = Get-Median @($perfSamples | Select-Object -Last 9)

        $drop = if ($early -gt 0) {
            ($early - $late) / $early
        }
        else {
            0
        }

        $txt = 'CPU clocks: {0:N0}% of base early, {1:N0}% at the end' -f $early, $late

        if ($drop -gt $ClockDropFail -and $atTempLimit) {
            [void]$lines.Add("WARNING $txt (dropped $([math]::Round($drop * 100))%) while the CPU was at its temperature limit. Normal under y-cruncher's BKT and BBP, the worst-case load; check the cooler only if games or everyday use run this hot")
        }
        elseif ($drop -gt $ClockDropFail) {
            $fail = $true
            [void]$lines.Add("FAIL $txt (dropped $([math]::Round($drop * 100))%). This is probably thermal throttling, so check the cooler mount, paste and fans")
        }
        else {
            [void]$lines.Add("$txt (steady)")
        }
    }

    else { 
        [void]$lines.Add('CPU clocks: not enough samples to judge throttling') 
    }

    if ($null -ne $cpuMax) {

        $tl = 'Highest CPU temperature: {0:N0} C' -f $cpuMax

        if ($atTempLimit) {
            $tl += ' - WARNING: at the CPU limit. Expected under y-cruncher''s BKT and BBP (the worst case); if games or everyday use also reach it, check the cooler mount, paste and fan curve'
        }

        [void]$lines.Add($tl)

    }

    elseif ($null -ne $acpiMax) {

        $tl = 'Highest motherboard (ACPI) temperature: {0:N0} C' -f $acpiMax

        if ($atTempLimit) {
            $tl += ' - WARNING: high. Confirm the CPU temperature in HWMonitor'
        }

        [void]$lines.Add($tl)

    }

    return [pscustomobject]@{ passed = (-not $fail); lines = @($lines) }

}

function Find-YCruncher {

    param([string]$UsbRoot)

    if (-not $UsbRoot) {
        return $null
    }

    Get-ChildItem -LiteralPath (Join-Path $UsbRoot 'Tools\y-cruncher') -Recurse -Filter 'y-cruncher.exe' -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -notlike '._*' } | Select-Object -First 1

}

function Get-AcpiTempC {

    try {

        $zones = @(Get-CimInstance Win32_PerfFormattedData_Counters_ThermalZoneInformation -ErrorAction Stop)
        $zoneTemps = @($zones | ForEach-Object {
            if ($_.HighPrecisionTemperature) {
                $_.HighPrecisionTemperature / 10 - 273.15
            }
            elseif ($_.Temperature) {
                $_.Temperature - 273.15
            }
        })

        if ($zoneTemps.Count) {
            return [math]::Round(($zoneTemps | Measure-Object -Maximum).Maximum, 1)
        }

    }

    catch {}

    return $null

}

function Get-CpuPerfPercent {

    try {
        return [math]::Round((Get-Counter '\Processor Information(_Total)\% Processor Performance' -ErrorAction Stop).CounterSamples[0].CookedValue, 1)
    }
    catch {
        return $null
    }
}

function Get-NvidiaStatus {

    $smi = Join-Path $env:SystemRoot 'System32\nvidia-smi.exe'

    if (-not (Test-Path $smi)) {
        return $null
    }

    try {
        $smiOutput = & $smi '--query-gpu=name,temperature.gpu,driver_version' '--format=csv,noheader,nounits' 2>$null | Select-Object -First 1

        if ($smiOutput) {
            $smiFields = $smiOutput -split ',\s*'
            return [pscustomobject]@{ name = $smiFields[0]; tempC = $smiFields[1]; driver = $smiFields[2] }
        }
    }

    catch {}

    return $null

}

# Short CPU score (y-cruncher Pi), then the CPU + RAM stress test. Returns @{ ran; passed; lines; benchSeconds; benchSize }.
function Invoke-StressTest {

    param([string]$UsbRoot, [int]$Minutes = 10, [double]$ClockDropFail = 0.15, [double]$TempWarnC = 90, [double]$CpuTempWarnC = 95, [scriptblock]$OnProgress)
    
    $result = [ordered]@{ ran = $false; missing = $false; passed = $false; minutes = $Minutes; lines = @(); benchSeconds = $null; benchSize = ''; cpuMaxC = $null }
    $exe = Find-YCruncher $UsbRoot
    
    if (-not $exe) {
        $result.missing = $true
        $result.lines = @('CPU stress test skipped because y-cruncher is not on the USB (Tools\y-cruncher). See docs/TOOLS.md')
        return [pscustomobject]$result
    }

    $dir = Join-Path $script:Work 'ycruncher'
    & robocopy.exe $exe.DirectoryName $dir /E /XF '._*' /NFL /NDL /NJH /NJS /NP | Out-Null
    $yc = Join-Path $dir 'y-cruncher.exe'
    $ramGB = [math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB)
    
    # Score run: 1 billion digits needs about 4.7 GB, so smaller machines use 500 million.
    $size = if ($ramGB -ge 16) {
        '1b'
    }
    else {
        '500m'
    }
    
    if ($OnProgress) {
        & $OnProgress "CPU score (y-cruncher Pi $size)"
    }
    
    $blog = Join-Path $script:LogDir 'ycruncher-bench.txt'
    
    Remove-Item -LiteralPath $blog -ErrorAction SilentlyContinue
    
    [void](Invoke-Installer -File $yc -Arguments "skip-warnings pause:-2 colors:0 priority:0 logfile:`"$blog`" bench $size" -TimeoutMinutes 15)

    $bt = if (Test-Path $blog) {
        Get-Content -LiteralPath $blog -Raw
    }
    else {
        ''
    }

    $timeMatch = [regex]::Match($bt, 'Total Computation Time:\s*([\d.]+)\s*seconds')
    
    if ($timeMatch.Success) {
        $result.benchSeconds = [double]$timeMatch.Groups[1].Value
        $result.benchSize = $size
    }

    $freeGB = (Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory / 1MB
    $mem = [string]::Format([Globalization.CultureInfo]::InvariantCulture, '{0:0.0}G', [math]::Max(1, $freeGB * 0.75))
    $slog = Join-Path $script:LogDir 'ycruncher-stress.txt'
    
    Remove-Item -LiteralPath $slog -ErrorAction SilentlyContinue
    $start = Get-Date
    $perf = New-Object System.Collections.ArrayList
    $temps = New-Object System.Collections.ArrayList
    $cpuTemps = New-Object System.Collections.ArrayList
    $timedOut = $false
    $code = -1
    
    try {
        # One pass runs each of y-cruncher's 8 tests for -D seconds (120 s each took 16 min), so -D fits the minutes.
        $per = [math]::Max(30, [math]::Floor($Minutes * 60 / 8))
        $ycArgs = "skip-warnings pause:-2 colors:0 priority:0 logfile:`"$slog`" stress -M:$mem -D:$per -TL:$($Minutes * 60)"
    
        Write-Log "RUN $yc $ycArgs"
        $stressProcess = Start-Process -FilePath $yc -WorkingDirectory $dir -ArgumentList $ycArgs -PassThru -WindowStyle Minimized
        $stressProcess.Handle | Out-Null
        $deadline = $start.AddMinutes($Minutes + 2)
    
        while (-not $stressProcess.WaitForExit(8000)) {
            $cpuPercent = Get-CpuPerfPercent

            if ($null -ne $cpuPercent) {
                [void]$perf.Add([double]$cpuPercent)
            }

            $acpiTemp = Get-AcpiTempC

            if ($null -ne $acpiTemp) {
                [void]$temps.Add([double]$acpiTemp)
            }

            $sr = Get-SensorReadings

            if ($sr -and $sr.cpu) {
                [void]$cpuTemps.Add([double]$sr.cpu)
            }

            $left = [math]::Max(0, [math]::Ceiling($Minutes - ((Get-Date) - $start).TotalMinutes))

            $msg = if ($left -gt 0) {
                "CPU and RAM stress test, about $left min left"
            }
            else {
                "CPU and RAM stress test: time is up, stopping it (by $($deadline.ToString('h:mm tt')) at the latest)"
            }
    
            if ($OnProgress) {
                & $OnProgress $msg
            }

            if ((Get-Date) -gt $deadline) {
                $timedOut = $true
                Write-Log "y-cruncher still running $Minutes min + 2 min after start; stopping it" 'WARN'
                Stop-ProcessTree $stressProcess $dir
                break
            }
    
        }

        if (-not $timedOut) {
            $code = $stressProcess.ExitCode
        }
    
        Stop-ProcessTree $null $dir   # a worker left behind by the launcher
    
    }
    catch { 
        Write-Log "Stress test could not start: $_" 'WARN'
        $result.lines = @("y-cruncher could not start: $_", "Program: $yc")
        return [pscustomobject]$result 
    }

    $result.ran = $true
    $whea = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WHEA-Logger'; StartTime = $start } -ErrorAction SilentlyContinue).Count

    $st = if (Test-Path $slog) {
        Get-Content -LiteralPath $slog -Raw
    }
    else {
        ''
    }

    $res = Test-StressResult -Perf @($perf) -Temps @($temps) -LogText $st -WheaCount $whea -ClockDropFail $ClockDropFail -TempWarnC $TempWarnC -ExitCode $code -TimedOut $timedOut -CpuTemps @($cpuTemps) -CpuTempWarnC $CpuTempWarnC
    $result.passed = $res.passed

    if ($cpuTemps.Count) {
        $result.cpuMaxC = [math]::Round(($cpuTemps | Measure-Object -Maximum).Maximum)
    }
    
    $verdict = if ($res.passed) {
        'PASSED'
    }
    else {
        'FAILED'
    }

    $result.lines = @("Stress test ($Minutes min, CPU and $mem RAM): $verdict") + @($res.lines)
    $nv = Get-NvidiaStatus
    
    if ($nv) {
        $result.lines += "GPU: $($nv.name), $($nv.tempC) C after the CPU test, driver $($nv.driver)"
    }
    
    Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
    
    return [pscustomobject]$result
}

# Crashes and hardware errors since Windows was installed: unexpected restarts (Kernel-Power 41) and WHEA errors.
function Get-StabilityEvents {

    $since = (Get-CimInstance Win32_OperatingSystem).InstallDate
    
    $kpEvents = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Power'; Id = 41; StartTime = $since } -ErrorAction SilentlyContinue)
    $whEvents = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WHEA-Logger'; StartTime = $since } -ErrorAction SilentlyContinue)

    $details = @()

    foreach ($restartEvent in @($kpEvents | Select-Object -First 10)) {

        # The event's first value is the blue screen's stop code, or 0 when there was none.
        $stopCode = [int64]$restartEvent.Properties[0].Value

        $cause = if ($stopCode) {
            'a blue screen with stop code 0x{0:X8}' -f $stopCode
        }
        else {
            'no blue screen, so power was lost, the PC locked up or the power button was held'
        }

        $details += "Unexpected restart at $($restartEvent.TimeCreated.ToString('yyyy-MM-dd HH:mm')): $cause"
    }

    foreach ($hardwareEvent in @($whEvents | Select-Object -First 10)) {
        $details += "Hardware error at $($hardwareEvent.TimeCreated.ToString('yyyy-MM-dd HH:mm')) (WHEA event $($hardwareEvent.Id)): $(([string]$hardwareEvent.Message -split "`r?`n")[0])"
    }
    
    return [pscustomobject]@{ crashes = $kpEvents.Count; whea = $whEvents.Count; details = $details }
}

# Best-effort read of the newest 3DMark result (a zip of XML files) for a score and stress-test stability.
function Get-3DMarkResult {

    param([string]$Folder = (Join-Path ([Environment]::GetFolderPath('MyDocuments')) '3DMark'))

    $resultFile = Get-ChildItem -LiteralPath $Folder -Recurse -Filter '*.3dmark-result' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending
    
    if (-not $resultFile) { 
        return $null 
    }

    try {
        Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction Stop
    }
    catch {
        return $null
    }
    
    $out = [ordered]@{ score = ''; scoreName = ''; stability = '' }
    
    foreach ($file in @($resultFile | Select-Object -First 10)) {

        try {

            $zip = [System.IO.Compression.ZipFile]::OpenRead($file.FullName)

            try {

                foreach ($zipEntry in $zip.Entries | Where-Object { $_.Name -like '*.xml' }) {

                    $sr = New-Object System.IO.StreamReader($zipEntry.Open())
                    $resultXml = $sr.ReadToEnd()
                    $sr.Close()

                    # Arielle.xml stores each value as <result><name>X</name>...<value>N</value>; rewrite it to <X>N so the tag patterns below match it too.
                    $resultXml = [regex]::Replace($resultXml, '(?is)<name>\s*(\w+)\s*</name>(?:(?!</?name>|</result>).)*?<value>', '<$1>')

                    if (-not $out.score) {
                        $scoreMatch = [regex]::Match($resultXml, '(?i)<(\w*SteelNomad\w*Graphics\w*Score|\w*SteelNomad\w*Score|\w*Graphics\w*Score)>\s*([\d.]+)\s*<')

                        if ($scoreMatch.Success) {
                            $out.score = [string][math]::Round([double]$scoreMatch.Groups[2].Value)
                            $out.scoreName = $scoreMatch.Groups[1].Value
                        }
                    }

                    if (-not $out.stability) {
                        $scoreMatch = [regex]::Match($resultXml, '(?i)<(\w*Stability\w*)>\s*([\d.]+)\s*<')

                        if ($scoreMatch.Success) {
                            $scoreValue = [double]$scoreMatch.Groups[2].Value

                            if ($scoreValue -le 1) {
                                $scoreValue *= 100
                            }

                            $out.stability = '{0:N1}%' -f $scoreValue
                        }
                    }

                }
                
            }
            finally {
                $zip.Dispose()
            }

        }
        catch {}

        if ($out.score -and $out.stability) {
            break
        }

    }

    if (-not $out.score -and -not $out.stability) { 
        return $null 
    }

    return [pscustomobject]$out

}

function Get-SerialNumbers {

    $clean = {
        param($rawValue)
        $trimmed = ([string]$rawValue).Trim()

        if ($trimmed -match '(?i)^(|0+|none|n/?a|default string|to be filled.*|system serial number|not specified|not applicable|0x0+|\[n/a\])$') {
            '(not reported)'
        }
        else {
            $trimmed
        }
    }
    $out = New-Object System.Collections.ArrayList
    $bb = Get-CimInstance Win32_BaseBoard -ErrorAction SilentlyContinue

    [void]$out.Add([pscustomobject]@{ item = "Motherboard ($(([string]$bb.Product).Trim()))"; serial = & $clean $bb.SerialNumber })
    
    foreach ($memoryModule in @(Get-CimInstance Win32_PhysicalMemory -ErrorAction SilentlyContinue)) {
        [void]$out.Add([pscustomobject]@{ item = "Memory $((([string]$memoryModule.DeviceLocator).Trim()) -replace '^DIMM_?', '') ($(([string]$memoryModule.PartNumber).Trim()))"; serial = & $clean $memoryModule.SerialNumber })
    }
    
    foreach ($disk in @(Get-PhysicalDisk -ErrorAction SilentlyContinue | Where-Object { $_.BusType -ne 'USB' })) {
        [void]$out.Add([pscustomobject]@{ item = "Drive $(([string]$disk.FriendlyName).Trim())"; serial = & $clean $disk.SerialNumber })
    }
    
    $smi = Join-Path $env:SystemRoot 'System32\nvidia-smi.exe'
    
    if (Test-Path $smi) {
        foreach ($smiLine in @(& $smi '--query-gpu=name,serial' '--format=csv,noheader' 2>$null)) {
            $smiFields = $smiLine -split ',\s*'
            [void]$out.Add([pscustomobject]@{ item = "GPU $($smiFields[0])"; serial = & $clean $smiFields[1] })
        }
    }
    
    return @($out)

}

# Company name, support details and logo in Settings > System > About.
function Set-OemInfo {

    param($Oem, [string]$LogoPath, [string]$Background = '#FFFFFF')
    
    $oemKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\OEMInformation'

    if (-not (Test-Path $oemKey)) {
        New-Item -Path $oemKey -Force | Out-Null
    }
    
    $map = @{ Manufacturer = $Oem.manufacturer; Model = $Oem.model; SupportPhone = $Oem.supportPhone; SupportHours = $Oem.supportHours; SupportURL = $Oem.supportUrl }
    
    foreach ($valueName in $map.Keys) {
        if ($map[$valueName]) {
            Set-ItemProperty -LiteralPath $oemKey -Name $valueName -Value ([string]$map[$valueName])
        }
    }
    
    if ($LogoPath -and (Test-Path $LogoPath)) {

        $dst = Join-Path $env:SystemRoot 'System32\oemlogo.bmp'

        # Windows wants a 120 x 120 BMP: the logo is scaled to fit on the theme background.
        Add-Type -AssemblyName System.Drawing
        
        $src = [System.Drawing.Image]::FromFile($LogoPath)
        
        try {
            $bmp = New-Object System.Drawing.Bitmap 120, 120
            $graphics = [System.Drawing.Graphics]::FromImage($bmp)
            $graphics.Clear([System.Drawing.ColorTranslator]::FromHtml($Background))
            $graphics.InterpolationMode = 'HighQualityBicubic'
            $scale = [math]::Min(112 / $src.Width, 112 / $src.Height)
            $scaledWidth = [int]($src.Width * $scale)
            $hh = [int]($src.Height * $scale)
            $graphics.DrawImage($src, [int]((120 - $scaledWidth) / 2), [int]((120 - $hh) / 2), $scaledWidth, $hh)
            $graphics.Dispose()
            $bmp.Save($dst, [System.Drawing.Imaging.ImageFormat]::Bmp)
            $bmp.Dispose()
        }
        finally {
            $src.Dispose()
        }

        Set-ItemProperty -LiteralPath $oemKey -Name 'Logo' -Value $dst

    }

    Write-Log "OEM information set: $($Oem.manufacturer) $($Oem.model)"

}

# Stops Windows Update from replacing the drivers setup installed. Returns $true when the policy reads back as set.
function Disable-WuDriverUpdates {

    $policyKey = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'

    if (-not (Test-Path $policyKey)) {
        New-Item -Path $policyKey -Force | Out-Null
    }

    Set-ItemProperty -LiteralPath $policyKey -Name 'ExcludeWUDriversInQualityUpdate' -Value 1 -Type DWord

    return ((Get-ItemProperty -LiteralPath $policyKey -ErrorAction SilentlyContinue).ExcludeWUDriversInQualityUpdate -eq 1)
}

# Restore point on C: named from branding.json (restorePointName). Returns a line for the report.
function New-FactoryRestorePoint {

    param([string]$Name = 'Factory setup')

    $sr = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore'

    try {

        Enable-ComputerRestore -Drive "$env:SystemDrive\" -ErrorAction Stop
        & vssadmin.exe resize shadowstorage /for=$env:SystemDrive /on=$env:SystemDrive /maxsize=5% 2>&1 | Out-Null

        # Windows allows one restore point per 24 hours unless this is 0.
        Set-ItemProperty -LiteralPath $sr -Name 'SystemRestorePointCreationFrequency' -Value 0 -Type DWord

        try {
            Checkpoint-Computer -Description $Name -RestorePointType MODIFY_SETTINGS -ErrorAction Stop
        }
        finally {
            Remove-ItemProperty -LiteralPath $sr -Name 'SystemRestorePointCreationFrequency' -ErrorAction SilentlyContinue
        }
        
        $rp = Get-ComputerRestorePoint -ErrorAction SilentlyContinue | Where-Object { $_.Description -eq $Name } | Select-Object -Last 1
        
        if ($rp) {
            return "Restore point: `"$Name`" created"
        }
        
        return 'Restore point: requested but not confirmed'
    }

    catch { 
        return "Restore point: FAILED ($_)" 
    }

}

# Drive as customers know it: "Samsung SSD 990 PRO 2TB", or "WD Blue SN580 (1 TB)" when the name has no size.
# Sizes use decimal units like the box does (2 TB), not the 1863 GB Windows shows.
function Format-DriveName {

    param([string]$Name, [double]$Bytes)
    $driveName = $Name.Trim()

    if ($driveName -match '(?i)[0-9]+ ?(GB|TB)\b' -or $Bytes -le 0) {
        return $driveName
    }
    
    $size = if ($Bytes -ge 0.95e12) {
        '{0:0.#} TB' -f ([math]::Round($Bytes / 1e12 * 2) / 2)
    }
    else {
        '{0:N0} GB' -f ([math]::Round($Bytes / 1e9 / 10) * 10)
    }
    
    return "$driveName ($size)"
}

# Everything the handoff sheet and order log need, gathered once at the end of setup.
function Get-BuildSummary {

    param($Selection, $State, [string]$Version)

    $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
    $bb = Get-CimInstance Win32_BaseBoard
    $mem = @(Get-CimInstance Win32_PhysicalMemory)

    # Graphics cards only: the CPU's built-in graphics would read as a second GPU on the sheet.
    $all = @(Get-CimInstance Win32_VideoController | Where-Object { [string]$_.PNPDeviceID -match '^PCI' })
    $gpus = @($all | Where-Object { [string]$_.Name -notmatch '^AMD Radeon(\(TM\))? Graphics$|UHD|Iris|Microsoft Basic' } | ForEach-Object { $_.Name })
    
    if (-not $gpus.Count) {
        $gpus = @($all | ForEach-Object { $_.Name })
    }

    $os = Get-CimInstance Win32_OperatingSystem
    $speed = ($mem | ForEach-Object { [int]$_.ConfiguredClockSpeed } | Measure-Object -Maximum).Maximum
    $type = switch ([int](@($mem)[0].SMBIOSMemoryType)) {
        34 { 'DDR5' }
        26 { 'DDR4' }
        default { 'RAM' }
    }
    $gb = [math]::Round((($mem | ForEach-Object { [double]$_.Capacity } | Measure-Object -Sum).Sum) / 1GB)
    $disks = @(Get-PhysicalDisk -ErrorAction SilentlyContinue | Where-Object { $_.BusType -ne 'USB' } | ForEach-Object { Format-DriveName ([string]$_.FriendlyName) ([double]$_.Size) })
    
    # For example "32 GB DDR5-6000 (2 x 16 GB)", or blank when Windows reports no memory modules.
    $ramText = if ($mem.Count) {
        '{0} GB {1}-{2} ({3} x {4} GB)' -f $gb, $type, $speed, $mem.Count, [math]::Round($gb / $mem.Count)
    }
    else {
        ''
    }

    $activationText = if ($State.activation) {
        [string]$State.activation
    }
    else {
        'not activated by setup'
    }

    return [pscustomobject]@{
        customer = [string]$Selection.customer; orderNo = [string]$Selection.orderNo; pcName = $env:COMPUTERNAME
        date = (Get-Date -Format 'yyyy-MM-dd'); version = $Version
        cpu = ([string]$cpu.Name).Trim(); board = ('{0} {1}' -f ([string]$bb.Manufacturer).Trim(), ([string]$bb.Product).Trim())
        gpu = ($gpus -join ' + '); ram = $ramText
        storage = ($disks -join '; '); windows = ('{0} ({1})' -f $os.Caption, $os.Version)
        activation = $activationText
    }

}

# Customer-facing names: "ASUSTeK COMPUTER INC." -> "ASUS", "Microsoft Windows 11 Home" -> "Windows 11 Home".
function ConvertTo-FriendlyName {

    param([string]$Text)

    $friendlyText = [string]$Text
    $friendlyText = $friendlyText -replace '(?i)ASUSTeK COMPUTER INC\.?', 'ASUS' -replace '(?i)Micro-Star International Co\.?,? ?Ltd\.?', 'MSI' -replace '(?i)Gigabyte Technology Co\.?,? ?Ltd\.?', 'Gigabyte'
    $friendlyText = $friendlyText -replace '(?i)^Microsoft\s+', '' -replace '\(R\)|\(TM\)', '' -replace '\s{2,}', ' '
    
    return $friendlyText.Trim()
}

function Get-HandoffHtml {

    param($Summary, $Stress, $Mark, $Serials, $Oem, [string]$LogoDataUri, [string]$QrScript, $Bench = $null)

    $escapeHtml = {
        param($rawText)
        ConvertTo-HtmlText $rawText
    }

    # Temperatures read as "82 C" in the data; the sheet prints a proper degree sign.
    $deg = {
        param($rawText)
        ([string](& $escapeHtml $rawText)) -replace '([0-9]) C\b', '$1&deg;C'
    }
    $row = {
        param($label, $cellValue, $cls)

        $classAttribute = if ($cls) {
            ' class="' + $cls + '"'
        }
        else {
            ''
        }

        '<tr><th>' + (& $escapeHtml $label) + '</th><td' + $classAttribute + '>' + $cellValue + '</td></tr>'
    }

    $win = ConvertTo-FriendlyName (([string]$Summary.windows) -replace '\s*\([0-9.]+\)\s*$', '')
    
    if ([string]$Summary.activation -match '^activated') {
        $win += ', activated'
    }
    
    $specs = @(@('Processor', (ConvertTo-FriendlyName $Summary.cpu)), @('Graphics', (ConvertTo-FriendlyName $Summary.gpu)), @('Motherboard', (ConvertTo-FriendlyName $Summary.board)),
        @('Memory', $Summary.ram), @('Storage', (([string]$Summary.storage) -replace '; ', ', ')), @('Windows', $win), @('PC name', $Summary.pcName))
    $specRows = ($specs | Where-Object { $_[1] } | ForEach-Object { & $row $_[0] (& $escapeHtml $_[1]) }) -join "`n"

    $tests = New-Object System.Collections.ArrayList
    $pass = {
        param($ok, $min)

        if ($ok) {
            "<span class=`"ok`">Passed</span> <span class=`"dim`">($min minutes)</span>"
        }
        else {
            '<span class="no">Not passed</span> <span class="dim">(see build report)</span>'
        }
    }
    
    if ($Stress -and $Stress.ran) {
        [void]$tests.Add(@('CPU and memory stress test', (& $pass $Stress.passed $Stress.minutes)))
    }

    if ($Bench -and $Bench.gpu -and $Bench.gpu.ran) {
        [void]$tests.Add(@('Graphics card stress test', (& $pass $Bench.gpu.passed $Bench.gpu.minutes)))
    }
    
    $temps = @()

    if ($Stress -and $Stress.cpuMaxC) {
        $temps += "CPU $($Stress.cpuMaxC) C"
    }

    if ($Bench -and $Bench.gpu -and $Bench.gpu.gpuMaxC) {
        $temps += "GPU $($Bench.gpu.gpuMaxC) C"
    }

    if ($temps.Count) {
        [void]$tests.Add(@('Peak temperatures', (& $deg ($temps -join ', '))))
    }
    
    if ($Bench -and $Bench.cinebench -and $Bench.cinebench.score) {
        [void]$tests.Add(@('Cinebench 2026 (multi-core)', (& $escapeHtml ([string]$Bench.cinebench.score))))
    }

    if ($Mark -and $Mark.score) {
        # Steel Nomad is the default test; any other 3DMark test gets a generic label.
        $markLabel = if ([string]$Mark.scoreName -match 'SteelNomad' -or -not $Mark.scoreName) {
            '3DMark Steel Nomad'
        }
        else {
            '3DMark graphics score'
        }

        [void]$tests.Add(@($markLabel, (& $escapeHtml ([string]$Mark.score))))
    }

    if ($Mark -and $Mark.stability) {
        [void]$tests.Add(@('3DMark stability', (& $escapeHtml ([string]$Mark.stability))))
    }

    if ($Bench -and $Bench.drivesOk -eq $true) {
        [void]$tests.Add(@('Drive health', '<span class="ok">Good</span> <span class="dim">(no wear or errors)</span>'))
    }

    if ($Bench -and $Bench.disk -and $Bench.disk.read) {
        [void]$tests.Add(@('SSD read / write', (& $escapeHtml ('{0:N0} / {1:N0} MB/s' -f $Bench.disk.read, $Bench.disk.write))))
    }

    if ($Stress -and $Stress.benchSeconds) {
        [void]$tests.Add(@("y-cruncher Pi ($($Stress.benchSize))", (& $escapeHtml ('{0:N2} s' -f $Stress.benchSeconds))))
    }
    
    $testRows = if ($tests.Count) {
        ($tests | ForEach-Object { & $row $_[0] $_[1] 'num' }) -join "`n"
    }
    else {
        '<tr><td colspan="2">Tested before delivery.</td></tr>'
    }

    $serialRows = (@($Serials) | ForEach-Object { '<div><span>' + (& $escapeHtml (ConvertTo-FriendlyName $_.item)) + '</span><code>' + (& $escapeHtml $_.serial) + '</code></div>' }) -join "`n"

    $gpuApp = if ([string]$Summary.gpu -match 'Radeon|AMD') {
        'AMD Software'
    }
    elseif ([string]$Summary.gpu -match 'Arc|Intel') {
        'Intel Graphics Software'
    }
    else {
        'the NVIDIA app'
    }

    $contact = @()
    
    if ($Oem.supportPhone) {
        $contact += "<tr><th>Phone</th><td>$(& $escapeHtml $Oem.supportPhone)</td></tr>"
    }

    if ($Oem.supportEmail) {
        $contact += "<tr><th>Email</th><td>$(& $escapeHtml $Oem.supportEmail)</td></tr>"
    }

    if ($Oem.supportUrl) {
        $contact += "<tr><th>Web</th><td>$(& $escapeHtml (([string]$Oem.supportUrl) -replace '^https?://(www\.)?', '' -replace '/$', ''))</td></tr>"
    }

    if ($Oem.supportHours) {
        $contact += "<tr><th>Hours</th><td>$(& $escapeHtml $Oem.supportHours)</td></tr>"
    }
    
    $qr = ''
    
    if ($Oem.supportUrl -and $QrScript) {
        $supportUrlForScript = ([string]$Oem.supportUrl) -replace '\\', '\\' -replace "'", "\'" -replace '<', '\x3c'
        $qr = "<div id=qr></div><script>$QrScript</script><script>try{var q=qrcode(0,'M');q.addData('$supportUrlForScript');q.make();document.getElementById('qr').innerHTML=q.createSvgTag({cellSize:3,margin:0});}catch(e){}</script>"
    }
    
    $when = try {
        [datetime]::ParseExact([string]$Summary.date, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture).ToString('MMMM d, yyyy', [Globalization.CultureInfo]::InvariantCulture)
    }
    catch {
        [string]$Summary.date
    }

    $name = if ($Summary.customer) {
        "$(& $escapeHtml $Summary.customer), your"
    }
    else {
        'Your'
    }

    $order = if ($Summary.orderNo) {
        "<div>Order $(& $escapeHtml $Summary.orderNo)</div>"
    }
    else {
        ''
    }
    
    # Logo block: the logo on the theme background, else the company name, else nothing.
    $logoBlock = if ($LogoDataUri) {
        '<div class="logo"><img src="' + $LogoDataUri + '" alt="' + (& $escapeHtml $Oem.company) + '"></div>'
    }
    elseif ($Oem.company) {
        '<div class="logo"><span class="brand">' + (& $escapeHtml $Oem.company) + '</span></div>'
    }
    else {
        '<div></div>'
    }

    $restoreName = if ($Oem.restorePointName) {
        [string]$Oem.restorePointName
    }
    else {
        'Factory setup'
    }

    $footName = (@($Oem.company, $Oem.tagline) | Where-Object { $_ } | ForEach-Object { & $escapeHtml $_ }) -join ' &middot; '

    $site = ''

    if ($Oem.supportUrl) {

        # A dot separates the website from the company name when both are shown.
        if ($footName) {
            $site = ' &middot; '
        }

        $site += (& $escapeHtml (([string]$Oem.supportUrl) -replace '^https?://(www\.)?', '' -replace '/$', ''))
    }

    return @"
<!doctype html>

<html>

    <head>
        <meta charset="utf-8">

        <title>Your new PC</title>

        <style>

            @page {
                size: letter;
                margin: 0.5in 0.55in;
            }

            * {
                box-sizing: border-box;
                -webkit-print-color-adjust: exact;
                print-color-adjust: exact;
            }

            body {
                margin: 0;
                font-family: 'Segoe UI', Arial, sans-serif;
                font-size: 9.3pt;
                line-height: 1.38;
                color: #22252E;
            }

            .top {
                display: flex;
                align-items: stretch;
                border-bottom: 1px solid #22252E;
                padding-bottom: 12px;
            }

            .logo {
                background: #0E1016;
                border-radius: 6px;
                padding: 6px 14px;
                display: flex;
                align-items: center;
            }

            .logo img {
                height: 50px;
                display: block;
            }

            .logo .brand {
                color: #E7EAF1;
                font-size: 16pt;
                font-weight: 600;
                letter-spacing: .02em;
            }

            .meta {
                margin-left: auto;
                text-align: right;
                font-size: 9pt;
                color: #5C6272;
                display: flex;
                flex-direction: column;
                justify-content: flex-end;
            }

            .meta .doc {
                font-size: 8pt;
                letter-spacing: .14em;
                text-transform: uppercase;
                color: #22252E;
                font-weight: 600;
                margin-bottom: 4px;
            }

            h1 {
                font-size: 18pt;
                font-weight: 600;
                letter-spacing: -.01em;
                margin: 14px 0 3px;
                color: #14161C;
            }

            .lede {
                margin: 0 0 12px;
                color: #4A4F5C;
                max-width: 6.2in;
            }

            h2 {
                font-size: 7.8pt;
                font-weight: 600;
                letter-spacing: .14em;
                text-transform: uppercase;
                color: #4F46E5;
                margin: 0 0 4px;
                padding-bottom: 4px;
                border-bottom: 1.5px solid #4F46E5;
            }

            .cols {
                display: grid;
                grid-template-columns: 1fr 1fr;
                column-gap: 0.32in;
                margin-bottom: 12px;
            }

            table {
                width: 100%;
                border-collapse: collapse;
            }

            th,
            td {
                text-align: left;
                vertical-align: top;
                padding: 3.5px 0;
                border-bottom: 1px solid #E3E6EC;
            }

            th {
                font-weight: 400;
                color: #6B7080;
                width: 40%;
                padding-right: 10px;
            }

            td {
                color: #1B1E26;
            }

            td.num {
                text-align: right;
                font-variant-numeric: tabular-nums;
                white-space: nowrap;
            }

            .tests th {
                width: auto;
                white-space: nowrap;
            }

            td.mono {
                font-family: Consolas, 'Courier New', monospace;
                font-size: 8.8pt;
            }

            .ok {
                color: #1e7a3c;
                font-weight: 600;
            }

            .no {
                color: #b42318;
                font-weight: 600;
            }

            .dim {
                color: #8A90A0;
            }

            ol {
                margin: 6px 0 0;
                padding-left: 16px;
            }

            ol li {
                margin: 0 0 4px;
                padding-left: 2px;
            }

            .support {
                display: flex;
                gap: 14px;
                align-items: flex-start;
                margin-top: 6px;
            }

            .support table th {
                width: 54px;
            }

            .support table tr:last-child th,
            .support table tr:last-child td {
                border-bottom: 0;
            }

            #qr svg {
                width: 84px;
                height: 84px;
                display: block;
            }

            .qrnote {
                font-size: 7.5pt;
                color: #8A90A0;
                text-align: center;
                margin-top: 3px;
            }

            .serials {
                display: grid;
                grid-template-columns: 1fr 1fr;
                column-gap: 0.32in;
            }

            .serials div {
                display: flex;
                justify-content: space-between;
                gap: 10px;
                padding: 3.5px 0;
                border-bottom: 1px solid #E3E6EC;
            }

            .serials span {
                color: #6B7080;
            }

            .serials code {
                font-family: Consolas, 'Courier New', monospace;
                font-size: 8.6pt;
                color: #1B1E26;
                white-space: nowrap;
            }

            @media screen {
                body {
                    max-width: 7.4in;
                    margin: 0.5in auto;
                }
            }

            .sign {
                display: flex;
                gap: 0.4in;
                margin-top: 26px;
                font-size: 8.5pt;
                color: #6B7080;
            }

            .sign div {
                flex: 1;
                border-top: 1px solid #22252E;
                padding-top: 4px;
            }

            .foot {
                margin-top: 10px;
                font-size: 7.5pt;
                color: #9AA0AE;
                display: flex;
                justify-content: space-between;
            }
        </style>
    </head>

    <body>

        <div class="top">

            $logoBlock
            <div class="meta">
                <div class="doc">Build sheet</div>$order<div>$(& $escapeHtml $when)</div>
            </div>

        </div>

        <h1>$name PC is ready.</h1>

        <p class="lede">We built and set up this PC, then tested it under full load before delivery. Your parts and test results are below, along with the serial numbers you'd need for a warranty claim. Keep this sheet with your receipt.</p>

        <div class="cols">

            <section>
                <h2>Your build</h2>
                <table>$specRows</table>
            </section>

            <section>
                <h2>How it tested</h2>
                <table class="tests">$testRows</table>
            </section>

        </div>

        <div class="cols">

            <section>

                <h2>Getting started</h2>
                
                <ol>
                    <li>Plug your monitor into the graphics card (the ports lower down on the back), not the ones beside the USB ports.</li>
                    <li>Windows often starts the monitor at 60 Hz. In Settings &gt; System &gt; Display &gt; Advanced display, pick the highest refresh rate.</li>
                    <li>Graphics driver updates come through $gpuApp. Windows updates install on their own.</li>
                    <li>If an update ever causes trouble, the restore point "$(& $escapeHtml $restoreName)" puts Windows back the way we delivered it.</li>
                </ol>

            </section>

            <section>

                <h2>Questions or problems</h2>

                <p style="margin:6px 0 0">Get in touch and have your order number handy.</p>

                <div class="support">
                    <table>$($contact -join '')</table>$(if ($qr) { "<div>$qr<div class=`"qrnote`">Our website</div>
                    </div>" })
                </div>

            </section>

        </div>

        <section>
            <h2>Serial numbers</h2>
            <div class="serials">$serialRows</div>
        </section>

        <div class="sign">
            <div>Built by</div>
            <div>Tested by</div>
            <div>Date</div>
        </div>

        <div class="foot"><span>$footName$site</span><span>Setup $(& $escapeHtml $Summary.version)</span></div>

    </body>

</html>
"@

}

# Rows for the toolbox's "Setup" panel, from state.json: label, value, and 'ok', 'warn', 'bad' or ''.
# Pure (no system calls), so it is unit-tested.
function Get-ToolboxSetupRows {

    param($State, [string]$SsdVersion)

    $rows = New-Object System.Collections.ArrayList
    $selection = $State.selection

    if (-not $selection) {
        
        [void]$rows.Add(@('Status', 'No record of setup on this PC. Use "Run full setup" to set it up.', 'warn'))
        [void]$rows.Add(@('Setup on the SSD', $SsdVersion, ''))

        return $rows.ToArray()
    }

    $done = @($State.done)

    $status = if ($done -contains 'finish') { 
        @('Finished', 'ok') 
    } 

    elseif ($done.Count) { 
        @("In progress ($($done.Count) of 17 steps done)", 'warn') 
    } 

    else { 
        @('Started, waiting for selections', 'warn') 
    }

    [void]$rows.Add(@('Status', $status[0], $status[1]))

    # Customer name and order number, whichever of them were entered.
    $orderText = ''

    if ($selection.orderNo) {
        $orderText = "order $($selection.orderNo)"
    }

    [void]$rows.Add(@('PC owner', ((@([string]$selection.customer, $orderText) | Where-Object { $_ }) -join ', '), ''))
    
    if ($selection.notes) {
        [void]$rows.Add(@('Notes', [string]$selection.notes, ''))
    }

    $setupVersion = if ($State.setupVersion) {
        [string]$State.setupVersion
    }
    else {
        'unknown version'
    }

    [void]$rows.Add(@('Set up with', $setupVersion, ''))
    [void]$rows.Add(@('Setup on the SSD', $SsdVersion, ''))
    
    $st = $State.stress

    # Each test row is (label, result, state): not run is a warning, a failure is bad.
    if (-not $st -or -not $st.ran) {
        [void]$rows.Add(@('CPU and RAM test', 'Not run', 'warn'))
    }
    elseif ($st.passed) {

        # The peak CPU temperature is added when the sensors reported one.
        $cpuPeak = ''

        if ($st.cpuMaxC) {
            $cpuPeak = ", CPU peak $($st.cpuMaxC) C"
        }

        [void]$rows.Add(@('CPU and RAM test', "Passed ($($st.minutes) min$cpuPeak)", 'ok'))
    }
    else {
        [void]$rows.Add(@('CPU and RAM test', 'FAILED (see the report)', 'bad'))
    }
    
    $gpuStress = $State.gpuStress
    
    if (-not $gpuStress -or -not $gpuStress.ran) {
        [void]$rows.Add(@('GPU test', 'Not run', 'warn'))
    }
    elseif ($gpuStress.passed) {

        # The peak GPU temperature is added when the sensors reported one.
        $gpuPeak = ''

        if ($gpuStress.gpuMaxC) {
            $gpuPeak = ", GPU peak $($gpuStress.gpuMaxC) C"
        }

        [void]$rows.Add(@('GPU test', "Passed ($($gpuStress.minutes) min$gpuPeak)", 'ok'))
    }
    else {
        [void]$rows.Add(@('GPU test', 'FAILED (see the report)', 'bad'))
    }
    
    $diskSpeed = if ($State.disk -and $State.disk.read) {
        "$($State.disk.read) MB/s read, $($State.disk.write) MB/s write"
    }
    else {
        'Not run'
    }

    [void]$rows.Add(@('SSD speed', $diskSpeed, ''))
    
    $cinebenchScore = if ($State.cinebench -and $State.cinebench.score) {
        [string]$State.cinebench.score
    }
    else {
        'No score'
    }

    [void]$rows.Add(@('Cinebench', $cinebenchScore, ''))

    $failures = @($State.failures | Where-Object { $_ })
    
    if ($failures.Count) {
        [void]$rows.Add(@('Problems recorded', ($failures -join "`n`n"), 'bad'))
    }
    else {
        [void]$rows.Add(@('Problems recorded', 'None', 'ok'))
    }
    
    return $rows.ToArray()

}

# Builds the build sheet (HTML, then PDF) in the work folder, in the brand's colours and with its logo and file name. Used at the end of setup and by the toolbox. Returns the build summary (also used for the order log), the HTML path and the PDF path ($null if no PDF).
function New-CustomerSheet {

    param($Selection, $State, [string]$Version, $Stress, $Bench, $Mark, $Serials, $Oem)

    $brand = Get-Branding
    $pal = Get-Palette $brand
    $logoPath = Get-LogoPath $brand
    $summary = Get-BuildSummary -Selection $Selection -State $State -Version $Version
    $logo = ''
    
    if ($logoPath) {
        $mime = if ($logoPath -match '\.jpe?g$') {
            'image/jpeg'
        }
        elseif ($logoPath -match '\.svg$') {
            'image/svg+xml'
        }
        else {
            'image/png'
        }
    
        $logo = "data:$mime;base64," + [Convert]::ToBase64String([IO.File]::ReadAllBytes($logoPath)) 
    }
    $qrJs = Get-Content -LiteralPath (Join-Path $script:Bin 'assets\qrcode.js') -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
    $html = Join-Path $script:Work 'handoff.html'
    
    Get-HandoffHtml -Summary $summary -Stress $Stress -Bench $Bench -Mark $Mark -Serials $Serials -Oem $Oem -LogoDataUri $logo -QrScript $qrJs | 
    ForEach-Object { Convert-Palette $_ $pal } | Set-Content -LiteralPath $html -Encoding UTF8
    
    $pdf = ConvertTo-HandoffPdf -HtmlPath $html -PdfPath (Join-Path $script:Work ((Split-Path -Leaf $brand.sheetFileName) -replace '[^A-Za-z0-9 ._-]', ''))
    
    return [pscustomobject]@{ summary = $summary; html = $html; pdf = $pdf }

}

# The support details from branding.json, in the shape Set-OemInfo and the build sheet use.
function Get-BrandOem {

    param($Brand)
    
    return [pscustomobject]@{ manufacturer = $Brand.company; company = $Brand.company; tagline = $Brand.tagline; model = $Brand.model; restorePointName = $Brand.restorePointName
        supportPhone = $Brand.support.phone; supportEmail = $Brand.support.email; supportHours = $Brand.support.hours; supportUrl = $Brand.support.url 
    }

}

# Prints the handoff HTML to PDF with Edge (or Chrome) headless. Returns the PDF path or $null.
function ConvertTo-HandoffPdf {

    param([string]$HtmlPath, [string]$PdfPath)

    $browsers = @("${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Google\Chrome\Application\chrome.exe")
    $found = @($browsers | Where-Object { $_ -and (Test-Path $_) })

    # Why no PDF was made, for the error message.
    $script:PdfProblems = @()

    if (-not $found.Count) {
        $script:PdfProblems = @("Edge or Chrome is needed to make the PDF, and neither was found. Setup looked for: $($browsers -join ', ')")
        Write-Log 'No Edge or Chrome for the handoff PDF' 'WARN'
        return $null
    }

    $uri = ([Uri]$HtmlPath).AbsoluteUri
    # Edge's launcher exited at once without a PDF on a real build (it can hand off to another process), so wait for the file to appear, and fall back to the next browser (Chrome is always installed by setup).

    foreach ($browser in $found) {

        $prof = Join-Path $script:Work 'pdf-profile'

        Remove-Item -LiteralPath $PdfPath -ErrorAction SilentlyContinue

        [void](Invoke-Installer -File $browser -Arguments "--headless=new --disable-gpu --no-first-run --user-data-dir=`"$prof`" --no-pdf-header-footer --print-to-pdf-no-header --print-to-pdf=`"$PdfPath`" `"$uri`"" -TimeoutMinutes 3 -Hidden)
        $pdfRunResult = $script:LastRunResult

        for ($waitCount = 0; $waitCount -lt 30 -and -not ((Test-Path -LiteralPath $PdfPath) -and (Get-Item -LiteralPath $PdfPath).Length -gt 0); $waitCount++) {
            Start-Sleep -Seconds 2
        }

        Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $browser } | Where-Object { (Get-CimInstance Win32_Process -Filter "ProcessId=$($_.Id)" -ErrorAction SilentlyContinue).CommandLine -like '*pdf-profile*' } | Stop-Process -Force -ErrorAction SilentlyContinue
        
        Remove-Item -LiteralPath $prof -Recurse -Force -ErrorAction SilentlyContinue
        
        if ((Test-Path -LiteralPath $PdfPath) -and (Get-Item -LiteralPath $PdfPath).Length -gt 0) {
            Write-Log "Handoff PDF made with $browser"
            return $PdfPath
        }
        
        Write-Log "Handoff PDF not made with $browser" 'WARN'
        $script:PdfProblems += "No PDF appeared at $PdfPath within a minute of asking the browser for it. $pdfRunResult"

    }

    Write-Log 'Handoff PDF was not created' 'WARN'

    return $null

}

# One CSV row per build in USB\PCSetup\Reports\orders.csv (opens in Excel).
function Add-OrderLog {

    param([string]$CsvPath, $Summary, $Stress, $Mark, [int]$Problems, $Bench = $null)

    $cols = [ordered]@{

        Date = $Summary.date; Customer = $Summary.customer; Order = $Summary.orderNo; 'PC name' = $Summary.pcName
        CPU = $Summary.cpu; GPU = $Summary.gpu; Motherboard = $Summary.board; RAM = $Summary.ram; Storage = $Summary.storage
        
        'Stress test' = $(if (-not $Stress -or -not $Stress.ran) {
            'not run'
        }
        elseif ($Stress.passed) {
            'passed'
        }
        else {
            'FAILED'
        })
        'CPU bench (s)' = $(if ($Stress -and $Stress.benchSeconds) {
            '{0:0.00}' -f $Stress.benchSeconds
        }
        else {
            ''
        })
        'GPU stress' = $(if (-not $Bench -or -not $Bench.gpu -or -not $Bench.gpu.ran) {
            'not run'
        }
        elseif ($Bench.gpu.passed) {
            'passed'
        }
        else {
            'FAILED'
        })
        'CPU max C' = $(if ($Stress) {
            $Stress.cpuMaxC
        }
        else {
            ''
        })
        'GPU max C' = $(if ($Bench -and $Bench.gpu) {
            $Bench.gpu.gpuMaxC
        }
        else {
            ''
        })
        
        Cinebench = $(if ($Bench -and $Bench.cinebench) {
            $Bench.cinebench.score
        }
        else {
            ''
        })
        'Drive health' = $(if (-not $Bench -or $null -eq $Bench.drivesOk) {
            ''
        }
        elseif ($Bench.drivesOk) {
            'good'
        }
        else {
            'PROBLEM'
        })
        'SSD read MB/s' = $(if ($Bench -and $Bench.disk) {
            $Bench.disk.read
        }
        else {
            ''
        })
        'SSD write MB/s' = $(if ($Bench -and $Bench.disk) {
            $Bench.disk.write
        }
        else {
            ''
        })
        '3DMark' = $(if ($Mark) {
            $Mark.score
        }
        else {
            ''
        })
        
        Problems = $Problems; Activation = $Summary.activation; 'Setup version' = $Summary.version

    }

    $header = ($cols.Keys | ForEach-Object { ConvertTo-CsvField $_ }) -join ','

    # When a new setup version adds columns, the old log is kept under a dated name so rows never misalign.
    if ((Test-Path -LiteralPath $CsvPath) -and ((Get-Content -LiteralPath $CsvPath -TotalCount 1 -Encoding UTF8) -ne $header)) {
        Rename-Item -LiteralPath $CsvPath -NewName ("orders-until-{0}.csv" -f (Get-Date -Format 'yyyyMMdd-HHmm'))
    }

    if (-not (Test-Path -LiteralPath $CsvPath)) {
        $header | Set-Content -LiteralPath $CsvPath -Encoding UTF8
    }

    (($cols.Values | ForEach-Object { ConvertTo-CsvField ([string]$_) }) -join ',') | Add-Content -LiteralPath $CsvPath -Encoding UTF8
}