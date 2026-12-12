# Benchmarks, temperature sensors, GPU stress test and finish-time build checks.
# The tools live in the SSD's Tools folder (build/make-usb.sh tools). Windows PowerShell 5.1; keep this file ASCII.
# Get-CinebenchScore, Get-DiskSpdMBps, Get-Bar1MiB, Test-GpuStressResult and Get-DisplayWarning are pure, so they are unit-tested off Windows.

$script:Sensors = $null
$script:SensorDir = $null
$script:PawnIOBySetup = $false

function Find-Tool {

    param([string]$UsbRoot, [string]$Folder, [string]$Filter, [string]$PathMatch = '')

    if (-not $UsbRoot) {
        return $null
    }

    Get-ChildItem -LiteralPath (Join-Path $UsbRoot "Tools\$Folder") -Recurse -Filter $Filter -File -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -notlike '._*' -and (-not $PathMatch -or $_.FullName -match $PathMatch) } | Sort-Object FullName | Select-Object -First 1

}

# Parsers (pure)

# Cinebench prints "CB <score>" to the console when run from the command line.
function Get-CinebenchScore {

    param([string]$Text)

    $scoreMatch = [regex]::Match([string]$Text, '(?im)^\s*CB\s+([0-9]+(?:\.[0-9]+)?)')

    if (-not $scoreMatch.Success) {
        $scoreMatch = [regex]::Match([string]$Text, '(?i)multi[- ]?(?:core|thread)[^0-9\r\n]{0,40}([0-9]+(?:\.[0-9]+)?)')
    }

    if ($scoreMatch.Success) {
        return [int][math]::Round([double]$scoreMatch.Groups[1].Value)
    }

    return $null

}

# DiskSpd's first "total:" row (bytes | I/Os | MiB/s | ...) converted to MB/s.
function Get-DiskSpdMBps {

    param([string]$Text)

    $totalMatch = [regex]::Match([string]$Text, '(?m)^\s*total:\s*[0-9]+\s*\|\s*[0-9]+\s*\|\s*([0-9]+(?:\.[0-9]+)?)\s*\|')

    if ($totalMatch.Success) {
        return [int][math]::Round([double]$totalMatch.Groups[1].Value * 1.048576)
    }

    return $null

}

# BAR1 aperture from "nvidia-smi -q -d MEMORY". 256 MiB means Resizable BAR is off.
function Get-Bar1MiB {

    param([string]$Text)

    $barMatch = [regex]::Match([string]$Text, '(?s)BAR1 Memory Usage\s*\r?\n\s*Total\s*:\s*([0-9]+)\s*MiB')

    if ($barMatch.Success) {
        return [int]$barMatch.Groups[1].Value
    }

    return $null

}

# Warns when a graphics card is fitted but the monitor is driven by the CPU's built-in graphics.
function Get-DisplayWarning {

    param($Controllers)
    
    # A graphics card is any NVIDIA device, an AMD device that is not the CPU's built-in Radeon Graphics, or an Intel Arc A or B series card.
    $isCard = {

        param($controller)

        $id = [string]$controller.PNPDeviceID
        $controllerName = [string]$controller.Name

        ($id -match 'VEN_10DE') -or ($id -match 'VEN_1002' -and $controllerName -notmatch '^AMD Radeon(\(TM\))? Graphics$') -or ($id -match 'VEN_8086' -and $controllerName -match 'Arc\(TM\) [AB][0-9]')

    }

    $cards = @($Controllers | Where-Object { & $isCard $_ })

    if (-not $cards.Count) {
        return $null
    }

    $active = {
        param($controller)
        [int]$controller.CurrentHorizontalResolution -gt 0
    }

    if (@($cards | Where-Object { & $active $_ }).Count) {
        return $null
    }

    $onboard = @($Controllers | Where-Object { -not (& $isCard $_) -and (& $active $_) } | Select-Object -First 1)

    if ($onboard.Count) {
        return "The monitor is plugged into the motherboard ($($onboard[0].Name)), not the graphics card ($($cards[0].Name)). Move the cable to the card's ports."
    }
    
    return $null

}

