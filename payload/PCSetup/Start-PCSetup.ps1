# Starts setup on a PC that already has Windows (from "PC Setup.cmd" in the drive's root, or the toolbox). 
# It does what the answer file's first sign-in step does, copies setup to the PC and starts it.

# Windows setup stage steps (default user settings, Chrome and Steam before first sign-in) don't apply here.
# Setup's own stages still remove bloat, install apps and drivers, and apply the settings.

param([switch]$Confirmed)

$me = New-Object Security.Principal.WindowsPrincipal ([Security.Principal.WindowsIdentity]::GetCurrent())

if (-not $me.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    $flag = if ($Confirmed) {
        ' -Confirmed'
    }
    else {
        ''
    }

    Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`"$flag"
    exit
}

Add-Type -AssemblyName PresentationFramework

$work = 'C:\ProgramData\PCSetup'
$stateFile = Join-Path $work 'state.json'

function Ask {

    param([string]$Text)

    return ([System.Windows.MessageBox]::Show($Text, 'PC Setup', 'YesNo', 'Question') -eq 'Yes')

}

# True for a new setup, and false when an unfinished one is continued.
$newSetup = $true

if (Test-Path -LiteralPath $stateFile) {

    $state = $null

    try {
        $state = Get-Content -LiteralPath $stateFile -Raw -Encoding UTF8 | ConvertFrom-Json
    }
    catch {}

    $who = if ($state -and $state.selection -and $state.selection.customer) {
        " for $($state.selection.customer)"
    }
    else {
        ''
    }

    if ($state -and @($state.done) -contains 'finish') {

        if (-not $Confirmed -and -not (Ask "setup already finished on this PC$who.`n`nStart a new setup? The old record and report are kept as copies.")) {
            exit
        }
        
        # Keep the finished build's record; the new setup starts from nothing.
        $stamp = Get-Date -Format 'yyyyMMdd-HHmm'

        Rename-Item -LiteralPath $stateFile -NewName "state-$stamp.json"

        # The backup of the finished record goes too, or setup would restore it and think it had already finished.
        Remove-Item -LiteralPath "$stateFile.bak" -Force -ErrorAction SilentlyContinue

        if (Test-Path -LiteralPath (Join-Path $work 'report.txt')) {
            Rename-Item -LiteralPath (Join-Path $work 'report.txt') -NewName "report-$stamp.txt"
        }
        
        Remove-Item -LiteralPath (Join-Path $work 'status.json') -Force -ErrorAction SilentlyContinue
    }
    elseif (-not $Confirmed -and -not (Ask "setup is in progress on this PC$who.`n`nContinue it from where it stopped?")) {
        exit
    }
    else {
        # A record with no finished steps can come from a toolbox test, so it still counts as a new setup. Otherwise the owner's files would not be protected.
        $newSetup = -not @($state.done | Where-Object { $_ }).Count
    }

}
elseif (-not $Confirmed -and -not (Ask "Start setup on this PC?`n`nThe setup window opens first (PC owner, software). After that, setup installs drivers, apps and updates, restarts by itself and runs the stress tests. Keep the USB drive plugged in.`n`nOn a PC that already has Windows, setup also removes OneDrive and Windows' extra apps, turns off most startup apps and changes Windows settings. Files on the desktop and saved Wi-Fi networks are kept.")) {
    exit
}

& (Join-Path $PSScriptRoot 'FirstLogon.ps1') -ExistingPC:$newSetup