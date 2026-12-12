# Toolbox worker: runs one action in its own (hidden, elevated) process so the toolbox window stays responsive, and writes the outcome to a JSON result file the window reads when this process exits. 
# Progress goes to status.json (Set-Status) and everything is logged to setup.log as usual.

param(

    [Parameter(Mandatory = $true)][ValidateSet('Info', 'Sheet', 'StressCpu', 'StressGpu', 'Disk', 'Cinebench', 'Health', 'Updates', 'Drivers', 'SaveLogs')]
    [string]$Action,
    [string]$ResultFile,
    [int]$Minutes = 10
    
)

$ErrorActionPreference = 'Continue'

foreach ($libraryName in 'Common', 'Hardware', 'Drivers', 'Apps', 'Tweaks', 'Build', 'Bench') {
    . "$PSScriptRoot\lib\$libraryName.ps1"
}

New-Item -ItemType Directory -Path $script:LogDir -Force | Out-Null

$usb = Find-UsbRoot
$settings = Read-Config 'settings.json'
$state = Get-State
$selection = $state.selection

$script:Version = [string](Get-Content -LiteralPath (Join-Path $script:Bin 'version.txt') -ErrorAction SilentlyContinue | Select-Object -First 1)

if (-not $script:Version) {
    $script:Version = 'unknown'
}

function Set-StateValue {

    param([string]$Name, $Value)

    $state | Add-Member -NotePropertyName $Name -NotePropertyValue $Value -Force

}

function Out-Result {

    param([bool]$Ok, [string]$Title, $Lines, $Sections = $null)

    # Rows become plain objects: Windows PowerShell 5.1 writes arrays that came out of functions as {"value": [...], "Count": n} instead of a JSON list.
    $secs = @(foreach ($sec in @($Sections | Where-Object { $_ })) {

            # Each row is a (label, value, state) triple.
            $sectionRows = @(foreach ($row in @($sec.rows)) {
                    [ordered]@{ l = [string]$row[0]; v = [string]$row[1]; s = [string]$row[2] }
                })

            [ordered]@{ title = [string]$sec.title; rows = $sectionRows }
        })

    $result = [ordered]@{ ok = $Ok; title = $Title; lines = @($Lines | ForEach-Object { [string]$_ }); sections = $secs; time = (Get-Date -Format 'HH:mm') }
    
    if ($ResultFile) {
        ConvertTo-Json -InputObject $result -Depth 6 | Set-Content -LiteralPath $ResultFile -Encoding UTF8
    }

    Write-Log "Toolbox $Action finished: $Title"
}

# PawnIO (the temperature driver) stays only when Fan Control is installed, which needs it.
function Test-KeepPawnIO {

    if ($selection) {
        return (@($selection.skipApps) -notcontains 'fancontrol')
    }

    return [bool](Get-ChildItem -LiteralPath "$env:ProgramFiles\FanControl", "${env:ProgramFiles(x86)}\FanControl" -Filter 'FanControl.exe' -ErrorAction SilentlyContinue | Select-Object -First 1)
}

# A stress setting from settings.json, or the same default setup uses when it is missing.
function Get-StressSetting {

    param([string]$Name, [double]$Default)

    $value = $settings.stress.$Name

    if ($value) {
        [double]$value
    }
    else {
        $Default
    }

}

function Get-SheetBench {

    $bench = [pscustomobject]@{ cinebench = $state.cinebench; disk = $state.disk; gpu = $state.gpuStress }

    $drives = @(Get-DriveHealth $settings.drive)

    # True when every drive is healthy, false when any is not, and $null when no drive was checked.
    $drivesOk = if ($drives.Count) {
        -not @($drives | Where-Object { -not $_.ok }).Count
    }
    else {
        $null
    }

    $bench | Add-Member -NotePropertyName 'drivesOk' -NotePropertyValue $drivesOk -Force

    return $bench

}

Write-Log "Toolbox $Action started (version $script:Version)"