function Test-GpuStressResult {

    param([double]$RanSeconds, [double]$ExpectedSeconds, [int]$Tdr, [int]$Whea, [double[]]$GpuTemps = @(), [double[]]$HotTemps = @(), [double]$GpuWarnC = 85, [double]$HotWarnC = 100, [bool]$Started = $true, [string]$StartError = '')
    
    $lines = New-Object System.Collections.ArrayList
    $fail = $false

    if (-not $Started) {
        return [pscustomobject]@{ passed = $false; lines = @("FAIL FurMark did not start: $StartError") }
    }

    if ($RanSeconds -lt $ExpectedSeconds * 0.8) {
        $fail = $true
        [void]$lines.Add(('FAIL FurMark stopped after {0:N1} of {1:N0} minutes (crash or driver reset)' -f ($RanSeconds / 60), ($ExpectedSeconds / 60)))
    }
    else {
        [void]$lines.Add(('FurMark ran the full {0:N0} minutes' -f ($ExpectedSeconds / 60)))
    }

    if ($Tdr -gt 0) {
        $fail = $true
        [void]$lines.Add("FAIL the graphics driver stopped responding $Tdr time(s) (Windows event 4101)")
    }

    if ($Whea -gt 0) {
        $fail = $true
        [void]$lines.Add("FAIL $Whea hardware error(s) logged by Windows (WHEA) during the GPU test")
    }

    $gpuReadings = @($GpuTemps | Where-Object { $_ -gt 0 -and $_ -lt 150 })
    $hotSpotReadings = @($HotTemps | Where-Object { $_ -gt 0 -and $_ -lt 150 })

    if ($gpuReadings.Count) {

        $mx = ($gpuReadings | Measure-Object -Maximum).Maximum
        $temperatureLine = 'Highest GPU temperature: {0:N0} C' -f $mx

        if ($hotSpotReadings.Count) {
            $temperatureLine += (', hot spot {0:N0} C' -f ($hotSpotReadings | Measure-Object -Maximum).Maximum)
        }

        if ($mx -ge $GpuWarnC -or ($hotSpotReadings.Count -and ($hotSpotReadings | Measure-Object -Maximum).Maximum -ge $HotWarnC)) {
            $temperatureLine += ' - WARNING: high. Check case airflow and the GPU fan curve'
        }
        
        [void]$lines.Add($temperatureLine)

    }

    else { 
        [void]$lines.Add('GPU temperature: not available') 
    }

    return [pscustomobject]@{ passed = (-not $fail); lines = @($lines) }

}

# Sensors (LibreHardwareMonitor, which reads CPU temperatures through the PawnIO driver)

$script:LhmResolver = [System.ResolveEventHandler] {

    param($senderObject, $resolveArgs)

    $assemblyName = (New-Object System.Reflection.AssemblyName $resolveArgs.Name).Name

    if ($script:SensorDir) {

        $assemblyPath = Join-Path $script:SensorDir "$assemblyName.dll"

        if (Test-Path -LiteralPath $assemblyPath) {
            return [System.Reflection.Assembly]::LoadFrom($assemblyPath)
        }

    }

    return $null

}

# Same test LibreHardwareMonitor and ZenTimings use: PawnIO's entry in Windows' uninstall list (plus its driver).
$script:PawnIOKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\PawnIO'

function Test-PawnIO {

    return ((Test-Path -LiteralPath $script:PawnIOKey) -or [bool](Get-CimInstance Win32_SystemDriver -Filter "Name='PawnIO'" -ErrorAction SilentlyContinue))

}

# Returns a line for the report saying where temperatures come from.
function Initialize-Sensors {

    param([string]$UsbRoot)

    $note = @()

    if (-not (Test-PawnIO)) {

        $pi = Find-Tool $UsbRoot 'PawnIO' 'PawnIO_setup.exe'

        if ($pi) {
            $exitCode = Invoke-Installer -File $pi.FullName -Arguments '-install -silent' -TimeoutMinutes 5

            if ($exitCode -eq 0 -or $exitCode -eq 3010) {
                $script:PawnIOBySetup = $true
            }
            else {
                $note += "PawnIO driver did not install (exit $exitCode), so CPU temperatures may be missing"
            }
        }

        else { 
            $note += 'PawnIO is not in the Tools folder on the setup drive, so CPU temperatures may be missing' 
        }
    }

    $dll = Find-Tool $UsbRoot 'LibreHardwareMonitor' 'LibreHardwareMonitorLib.dll'

    if (-not $dll) {
        return (@('LibreHardwareMonitor is not in the Tools folder on the setup drive, so only the motherboard temperature is available') + $note) -join '; '
    }

    $dst = Join-Path $script:Work 'lhm'
    & robocopy.exe $dll.DirectoryName $dst /E /XF '._*' /NFL /NDL /NJH /NJS /NP | Out-Null
    $script:SensorDir = $dst

    try {

        [AppDomain]::CurrentDomain.add_AssemblyResolve($script:LhmResolver)

        Add-Type -Path (Join-Path $dst 'LibreHardwareMonitorLib.dll') -ErrorAction Stop

        $exitCode = New-Object LibreHardwareMonitor.Hardware.Computer
        $exitCode.IsCpuEnabled = $true
        $exitCode.IsGpuEnabled = $true
        $exitCode.Open()

        $script:Sensors = $exitCode
        $readings = Get-SensorReadings
        $have = @()

        if ($readings.cpu) {
            $have += 'CPU'
        }

        if ($readings.gpu) {
            $have += 'GPU'
        }
        
        # Name the sensors that were found, or say none were.
        $sensorList = if ($have.Count) {
            $have -join ' and '
        }
        else {
            'no sensors found'
        }

        return (@("Temperatures: LibreHardwareMonitor ($sensorList)") + $note) -join '; '

    }

    catch {
        Write-Log "LibreHardwareMonitor failed: $_" 'WARN'
        return (@("LibreHardwareMonitor could not start ($_), so only the motherboard temperature is available") + $note) -join '; '
    }

}

