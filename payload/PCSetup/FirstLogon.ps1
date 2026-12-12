# Runs once at the customer's first login: copies the scripts locally and hands off to an elevated task.

# Anything that goes wrong here is shown on screen and logged, so setup never fails silently.

# Windows tools' error output is not captured: in Windows PowerShell 5.1, capturing it under ErrorActionPreference Stop turns harmless warnings into fatal errors.

# ExistingPC is set when setup starts on a PC that already has Windows (Start-PCSetup.ps1), so setup leaves the owner's files alone.

param([switch]$ExistingPC)

$ErrorActionPreference = 'Stop'

$work = 'C:\ProgramData\PCSetup'
$bin = "$work\bin"
$trace = "$env:TEMP\PCSetup-FirstLogon.txt"

try {
    Start-Transcript -Path $trace -Force | Out-Null
}
catch {}

function Show-SetupError {

    param($ErrorRecord)

    # Format-Problem is in Common.ps1, which may be the very file that could not be loaded, so there is a plain version too.
    $problem = "PC Setup could not start.`n`n$ErrorRecord`n$($ErrorRecord.InvocationInfo.PositionMessage)"

    if (Get-Command Format-Problem -ErrorAction SilentlyContinue) {
        $problem = Format-Problem -What 'PC Setup could not start.' -Why ([string]$ErrorRecord) -Fix 'Check that the setup drive is plugged in, then run PC Setup.cmd on it to try again.', 'If it fails the same way, rebuild the setup scripts on the drive (make-usb scripts) in case a file on it is damaged.' -ErrorRecord $ErrorRecord -Stage 'Copying setup to this PC and starting it'
    }

    try {
        Add-Type -AssemblyName PresentationFramework
        [void][System.Windows.MessageBox]::Show("$problem`n  Full record: $trace", 'PC Setup', 'OK', 'Error')
    }

    catch {}
}

try {

    # Common.ps1 sets its own $bin (the folder it was loaded from), so this script's is set again afterwards.
    . "$PSScriptRoot\lib\Common.ps1"
    $bin = "$work\bin"

    # The folder is locked and cleaned before anything is copied into it, because an elevated task runs what it holds.
    Protect-SetupFolder

    New-Item -ItemType Directory -Path $bin -Force | Out-Null

    # The saved Wi-Fi password, reports and logs on the USB never get copied to the customer's PC.

    $copyOutput = & robocopy.exe $PSScriptRoot $bin /E /R:1 /W:1 /NP /XD logs Reports /XF wifi.json ._*

    if ($LASTEXITCODE -ge 8) {

        # Robocopy says which files it could not copy in lines that hold the word ERROR, each followed by Windows' reason.
        $copyErrors = @($copyOutput | Select-String -Pattern 'ERROR' -Context 0, 1 | Select-Object -First 5 | ForEach-Object { "$($_.Line.Trim()) $(([string]$_.Context.PostContext).Trim())" })
        throw "Some setup files could not be copied from $PSScriptRoot to $bin (robocopy exit code $LASTEXITCODE). The drive may be damaged or unplugged, or C: may be full.`n$($copyErrors -join "`n")"
    }

    if ($ExistingPC) {
        New-Item -ItemType File -Path $script:ExistingPCFile -Force | Out-Null
    }

    # Prove the task will be able to read its script and write its log before handing over.
    [void][System.IO.File]::ReadAllText("$bin\Main.ps1")

    New-Item -ItemType Directory -Path "$work\logs" -Force | Out-Null
    Add-Content -Path "$work\logs\setup.log" -Value ('{0} [INFO] FirstLogon: files copied and secured' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))

    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-STA -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$bin\Main.ps1`""
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User "$env:USERDOMAIN\$env:USERNAME"
    $principal = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew
    
    Register-ScheduledTask -TaskName 'PCSetup' -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null
    Start-ScheduledTask -TaskName 'PCSetup'
}

catch {
    Show-SetupError $_
}

finally {
    
    try {
        Stop-Transcript | Out-Null
    }
    catch {}
}