try {

    switch ($Action) {

        'Info' {
            
            Set-Status -Stage 'Toolbox' -Step 'Reading PC information'
            
            $hw = Get-HardwareReport
            
            $sum = Get-BuildSummary -Selection $selection -State $state -Version $script:Version
            
            $bios = Get-CimInstance Win32_BIOS
            
            $gpuRows = @(Get-CimInstance Win32_VideoController | Where-Object { [string]$_.PNPDeviceID -match '^PCI' } | ForEach-Object { , @('Graphics', "$($_.Name)  (driver $($_.DriverVersion))", '') })
            
            $lic = Get-CimInstance SoftwareLicensingProduct -Filter "PartialProductKey IS NOT NULL AND ApplicationID='55c92734-d682-4d71-983e-d6ec3f16059f'" -ErrorAction SilentlyContinue | Select-Object -First 1
            
            $act = if ($lic -and [int]$lic.LicenseStatus -eq 1) {
                @('Windows activation', 'Activated', 'ok')
            }
            else {
                @('Windows activation', 'Not activated (Settings > System > Activation)', 'warn')
            }

            $plat = Get-PlatformWarnings $hw

            $problems = @(Get-ProblemDevices)

            # The BIOS row shows the release date when the firmware reports one.
            $biosDate = if ($bios.ReleaseDate) {
                ([datetime]$bios.ReleaseDate).ToString('yyyy-MM-dd')
            }
            else {
                'date unknown'
            }

            # Memory is flagged when the platform check found a RAM warning (shown in full below the table).
            $memoryState = if ($plat.ram) {
                'warn'
            }
            else {
                ''
            }

            # Secure Boot, TPM and driver rows: show the problem when there is one, otherwise the good state.
            $secureBootRow = if ($plat.secureBoot) {
                @('Secure Boot', $plat.secureBoot, 'warn')
            }
            else {
                @('Secure Boot', 'On', 'ok')
            }

            $tpmRow = if ($plat.tpm) {
                @('TPM', $plat.tpm, 'warn')
            }
            else {
                @('TPM', 'Ready', 'ok')
            }

            $driverRow = if ($problems.Count) {
                @('Devices without a driver', ($problems -join ', '), 'bad')
            }
            else {
                @('Devices without a driver', 'None', 'ok')
            }

            $pc = @(
                , @('PC name', $env:COMPUTERNAME, '')
                , @('Processor', $sum.cpu, '')) + $gpuRows + @(
                , @('Motherboard', $sum.board, '')
                , @('BIOS', ('{0} ({1})' -f ([string]$bios.SMBIOSBIOSVersion).Trim(), $biosDate), '')
                , @('Memory', $sum.ram, $memoryState)
                , @('Storage', $sum.storage, '')
                , @('Windows', $sum.windows, '')
                , $act
                , $secureBootRow
                , $tpmRow
                , $driverRow)

            if ($plat.ram) {
                $pc += , @('', $plat.ram, 'warn')
            }
            
            if ($plat.gpuLink) {
                $pc += , @('', $plat.gpuLink, 'warn')
            }
            
            $setup = @(Get-ToolboxSetupRows -State $state -SsdVersion $script:Version)
            
            Out-Result $true 'PC information' @() @(@{ title = 'This PC'; rows = $pc }, @{ title = 'Setup'; rows = $setup })

        }

        'Sheet' {

            Set-Status -Stage 'Toolbox' -Step 'Making the build sheet'

            if (-not $selection) {
                Out-Result $false 'Build sheet not made' @('This PC has no record of setup (C:\ProgramData\PCSetup\state.json), so there is no owner name or test results to put on a sheet.', 'What to do: click Run full setup, or plug in the PC that was set up.')
                break
            }
            
            $version = if ($state.setupVersion) {
                "$($state.setupVersion), sheet rebuilt with $script:Version"
            }
            else {
                "sheet rebuilt with $script:Version"
            }

            $sheet = New-CustomerSheet -Selection $selection -State $state -Version $version -Stress $state.stress -Bench (Get-SheetBench) -Mark (Get-3DMarkResult) -Serials @(Get-SerialNumbers) -Oem (Get-BrandOem (Get-Branding))
            
            if (-not $sheet.pdf) {
                Out-Result $false 'Build sheet PDF not created' (@('Why:') + @($script:PdfProblems) + @("What to do: open $($sheet.html) in Edge or Chrome, press Ctrl+P and choose Save as PDF.", "Log: $script:LogFile"))
                break
            }
            
            $lines = @("Saved: $($sheet.pdf)")
            $desk = Join-Path ([Environment]::GetFolderPath('Desktop')) (Split-Path -Leaf $sheet.pdf)
            
            Copy-Item -LiteralPath $sheet.pdf -Destination $desk -Force
            $lines += "Copied to the desktop: $desk"

            if ($usb) {
                $safe = {
                    param($text)
                    (([string]$text) -replace '[^A-Za-z0-9-]', '')
                }
                $name = (@((Get-Date -Format 'yyyyMMdd-HHmm'), (& $safe $selection.customer), (& $safe $selection.orderNo)) | Where-Object { $_ }) -join '_'
                $rd = Join-Path $usb 'PCSetup\Reports'
                New-Item -ItemType Directory -Path $rd -Force | Out-Null
                Copy-Item -LiteralPath $sheet.pdf -Destination (Join-Path $rd "$name.pdf") -Force
                $lines += "Copied to the SSD: $(Join-Path $rd "$name.pdf")"
            }

            Out-Result $true 'Build sheet made' $lines

        }

        'StressCpu' {

            Set-Status -Stage 'CPU and RAM stress test' -Step 'Starting temperature sensors'

            $note = Initialize-Sensors $usb
            Write-Log $note
            $stressResult = Invoke-StressTest -UsbRoot $usb -Minutes $Minutes -ClockDropFail (Get-StressSetting 'clockDropFail' 0.15) -TempWarnC (Get-StressSetting 'tempWarnC' 90) -CpuTempWarnC (Get-StressSetting 'cpuTempWarnC' 95) -OnProgress {
                param($message)
                Set-Status -Stage 'CPU and RAM stress test' -Step $message
            }
            $stressResult | Add-Member -NotePropertyName 'sensors' -NotePropertyValue $note -Force
            
            Close-Sensors -UsbRoot $usb -KeepPawnIO (Test-KeepPawnIO)
            $drv = @(Remove-TestDrivers -UsbRoot $usb -KeepPawnIO (Test-KeepPawnIO))
            
            if ($stressResult.ran) {
                Set-StateValue 'stress' $stressResult
                Save-State $state
            }
            
            $resultTitle = if (-not $stressResult.ran) {
                'CPU and RAM stress test did not run'
            }
            elseif ($stressResult.passed) {
                'CPU and RAM stress test PASSED'
            }
            else {
                'CPU and RAM stress test FAILED'
            }

            Out-Result ([bool]($stressResult.ran -and $stressResult.passed)) $resultTitle (@($stressResult.lines) + $drv + @('Rebuild the build sheet to include this result.'))
        
        }

        'StressGpu' {

            Set-Status -Stage 'GPU stress test' -Step 'Starting temperature sensors'

            $note = Initialize-Sensors $usb
            Write-Log $note
            $gpuResult = Invoke-GpuStress -UsbRoot $usb -Minutes ([int](Get-StressSetting 'gpuMinutes' 5)) -GpuWarnC (Get-StressSetting 'gpuTempWarnC' 85) -HotWarnC (Get-StressSetting 'gpuHotspotWarnC' 100) -OnProgress {
                param($message)
                Set-Status -Stage 'GPU stress test' -Step $message
            }
            
            Close-Sensors -UsbRoot $usb -KeepPawnIO (Test-KeepPawnIO)
            $drv = @(Remove-TestDrivers -UsbRoot $usb -KeepPawnIO (Test-KeepPawnIO))
            
            if ($gpuResult.ran) {
                Set-StateValue 'gpuStress' $gpuResult
                Save-State $state
            }
           
            $resultTitle = if (-not $gpuResult.ran) {
                'GPU stress test did not run'
            }
            elseif ($gpuResult.passed) {
                'GPU stress test PASSED'
            }
            else {
                'GPU stress test FAILED'
            }

            Out-Result ([bool]($gpuResult.ran -and $gpuResult.passed)) $resultTitle (@($gpuResult.lines) + $drv + @('Rebuild the build sheet to include this result.'))
        
        }

        'Disk' {
            
            Set-Status -Stage 'SSD speed test' -Step 'Reading and writing 2 GB on C: (about 30 seconds)'

            $diskResult = Invoke-DiskSpeed -UsbRoot $usb -ReadWarnMBps ([int](Get-StressSetting 'nvmeReadWarnMBps' 1500))
            
            if ($diskResult.read) {
                Set-StateValue 'disk' $diskResult
                Save-State $state
            }

            Out-Result ([bool]$diskResult.read) 'SSD speed test' @($diskResult.line)
        
        }

        'Cinebench' {
            
            if (-not (Test-Internet)) {
                Out-Result $false 'Cinebench not run' @('This PC is offline, and Cinebench needs internet the first time it runs. Windows downloads the root certificates that Cinebench checks its own files with, and without them it reports itself as damaged.', 'What to do: plug in an Ethernet cable or join Wi-Fi from the taskbar, then try again.')
                break
            }

            Set-Status -Stage 'Cinebench' -Step 'Multi-core CPU score (a few minutes)'
            
            $cb = Invoke-Cinebench $usb
            
            if ($cb.score) {
                Set-StateValue 'cinebench' $cb
                Save-State $state
            }

            Out-Result ([bool]$cb.score) 'Cinebench' @($cb.line)
        
        }

        'Health' {

            Set-Status -Stage 'Health check' -Step 'Build checks'
            
            $lines = @()
            $bad = 0
            $hw = Get-HardwareReport
            $plat = Get-PlatformWarnings $hw
            
            foreach ($warningKey in 'ram', 'secureBoot', 'tpm', 'gpuLink') {
                if ($plat[$warningKey]) {
                    $lines += "WARNING: $($plat[$warningKey])"
                    $bad++
                }
            }

            $fc = @(Get-FinishChecks)

            # Each finish-check problem counts toward the total that needs a look.
            if ($fc.Count) {
                $bad += $fc.Count
                $lines += $fc
            }
            else {
                $lines += 'Resizable BAR and monitor connection: OK'
            }

            Set-Status -Stage 'Health check' -Step 'Drive health'
            
            foreach ($diskResult in @(Get-DriveHealth $settings.drive)) {
                $lines += $diskResult.line
                $lines += @($diskResult.notes)
                $lines += @($diskResult.problems)
                $bad += @($diskResult.problems).Count
            }

            Set-Status -Stage 'Health check' -Step 'Graphics card (GPU-Z)'
            
            $gz = Invoke-Gpuz $usb
            $lines += $gz.line
            $lines += @($gz.problems)
            $bad += @($gz.problems).Count
            $problemDevices = @(Get-ProblemDevices)

            if ($problemDevices.Count) {
                $bad += $problemDevices.Count
                $lines += @('Devices without a working driver:') + $problemDevices
            }
            else {
                $lines += 'Devices without a working driver: none'
            }

            $stab = Get-StabilityEvents
            $lines += @($stab.details)
            $lines += "Unexpected restarts since install: $($stab.crashes), hardware (WHEA) errors since install: $($stab.whea)"
            
            if ($stab.crashes -or $stab.whea) {
                $bad++
            }
            
            $lines += Get-DefenderSummary

            $resultTitle = if ($bad -eq 0) {
                'Health check: all good'
            }
            else {
                "Health check: $bad item(s) need a look"
            }

            Out-Result ($bad -eq 0) $resultTitle ($lines | Where-Object { $_ })
        
        }

        'Updates' {

            if (-not (Test-Internet)) {
                Out-Result $false 'Windows Update not run' @('This PC is offline, so Windows Update has nothing to download from.', 'What to do: plug in an Ethernet cable or join Wi-Fi from the taskbar, then try again. If Windows shows no networks, click Install missing drivers first.')
                break
            }
            
            $fails = New-Object System.Collections.Generic.List[string]

            $limit = if ($settings.updatePassTimeoutMinutes) {
                [int]$settings.updatePassTimeoutMinutes
            }
            else {
                90
            }

            $reboot = Install-AllUpdates -MaxPasses ([int]$settings.updatePasses) -PassTimeoutMinutes $limit -OnProgress {
                param($message)
                Set-Status -Stage 'Windows Update' -Step $message
            } -OnFailure {
                param($message, $reasons, $fixes)
                $fails.Add((Format-Problem -What $message -Why $reasons -Fix $fixes))
            }

            $lines = @($fails)

            if ($reboot) {
                $lines += 'A restart is needed to finish installing updates.'
            }
            else {
                $lines += 'No restart needed.'
            }
            
            $resultTitle = if ($fails.Count) {
                "Windows Update: $($fails.Count) problem(s)"
            }
            else {
                'Windows Update: up to date'
            }

            Out-Result ($fails.Count -eq 0) $resultTitle $lines
        
        }

        'Drivers' {

            $uni = if ($usb) {
                Join-Path $usb 'Installers\Universal'
            }
            else {
                $null
            }

            $before = @(Get-ProblemDevices)

            if (-not $before.Count) {
                Out-Result $true 'Drivers: nothing missing' @('Every device has a working driver.')
                break
            }

            if (-not ($uni -and (Test-Path -LiteralPath $uni))) {
                Out-Result $false 'Drivers: universal pack not on the setup drive' (@("Setup looked for it in $uni", 'What to do: add it with the Universal driver pack step of Build USB (make-usb universal, then scripts), or run Windows Update, which finds most drivers.', 'Devices without a working driver:') + $before)
                break
            }
            
            Set-Status -Stage 'Drivers' -Step "Universal pack for $($before.Count) device(s)"

            [void](Install-InfFolder $uni)

            $after = @(Get-ProblemDevices)

            $resultLines = if ($after.Count) {
                @('Still without a working driver:') + $after + @('What to do: run Windows Update, then try the board maker''s site. Searching the web for a device''s hardware ID (such as PCI\VEN_8086&DEV_15F3) finds its driver.')
            }
            else {
                @('Every device has a working driver now.')
            }

            Out-Result ($after.Count -eq 0) "Drivers: $($before.Count - $after.Count) of $($before.Count) fixed" $resultLines
        
        }

        'SaveLogs' {

            if (-not $usb) {
                Out-Result $false 'Logs not saved' @('The setup drive was not found. No drive with a PCSetup folder is plugged in.', "What to do: plug it in and try again, or copy the logs yourself from $script:LogDir")
                break
            }

            $dst = Join-Path $usb "PCSetup\logs\$env:COMPUTERNAME-$(Get-Date -Format yyyyMMdd-HHmm)-toolbox"

            New-Item -ItemType Directory -Path $dst -Force | Out-Null

            # A failure here goes to the catch below, because it would be wrong to say the logs were saved.
            Copy-Item "$script:LogDir\*" $dst -Force -ErrorAction Stop

            Copy-Item (Join-Path $script:Work 'report.txt') $dst -Force -ErrorAction SilentlyContinue
            Out-Result $true 'Logs saved to the SSD' @($dst)

        }

    }
}

catch {
    Write-Log "Toolbox $Action failed: $_ $($_.InvocationInfo.PositionMessage)" 'FAIL'
    $problem = Format-Problem -What "$Action failed" -Why "It stopped because of an error it did not expect: $_" -Fix 'Check that the setup drive is still plugged in, then try again.', 'If it fails the same way, click Save logs to the drive. The log shows what it was doing.' -ErrorRecord $_
    $problemLines = @($problem -split "`n")

    # The title is shown on its own line, so it is left off the rest.
    Out-Result $false $problemLines[0] $problemLines[1..($problemLines.Count - 1)]
}

finally {
    Set-Status -Stage 'EXIT' -Step ''
}