function Get-SensorReadings {

    if (-not $script:Sensors) {
        return $null
    }

    $cpu = @()
    $cpuAll = @()
    $gpu = @()
    $hot = @()

    try {

        foreach ($hardware in $script:Sensors.Hardware) {

            $hardware.Update()
            $all = @($hardware.Sensors)
            
            foreach ($sub in $hardware.SubHardware) {
                $sub.Update()
                $all += @($sub.Sensors)
            }

            $type = [string]$hardware.HardwareType

            foreach ($sensor in $all) {

                if ([string]$sensor.SensorType -ne 'Temperature' -or $null -eq $sensor.Value) {
                    continue
                }

                $sensorValue = [double]$sensor.Value

                if ($type -eq 'Cpu') {
                    $cpuAll += $sensorValue

                    if ($sensor.Name -match 'Package|Tctl|Tdie|Core Max') {
                        $cpu += $sensorValue
                    }
                }
                elseif ($type -like 'Gpu*') {
                    if ($sensor.Name -match 'Hot ?Spot') {
                        $hot += $sensorValue
                    }
                    elseif ($sensor.Name -match '^GPU Core$') {
                        $gpu += $sensorValue
                    }
                }

            }
        }
    }

    catch { 
        return $null 
    }

    if (-not $cpu.Count) {
        $cpu = $cpuAll
    }

    $mx = {
        param($values)

        if (@($values).Count) {
            [math]::Round(($values | Measure-Object -Maximum).Maximum, 1)
        }
        else {
            $null
        }
    }

    return [pscustomobject]@{ cpu = & $mx $cpu; gpu = & $mx $gpu; gpuHot = & $mx $hot }

}

# Closes the sensors. PawnIO stays installed only when Fan Control needs it or it was there before setup.
function Close-Sensors {

    param([string]$UsbRoot, [bool]$KeepPawnIO = $false)

    try {
        if ($script:Sensors) {
            $script:Sensors.Close()
        }
    }
    catch {}

    $script:Sensors = $null

    try {
        [AppDomain]::CurrentDomain.remove_AssemblyResolve($script:LhmResolver)
    }
    catch {}

    if ($script:PawnIOBySetup -and -not $KeepPawnIO) {
        $pi = Find-Tool $UsbRoot 'PawnIO' 'PawnIO_setup.exe'

        if ($pi) {
            [void](Invoke-Installer -File $pi.FullName -Arguments '-uninstall -silent' -TimeoutMinutes 5)
            Write-Log 'PawnIO removed (only needed for the tests)'
        }
    }

}

# Benchmarks

function Invoke-Cinebench {

    param([string]$UsbRoot)

    $exe = Find-Tool $UsbRoot 'Cinebench' 'Cinebench.exe'

    if (-not $exe) {
        return [pscustomobject]@{ score = $null; line = 'Cinebench: skipped, because it is not in the Tools folder on the setup drive. Add it with the Test tools step of Build USB (make-usb tools)' }
    }

    $out = Join-Path $script:LogDir 'cinebench.txt'
    Remove-Item -LiteralPath $out -ErrorAction SilentlyContinue

    # Maxon's documented way to get the score printed to a console on Windows.
    [void](Invoke-Installer -File "$env:SystemRoot\System32\cmd.exe" -Arguments "/c start /b /wait `"parentconsole`" `"$($exe.FullName)`" g_CinebenchCpuXTest=true g_CinebenchMinimumTestDuration=1 > `"$out`" 2>&1" -TimeoutMinutes 30)
    
    # An empty string when Cinebench wrote nothing, so the parser simply finds no score.
    $cinebenchOutput = if (Test-Path $out) {
        Get-Content -LiteralPath $out -Raw
    }
    else {
        ''
    }

    $score = Get-CinebenchScore $cinebenchOutput

    $line = if ($score) {
        "Cinebench 2026 multi-core: $score"
    }
    else {
        $lastOutput = @($cinebenchOutput -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -Last 5) -join ' | '
        "Cinebench: no score found. $script:LastRunResult Its last output: $lastOutput (all of it is in $out)"
    }

    return [pscustomobject]@{ score = $score; line = $line }
}

# Sequential 1 MB read and write on C: for 10 seconds each.
function Invoke-DiskSpeed {

    param([string]$UsbRoot, [int]$ReadWarnMBps = 1500)
    $exe = Find-Tool $UsbRoot 'DiskSpd' 'diskspd.exe' '\\amd64\\'

    if (-not $exe) {
        return [pscustomobject]@{ read = $null; write = $null; line = 'SSD speed: skipped, because DiskSpd is not in the Tools folder on the setup drive. Add it with the Test tools step of Build USB (make-usb tools)' }
    }

    $testFile = Join-Path $script:Work 'diskspd.dat'
    
    try {
        $rd = (& $exe.FullName -c2G -d10 -W2 -b1M -o8 -t4 -Sh -w0 $testFile 2>&1 | Out-String)
        $wr = (& $exe.FullName -c2G -d10 -W2 -b1M -o8 -t4 -Sh -w100 $testFile 2>&1 | Out-String)
        Set-Content -LiteralPath (Join-Path $script:LogDir 'diskspd.txt') -Value ($rd + $wr) -Encoding UTF8
    }
    finally {
        Remove-Item -LiteralPath $testFile -Force -ErrorAction SilentlyContinue
    }

    $readSpeed = Get-DiskSpdMBps $rd
    $writeSpeed = Get-DiskSpdMBps $wr
    # Either speed can be missing when DiskSpd's output could not be read.
    $readText = if ($readSpeed) {
        "$readSpeed MB/s read"
    }
    else {
        'read n/a'
    }

    $writeText = if ($writeSpeed) {
        "$writeSpeed MB/s write"
    }
    else {
        'write n/a'
    }

    $line = "SSD speed (C:): $readText, $writeText"

    if (-not $readSpeed -or -not $writeSpeed) {
        $line += " - DiskSpd gave no speed. Its last output: $((@(($rd + $wr) -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -Last 5)) -join ' | ') (all of it is in logs\diskspd.txt)"
    }
    $sysDisk = Get-Partition -DriveLetter ($env:SystemDrive.Substring(0, 1)) -ErrorAction SilentlyContinue | Get-Disk -ErrorAction SilentlyContinue
    
    if ($readSpeed -and $sysDisk -and $sysDisk.BusType -eq 'NVMe' -and $readSpeed -lt $ReadWarnMBps) {
        $line += " - WARNING: slow for NVMe. Check it is in a CPU-connected M.2 slot"
    }
    
    return [pscustomobject]@{ read = $readSpeed; write = $writeSpeed; line = $line }
}

function Invoke-GpuStress {

    param([string]$UsbRoot, [int]$Minutes = 5, [double]$GpuWarnC = 85, [double]$HotWarnC = 100, [scriptblock]$OnProgress)

    $exe = Find-Tool $UsbRoot 'FurMark' 'FurMark.exe'

    if (-not $exe) {
        return [pscustomobject]@{ ran = $false; passed = $false; minutes = $Minutes; gpuMaxC = $null; missing = $true; lines = @('GPU stress test skipped, because FurMark is not in the Tools folder on the setup drive. Add it with the Test tools step of Build USB (make-usb tools)') }
    }
    
    $start = Get-Date
    $gpuTemps = New-Object System.Collections.ArrayList
    $hotSpotTemps = New-Object System.Collections.ArrayList
    $started = $true
    $startError = ''

    try {

        Write-Log "RUN $($exe.FullName) --demo furmark-gl --max-time $($Minutes * 60)"

        $furmarkProcess = Start-Process -FilePath $exe.FullName -WorkingDirectory $exe.DirectoryName -PassThru -ArgumentList "--demo furmark-gl --width 1280 --height 720 --max-time $($Minutes * 60) --no-score-box"
        $furmarkProcess.Handle | Out-Null
        $deadline = $start.AddMinutes($Minutes + 3)

        while (-not $furmarkProcess.WaitForExit(8000)) {

            $readings = Get-SensorReadings
            
            if ($readings -and $readings.gpu) {
                [void]$gpuTemps.Add([double]$readings.gpu)
            }
            else {
                $nv = Get-NvidiaStatus

                if ($nv -and $nv.tempC -match '^[0-9]+') {
                    [void]$gpuTemps.Add([double]$nv.tempC)
                }
            }

            if ($readings -and $readings.gpuHot) {
                [void]$hotSpotTemps.Add([double]$readings.gpuHot)
            }
            
            $left = [math]::Max(0, [math]::Ceiling($Minutes - ((Get-Date) - $start).TotalMinutes))

            $msg = if ($left -gt 0) {
                "GPU stress test (FurMark), about $left min left"
            }
            else {
                "GPU stress test: time is up, stopping it (by $($deadline.ToString('h:mm tt')) at the latest)"
            }
            
            if ($OnProgress) {
                & $OnProgress $msg
            }

            if ((Get-Date) -gt $deadline) {
                Write-Log 'FurMark still running past its time; stopping it' 'WARN'
                Stop-ProcessTree $furmarkProcess $exe.DirectoryName
                break
            }
        }

        Stop-ProcessTree $null $exe.DirectoryName
    }

    catch { 
        Write-Log "FurMark could not start: $_" 'WARN'
        $started = $false
        $startError = [string]$_
    }

    $ran = ((Get-Date) - $start).TotalSeconds
    $tdr = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Display'; Id = 4101; StartTime = $start } -ErrorAction SilentlyContinue).Count
    $whea = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WHEA-Logger'; StartTime = $start } -ErrorAction SilentlyContinue).Count
    $res = Test-GpuStressResult -RanSeconds $ran -ExpectedSeconds ($Minutes * 60) -Tdr $tdr -Whea $whea -GpuTemps @($gpuTemps) -HotTemps @($hotSpotTemps) -GpuWarnC $GpuWarnC -HotWarnC $HotWarnC -Started $started -StartError $startError

    $mx = if ($gpuTemps.Count) {
        [math]::Round(($gpuTemps | Measure-Object -Maximum).Maximum)
    }
    else {
        $null
    }
    
    $verdict = if ($res.passed) {
        'PASSED'
    }
    else {
        'FAILED'
    }

    return [pscustomobject]@{ ran = $started; passed = $res.passed; minutes = $Minutes; gpuMaxC = $mx; lines = @("GPU stress test ($Minutes min, FurMark): $verdict") + @($res.lines) }

}

# Build checks once drivers are installed

# NVIDIA supports Resizable BAR from the RTX 30 series on (GTX 10/16 and RTX 20 always show 256 MB).
function Test-RebarCapable { 

    param([string]$Name) 
    
    return ([string]$Name -match '(?i)RTX\s*(PRO\s*)?[3-9]0[0-9]0|RTX\s*A[0-9]{3,4}|RTX\s*[0-9]{4}\s*Ada') 
}

# A kernel driver registered by a test tool rather than by a device (pure, so it is unit-tested).
function Test-ToolDriver {

    param([string]$Name, [string]$Path)

    if ([string]$Path -match '(?i)\\DriverStore\\') {
        return $false
    }

    return ([string]$Name -match '(?i)^(gpu-?z|winring0)' -or [string]$Path -match '(?i)\\(gpu-?z[^\\]*|winring0[^\\]*)\.sys$')

}

# Hardware tools load kernel drivers. None may stay on a customer's PC unless an installed app needs it: InpOut64 (loaded by ZenTimings) always goes; PawnIO stays only for Fan Control.
function Remove-TestDrivers {

    param([string]$UsbRoot, [bool]$KeepPawnIO = $false)

    $lines = @()

    if (Get-CimInstance Win32_SystemDriver -Filter "Name='inpoutx64'" -ErrorAction SilentlyContinue) {
        
        & sc.exe stop inpoutx64 2>&1 | Out-Null
        & sc.exe delete inpoutx64 2>&1 | Out-Null

        $lines += 'Removed the InpOut64 driver that ZenTimings loads'
    }

    Remove-Item -LiteralPath (Join-Path $env:SystemRoot 'System32\drivers\inpoutx64.sys') -Force -ErrorAction SilentlyContinue

    # Any other tool driver left registered (GPU-Z's own driver if it was stopped early, or WinRing0 from any tool). Real device drivers live in the DriverStore and never match these names.
    
    foreach ($toolDriver in @(Get-CimInstance Win32_SystemDriver -ErrorAction SilentlyContinue | Where-Object { Test-ToolDriver $_.Name $_.PathName })) {
        & sc.exe stop $toolDriver.Name 2>&1 | Out-Null
        & sc.exe delete $toolDriver.Name 2>&1 | Out-Null
        $lines += "Removed leftover tool driver $($toolDriver.Name)"
    }

    if (-not $KeepPawnIO -and (Test-PawnIO)) {

        $pi = Find-Tool $UsbRoot 'PawnIO' 'PawnIO_setup.exe'

        if ($pi) {
            $exitCode = Invoke-Installer -File $pi.FullName -Arguments '-uninstall -silent' -TimeoutMinutes 5
            $lines += "Removed the PawnIO driver (exit $exitCode)"
        }
        
        # Without the USB copy, use the uninstaller PawnIO registered with Windows.
        if ((Test-PawnIO) -and (Test-Path -LiteralPath $script:PawnIOKey)) {

            $uninstallString = [string](Get-ItemProperty -LiteralPath $script:PawnIOKey -ErrorAction SilentlyContinue).UninstallString
            $commandMatch = [regex]::Match($uninstallString, '^\s*"([^"]+)"\s*(.*)$|^\s*(\S+)\s*(.*)$')

            $exe = if ($commandMatch.Groups[1].Value) {
                $commandMatch.Groups[1].Value
            }
            else {
                $commandMatch.Groups[3].Value
            }

            if ($exe -and (Test-Path -LiteralPath $exe)) {
                [void](Invoke-Installer -File $exe -Arguments '-uninstall -silent' -TimeoutMinutes 5)
            }
        }

        if (Test-PawnIO) {
            $lines += 'PawnIO driver is STILL installed. Remove it in Settings > Apps'
        }
    }
    return @($lines)
}

function Get-FinishChecks {

    $warnings = @()
    $smi = Join-Path $env:SystemRoot 'System32\nvidia-smi.exe'

    if (Test-Path $smi) {

        $bar = Get-Bar1MiB ((& $smi -q -d MEMORY 2>$null) | Out-String)
        $gpuName = [string](& $smi --query-gpu=name '--format=csv,noheader' 2>$null | Select-Object -First 1)

        if ($bar -and $bar -le 256 -and (Test-RebarCapable $gpuName)) {
            $warnings += 'Resizable BAR is off (the graphics card sees 256 MB at a time). Turn on Above 4G Decoding and Re-Size BAR Support in the BIOS.'
        }
    }

    $displayWarning = Get-DisplayWarning @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue)

    if ($displayWarning) {
        $warnings += $displayWarning
    }

    return @($warnings)
}

# Drive health (Windows' own storage reliability data; no extra tool)

# Judges one drive. Problems are things to fix or replace before shipping; notes go in the report only.
function Test-DriveHealth {

    param([string]$Name, [string]$Health, $WearPct, $PowerOnHours, $ReadErrors, $WriteErrors, $TempC, [int]$CurGen, [int]$MaxGen, [int]$CurWidth, [int]$MaxWidth,
        [int]$MaxWearPct = 5, [int]$MaxHours = 200, [int]$TempWarnC = 70)

    $problems = @()
    $notes = @()

    if ($Health -and $Health -ne 'Healthy') {
        $problems += "$Name reports its health as $Health. Replace it"
    }
    
    $errs = [int64]$ReadErrors + [int64]$WriteErrors

    if ($errs -gt 0) {
        $problems += "$Name has $errs uncorrected read/write error(s). Replace it"
    }
    
    if ($null -ne $WearPct -and [int]$WearPct -gt $MaxWearPct) {
        $problems += "$Name is $WearPct% worn, but a new drive should be near 0%. It may be used or refurbished"
    }

    if ($null -ne $PowerOnHours -and [int]$PowerOnHours -gt $MaxHours) {
        $problems += "$Name has $PowerOnHours power-on hours, but a new drive should have only a few. It may be used or refurbished"
    }

    if ($null -ne $TempC -and [int]$TempC -le 0) {
        $TempC = $null
    }   # 0 means the drive did not report it

    if ($null -ne $TempC -and [int]$TempC -ge $TempWarnC) {
        $notes += "$Name is at $TempC C. Add a heatsink or more airflow"
    }
    
    if ($MaxWidth -gt 0 -and $CurWidth -gt 0 -and $CurWidth -lt $MaxWidth) {
        $problems += "$Name runs at PCIe x$CurWidth but supports x$MaxWidth. Move it to a full-speed M.2 slot"
    }

    if ($MaxGen -gt 0 -and $CurGen -gt 0 -and $CurGen -lt $MaxGen) {
        $notes += "$Name links at PCIe Gen$CurGen but supports Gen$MaxGen. The slot may be slower, or the link may be idling"
    }
    
    $parts = @()
    
    if ($null -ne $WearPct) {
        $parts += "$WearPct% worn"
    }

    if ($null -ne $PowerOnHours) {
        $parts += "$PowerOnHours h"
    }

    if ($null -ne $TempC) {
        $parts += "$TempC C"
    }

    if ($CurGen -gt 0) {
        $parts += "PCIe Gen$CurGen x$CurWidth"
    }

    $driveVerdict = if ($problems.Count) {
        'PROBLEM'
    }
    else {
        'good'
    }

    # The details (temperature, PCIe link) go in brackets after the verdict when there are any.
    $driveDetails = ''

    if ($parts.Count) {
        $driveDetails = ' (' + ($parts -join ', ') + ')'
    }

    $line = "$Name`: $driveVerdict$driveDetails"

    return [pscustomobject]@{ ok = ($problems.Count -eq 0); line = $line; problems = @($problems); notes = @($notes) }

}

# PCIe generation from Windows' link speed code (1 = 2.5 GT/s ... 5 = 32 GT/s, 6 = 64 GT/s).
function Get-PcieGen { 

    param($Code) $generation = [int]$Code; 

    if ($generation -ge 1 -and $generation -le 6) { 
        return $generation 
    } 

    else { 
        return 0 
    } 

}

function Get-DriveHealth {

    param($Settings)

    $wear = if ($Settings.maxWearPct) {
        [int]$Settings.maxWearPct
    }
    else {
        5
    }

    $hours = if ($Settings.maxPowerOnHours) {
        [int]$Settings.maxPowerOnHours
    }
    else {
        200
    }

    $out = @()

    foreach ($pd in @(Get-PhysicalDisk -ErrorAction SilentlyContinue | Where-Object { $_.BusType -ne 'USB' })) {

        $rc = $pd | Get-StorageReliabilityCounter -ErrorAction SilentlyContinue
        $cg = 0
        $mg = 0
        $cw = 0
        $mw = 0

        if ([string]$pd.BusType -eq 'NVMe') {

            try {

                # Disk -> its NVMe controller (a PCI device) -> link speed and width.
                $disk = Get-Disk -ErrorAction Stop | Where-Object { [string]$_.SerialNumber -and ([string]$_.SerialNumber).Trim() -eq ([string]$pd.SerialNumber).Trim() } | Select-Object -First 1
                $inst = (([string]$disk.Path) -replace '^\\\\\?\\', '' -replace '#\{[^}]+\}$', '') -replace '#', '\'
                
                $parent = (Get-PnpDeviceProperty -InstanceId $inst -KeyName 'DEVPKEY_Device_Parent' -ErrorAction Stop).Data
                $prop = {
                    param($propertyKey)
                    (Get-PnpDeviceProperty -InstanceId $parent -KeyName $propertyKey -ErrorAction Stop).Data
                }
                
                $cg = Get-PcieGen (& $prop 'DEVPKEY_PciDevice_CurrentLinkSpeed')
                $mg = Get-PcieGen (& $prop 'DEVPKEY_PciDevice_MaxLinkSpeed')
                $cw = [int](& $prop 'DEVPKEY_PciDevice_CurrentLinkWidth')
                $mw = [int](& $prop 'DEVPKEY_PciDevice_MaxLinkWidth')
            }
            catch {
                Write-Log "NVMe link for $($pd.FriendlyName): $_" 'WARN'
            }
        }

        $out += Test-DriveHealth -Name (Format-DriveName ([string]$pd.FriendlyName) ([double]$pd.Size)) -Health ([string]$pd.HealthStatus) -WearPct $rc.Wear -PowerOnHours $rc.PowerOnHours `
            -ReadErrors $rc.ReadErrorsUncorrected -WriteErrors $rc.WriteErrorsUncorrected -TempC $rc.Temperature -CurGen $cg -MaxGen $mg -CurWidth $cw -MaxWidth $mw -MaxWearPct $wear -MaxHours $hours
    }

    return @($out)

}

# Graphics card report (TechPowerUp GPU-Z, run from the SSD with -dump)

# Every leaf element of the dump as name -> text (first card only), so field names can change between versions.
function Get-GpuzFields {

    param([string]$XmlText)

    $fields = [ordered]@{}

    try {
        $gpuzXml = [xml]$XmlText
    }
    catch {
        return $fields
    }

    $card = $gpuzXml.SelectSingleNode('//card')

    if (-not $card) {
        $card = $gpuzXml.DocumentElement
    }
    
    foreach ($node in $card.SelectNodes('.//*')) {
        if (-not $node.HasChildNodes -or ($node.ChildNodes.Count -eq 1 -and $node.FirstChild.NodeType -eq 'Text')) {
            $fieldKey = $node.Name.ToLowerInvariant()

            if (-not $fields.Contains($fieldKey)) {
                $fields[$fieldKey] = $node.InnerText.Trim()
            }
        }
    }
    
    return $fields

}

function Get-GpuzFindings {

    param($Fields)

    $get = {
        param($re)

        foreach ($fieldKey in $Fields.Keys) {
            if ($fieldKey -match $re -and $Fields[$fieldKey]) {
                return [string]$Fields[$fieldKey]
            }
        }

        return ''
    }
    $name = & $get '^(cardname|name)$'
    $bios = & $get 'bios'
    $bus = & $get 'bus'
    $rebar = & $get 'resizable|rebar'
    $mem = & $get '^memsize|^memory_?size'
    $mtype = & $get '^memtype|^memory_?type'
    $sub = & $get 'subvendor'
    $parts = @()

    if ($sub) {
        $parts += "made by $sub"
    }

    if ($mem) {
        $parts += "$mem MB $mtype".Trim()
    }

    if ($bios) {
        $parts += "BIOS $bios"
    }

    if ($bus) {
        $parts += $bus
    }

    if ($rebar) {
        $parts += "Resizable BAR $rebar"
    }

    $cardName = if ($name) {
        $name
    }
    else {
        'unknown'
    }

    # Bus and Resizable BAR details follow the card name when GPU-Z reported them.
    $cardDetails = ''

    if ($parts.Count) {
        $cardDetails = ', ' + ($parts -join ', ')
    }

    $line = "Graphics card (GPU-Z): $cardName$cardDetails"
    $problems = @()
    
    if ($name -match '(?i)fake') {
        $problems += "GPU-Z flags this graphics card as FAKE ($name). Do not ship it."
    }

    if ($rebar -match '(?i)^disabled') {
        $problems += 'Resizable BAR is disabled (GPU-Z). Turn on Above 4G Decoding and Re-Size BAR Support in the BIOS.'
    }

    return [pscustomobject]@{ line = $line; problems = @($problems); rebar = $rebar }

}

function Invoke-Gpuz {

    param([string]$UsbRoot)
    $exe = Find-Tool $UsbRoot 'GPU-Z' 'GPU-Z*.exe'

    if (-not $exe) {
        return [pscustomobject]@{ line = 'GPU-Z: skipped, because it is not in the Tools folder on the setup drive. It has to be downloaded by hand (see docs/TOOLS.md)'; problems = @(); rebar = '' }
    }

    # GPU-Z offers to install itself on first run; this answers "no" so it runs as a portable tool.
    $gpuzKey = 'HKCU:\Software\techPowerUp\GPU-Z'
    
    if (-not (Test-Path $gpuzKey)) {
        New-Item -Path $gpuzKey -Force | Out-Null
    }
    
    Set-ItemProperty -LiteralPath $gpuzKey -Name 'Install_Dir' -Value 'no'
    
    $xml = Join-Path $script:LogDir 'gpuz.xml'
    Remove-Item -LiteralPath $xml -ErrorAction SilentlyContinue
    
    [void](Invoke-Installer -File $exe.FullName -Arguments "-minimized -dump `"$xml`"" -TimeoutMinutes 2)
    
    Remove-Item -LiteralPath 'HKCU:\Software\techPowerUp' -Recurse -Force -ErrorAction SilentlyContinue
    
    if (-not (Test-Path $xml)) {
        return [pscustomobject]@{ line = "GPU-Z: it ran but made no report. $script:LastRunResult"; problems = @(); rebar = '' }
    }
    
    return Get-GpuzFindings (Get-GpuzFields (Get-Content -LiteralPath $xml -Raw))

}