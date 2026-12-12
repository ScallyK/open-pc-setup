
# Shared helpers. Windows PowerShell 5.1 compatible; keep this file ASCII.
$script:Bin = Split-Path -Parent $PSScriptRoot
$script:Work = 'C:\ProgramData\PCSetup'

# Plain strings rather than Join-Path, so the file also loads in tests off Windows (no C: drive there).
$script:LogDir = "$script:Work\logs"
$script:LogFile = "$script:LogDir\setup.log"
$script:StateFile = "$script:Work\state.json"
$script:StatusFile = "$script:Work\status.json"

# This file exists when setup was started on a PC that already had Windows.
$script:ExistingPCFile = "$script:Work\existing-pc"

# Where the shop's own settings live: PCSetup\shop, holding shop.json, the logo and the boot menu art. Without it, setup runs with the built-in defaults.
# The Shop settings window sets this to another folder when it edits the project's copy (build\shop) instead of the drive's.
$script:ShopFolder = Join-Path $script:Bin 'shop'

# Puts Windows Boot Manager first in the firmware boot order, so restarts during setup come back to Windows even when the PC's BIOS lists USB drives first (otherwise the SSD boots the installer again).
function Set-WindowsBootFirst {

    $out = & bcdedit.exe /set '{fwbootmgr}' displayorder '{bootmgr}' /addfirst 2>&1
    Write-Log "Windows Boot Manager first in boot order: exit $LASTEXITCODE $out"
}

# True when setup was started on a PC that already had Windows, rather than on one it just installed.
function Test-ExistingPC {

    return (Test-Path -LiteralPath $script:ExistingPCFile)

}

# True when a file or folder is owned by SYSTEM or Administrators, so no ordinary program can have planted it.
function Test-TrustedOwner {

    param([string]$Path)

    try {
        $ownerSid = (Get-Acl -LiteralPath $Path -ErrorAction Stop).GetOwner([System.Security.Principal.SecurityIdentifier]).Value
    }
    catch {
        return $false
    }

    return ($ownerSid -in 'S-1-5-18', 'S-1-5-32-544')

}

# Makes the setup folder, and locks it so only SYSTEM, Administrators and this user may read or change it.
# Windows lets any program create folders in C:\ProgramData. Without this, one could make the folder first and leave a fake 7z.exe or state.json in it for setup to use as administrator.
# Throws when the folder cannot be made safe.
function Protect-SetupFolder {

    $existingFolder = Get-Item -LiteralPath $script:Work -Force -ErrorAction SilentlyContinue

    # A folder made by someone else is moved aside rather than deleted. A link to another folder is moved the same way, which leaves the folder it points to alone.
    if ($existingFolder) {

        $isLink = [bool]($existingFolder.Attributes -band [IO.FileAttributes]::ReparsePoint)

        if ($isLink -or -not $existingFolder.PSIsContainer -or -not (Test-TrustedOwner $script:Work)) {
            Rename-Item -LiteralPath $script:Work -NewName "PCSetup-untrusted-$(Get-Date -Format 'yyyyMMdd-HHmmss')" -Force -ErrorAction Stop
        }
    }

    New-Item -ItemType Directory -Path $script:Work -Force -ErrorAction Stop | Out-Null

    # A folder this function has already locked no longer inherits ProgramData's permissions, so nothing can have been planted in it since.
    $alreadyLocked = (Get-Acl -LiteralPath $script:Work -ErrorAction Stop).AreAccessRulesProtected

    # The folder alone gets its own permissions, with entries its contents inherit ((OI)(CI) only makes sense on folders).
    $currentUserSid = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value

    & takeown.exe /F $script:Work /A | Out-Null
    & icacls.exe $script:Work /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' "*${currentUserSid}:(OI)(CI)F" /C /Q | Out-Null

    if ($LASTEXITCODE -ne 0) {
        throw "Windows would not let setup lock down its folder, $script:Work (icacls exit $(Format-ErrorCode $LASTEXITCODE)). Setup runs programs from this folder as administrator, so it stops rather than use a folder other programs can change. Check that you are signed in as an administrator and that no antivirus program is blocking changes there, then try again."
    }

    if ($alreadyLocked) {
        return
    }

    # First time only: programs that setup runs are always removed, along with anything Windows or an administrator did not make.
    foreach ($folderItem in @(Get-ChildItem -LiteralPath $script:Work -Force)) {

        $holdsPrograms = $folderItem.Name -in 'bin', '7zip', 'lhm', 'ycruncher'
        $isLink = [bool]($folderItem.Attributes -band [IO.FileAttributes]::ReparsePoint)

        if (-not $holdsPrograms -and -not $isLink -and (Test-TrustedOwner $folderItem.FullName)) {
            continue
        }

        # cmd's rd removes a link without following it into the folder it points to.
        if ($folderItem.PSIsContainer) {
            & cmd.exe /c rd /s /q "$($folderItem.FullName)" | Out-Null
        }
        else {
            Remove-Item -LiteralPath $folderItem.FullName -Force -ErrorAction SilentlyContinue
        }

        if (Get-Item -LiteralPath $folderItem.FullName -Force -ErrorAction SilentlyContinue) {
            throw "An old item in setup's folder could not be removed: $($folderItem.FullName). Setup does not know what made it, so it will not run beside it. Close any program using it (restarting the PC does that), delete it, then try again."
        }
    }

    # Everything left is owned by Administrators and inherits the folder's permissions.
    # Applying the folder's entries to files directly (icacls /T with (OI)(CI)) left the files unreadable, even for Administrators.
    & takeown.exe /F $script:Work /R /A /D Y | Out-Null
    & icacls.exe "$script:Work\*" /reset /T /C /Q | Out-Null

}

function Write-Log {

    param([string]$Message, [string]$Level = 'INFO')

    if (-not (Test-Path $script:LogDir)) {
        New-Item -ItemType Directory -Path $script:LogDir -Force | Out-Null
    }

    $line = '{0} [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message
    Add-Content -Path $script:LogFile -Value $line -Encoding UTF8
}

# Windows PowerShell 5.1's ConvertFrom-Json emits a JSON array as ONE object (PowerShell 7 emits its items), so @(Read-Config 'apps.json') would be a list holding a single list. Expand-JsonArray unrolls one level, and the unary comma keeps nested arrays (e.g. each ["path","name",value] tweak) intact.
function Expand-JsonArray {

    param($Value)

    if ($Value -is [array]) {
        foreach ($item in $Value) {
            , $item
        }
    }
    else {
        $Value
    }

}

function Read-Json {

    param([string]$Path)

    Expand-JsonArray (Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json)

}

# The drive folder holding the shop's offline drivers and installers: "Library", unless settings.json "libraryFolder" names another, for a drive that already keeps them under a different name.
function Get-LibraryFolder {

    param([string]$UsbRoot)

    $libraryFolderName = [string](Read-Config 'settings.json').libraryFolder

    if (-not $libraryFolderName) {
        $libraryFolderName = 'Library'
    }

    return (Join-Path $UsbRoot $libraryFolderName)

}

function Read-Config {

    param([string]$Name)

    $configValue = Read-Json (Join-Path $script:Bin "config\$Name")

    # The shop's own settings and branding (shop.json) are laid over the defaults. Other files are used as they are.
    if ($Name -eq 'settings.json') {
        return (Merge-ShopValues $configValue (Get-ShopSettings).settings)
    }

    if ($Name -eq 'branding.json') {
        return (Merge-ShopValues $configValue (Get-ShopSettings).branding)
    }

    $configValue

}


# Returns the shop's settings from shop.json, or an empty set when there is none, so a drive without shop settings runs with the defaults.
# A shop.json that cannot be read is logged and ignored, because a typo in it must never stop a PC from being set up.
function Get-ShopSettings {

    $shopSettingsPath = Join-Path $script:ShopFolder 'shop.json'

    if (-not (Test-Path -LiteralPath $shopSettingsPath)) {
        return [pscustomobject]@{}
    }

    try {
        $shopSettings = Get-Content -LiteralPath $shopSettingsPath -Raw -Encoding UTF8 | ConvertFrom-Json

        if ($shopSettings -is [System.Management.Automation.PSCustomObject]) {
            return $shopSettings
        }
    }
    catch {
        $readProblem = $_.Exception.Message

        try {
            Write-Log "shop.json could not be read, so the default settings are used: $readProblem" 'WARN'
        }
        catch {
            Write-Warning "shop.json could not be read, so the default settings are used: $readProblem"
        }
    }

    return [pscustomobject]@{}

}


# Lays the shop's values over the defaults. Groups of settings (such as "stress") are merged one value at a time, so shop.json only needs the values it changes. Any other value from the shop replaces the default.
function Merge-ShopValues {

    param($DefaultValue, $ShopValue)

    if ($null -eq $ShopValue) {
        return $DefaultValue
    }

    $bothAreGroups = ($DefaultValue -is [System.Management.Automation.PSCustomObject]) -and ($ShopValue -is [System.Management.Automation.PSCustomObject])

    if (-not $bothAreGroups) {

        # The comma keeps a list (such as a list of app names) from being unrolled into separate values.
        if ($ShopValue -is [array]) {
            return , $ShopValue
        }

        return $ShopValue
    }

    foreach ($shopProperty in $ShopValue.PSObject.Properties) {

        $defaultProperty = $DefaultValue.PSObject.Properties[$shopProperty.Name]

        if ($defaultProperty) {
            $DefaultValue.($shopProperty.Name) = Merge-ShopValues $defaultProperty.Value $shopProperty.Value
        }
        else {
            $DefaultValue | Add-Member -NotePropertyName $shopProperty.Name -NotePropertyValue $shopProperty.Value
        }
    }

    return $DefaultValue

}

function Find-UsbRoot {

    foreach ($drive in [System.IO.DriveInfo]::GetDrives()) {
        if ($drive.IsReady -and (Test-Path (Join-Path $drive.RootDirectory.FullName 'PCSetup\usb.marker'))) {
            return $drive.RootDirectory.FullName.TrimEnd('\')
        }
    }

    return $null

}

function Get-State {

    # A crash can leave the newest copy unreadable, so the copy before it is tried next.
    foreach ($stateCopy in $script:StateFile, "$script:StateFile.bak") {

        if (-not (Test-Path -LiteralPath $stateCopy)) {
            continue
        }

        try {
            $savedState = Read-Json $stateCopy

            if ($savedState -is [System.Management.Automation.PSCustomObject]) {
                return $savedState
            }
        }
        catch {}

        Write-Log "$stateCopy could not be read" 'WARN'
    }

    return [pscustomobject]@{ done = @(); failures = @(); manual = @(); selection = $null }

}

# Saves setup's progress without ever overwriting the only good copy: it writes a new file, then swaps it in and keeps the old one as state.json.bak.
function Save-State {

    param($State)

    $newStateFile = "$script:StateFile.tmp"
    $stateBytes = [Text.Encoding]::UTF8.GetBytes(($State | ConvertTo-Json -Depth 8))

    # Flush($true) puts the file on the disk itself, so a crash right after the swap cannot leave it empty.
    $stateStream = [IO.File]::Create($newStateFile)

    try {
        $stateStream.Write($stateBytes, 0, $stateBytes.Length)
        $stateStream.Flush($true)
    }
    finally {
        $stateStream.Dispose()
    }

    if (Test-Path -LiteralPath $script:StateFile) {
        [IO.File]::Replace($newStateFile, $script:StateFile, "$script:StateFile.bak")
    }
    else {
        [IO.File]::Move($newStateFile, $script:StateFile)
    }

}

# What the exit codes and Windows error numbers that setup meets most often mean, in plain words.
# Small numbers are Windows Installer's and Windows' own. 0x8A15.... are winget's, 0x8007.... and 0x8024.... are Windows' and Windows Update's, and 0xC000.... are crashes.
$script:ErrorMeanings = @{
    '5'          = 'access was denied'
    '740'        = 'it needs to be run as administrator'
    '1223'       = 'the installation was cancelled'
    '1602'       = 'the installation was cancelled'
    '1603'       = 'Windows Installer hit a fatal error. Common causes are another version already installed, files in use, or too little disk space'
    '1612'       = 'the installer''s source file could not be found'
    '1618'       = 'another installation was already running'
    '1619'       = 'the installer file could not be opened. It may be damaged or only partly copied'
    '1620'       = 'the installer file is damaged or is not a Windows Installer package'
    '1625'       = 'a Windows policy on this PC blocked it'
    '1633'       = 'it is not made for this type of processor'
    '1638'       = 'this or a newer version is already installed'
    '1641'       = 'it installed, and a restart has started'
    '3010'       = 'it installed, and needs a restart'
    '0x8A150006' = 'winget could not run the app''s installer, or the installer failed'
    '0x8A150008' = 'winget could not download the installer. Check the internet connection'
    '0x8A15000F' = 'winget''s app list is missing or damaged'
    '0x8A150010' = 'the app has no installer that works on this PC'
    '0x8A150011' = 'the download did not match winget''s checksum. The maker has probably released a new version that winget does not list yet'
    '0x8A150014' = 'winget has no app with this ID. The ID may have changed'
    '0x8A150019' = 'it needs to be run as administrator'
    '0x8A150045' = 'winget could not open its app list. Check the internet connection'
    '0x8A15005E' = 'winget did not trust the Microsoft Store''s certificate. Check the PC''s date and time, and whether the network filters web traffic'
    '0x8A150101' = 'the app is running. Close it and try again'
    '0x8A150102' = 'another installation was already running'
    '0x8A150103' = 'a file the app needs is in use. Close other programs and try again'
    '0x8A150104' = 'something the app depends on is missing'
    '0x8A150105' = 'the disk is full'
    '0x8A150106' = 'there was not enough memory'
    '0x8A150107' = 'the app needs an internet connection to install'
    '0x8A150109' = 'a restart is needed to finish installing'
    '0x8A15010A' = 'a restart is needed before it can install'
    '0x8A15010C' = 'the installation was cancelled'
    '0x8A15010D' = 'another version is already installed'
    '0x8A15010F' = 'a Windows policy on this PC blocked it'
    '0x80070002' = 'a file was not found'
    '0x80070003' = 'a folder was not found'
    '0x80070005' = 'access was denied'
    '0x80070020' = 'a file is in use by another program'
    '0x80070070' = 'the disk is full'
    '0x80070422' = 'a Windows service it needs is turned off'
    '0x80070490' = 'Windows could not find something it needed. Windows'' own files may be damaged'
    '0x80070643' = 'the update''s installer hit a fatal error'
    '0x80072EE2' = 'the connection timed out'
    '0x80072EE7' = 'the server''s address could not be found. Check the internet connection'
    '0x80072EFD' = 'the server could not be reached. Check the internet connection'
    '0x80072EFE' = 'the connection was cut off'
    '0x80072F8F' = 'the secure connection failed. Check the PC''s date and time'
    '0x800F081F' = 'files Windows needs for the update are missing'
    '0x800F0922' = 'the update could not finish. The system reserved partition may be full'
    '0x80131500' = 'a Windows component reported a general error'
    '0x80240016' = 'another installation was running, or a restart was pending'
    '0x80240017' = 'the update does not apply to this PC'
    '0x80240022' = 'every update in this group failed'
    '0x8024001E' = 'the Windows Update service stopped'
    '0x80240438' = 'Windows Update''s server could not be reached'
    '0x80244022' = 'Windows Update''s server was busy or down'
    '0x8024402C' = 'Windows Update''s server could not be found. Check the internet connection'
    '0x80246007' = 'the update was not downloaded'
    '0xC0000005' = 'it crashed (memory access error)'
    '0xC0000135' = 'it could not start because a file it needs (a DLL or .NET) is missing'
    '0xC0000142' = 'it could not start correctly'
    '0xC0000409' = 'it crashed'
}

# Describes an exit code or error number, such as "1603 (Windows Installer hit a fatal error...)". Numbers that are not in the list are given on their own.
function Format-ErrorCode {

    param([int64]$Code)

    # Windows' own error numbers are negative as exit codes, and are normally written (and searched for) in hexadecimal.
    $isWindowsNumber = $Code -lt 0 -or $Code -gt 65535
    $codeText = [string]$Code

    if ($isWindowsNumber) {
        $codeText = '0x{0:X8}' -f ($Code -band 0xFFFFFFFFL)
    }

    if ($script:ErrorMeanings.ContainsKey($codeText)) {
        return "$codeText ($($script:ErrorMeanings[$codeText]))"
    }

    return $codeText

}

# Adds what it means to an error message that holds a Windows error number, such as "Exception from HRESULT: 0x8024402C".
function Add-ErrorMeaning {

    param([string]$Text)

    $numberMatch = [regex]::Match($Text, '0x[0-9A-Fa-f]{8}')

    # "0X" is turned back into "0x" because the list of meanings is written that way.
    $errorNumber = $numberMatch.Value.ToUpperInvariant() -replace '^0X', '0x'

    if ($numberMatch.Success -and $script:ErrorMeanings.ContainsKey($errorNumber)) {
        return "$Text ($($script:ErrorMeanings[$errorNumber]))"
    }

    return $Text

}

# Writes an error out in full: what went wrong, why, what to do about it, and the technical details. Every error setup shows uses this, so they all read the same way.
# ErrorRecord is the $_ of a catch block, when there is one.
# It calls no other function, so button handlers made with GetNewClosure can use it too.
function Format-Problem {

    param([string]$What, [string[]]$Why = @(), [string[]]$Fix = @(), $ErrorRecord = $null, [string]$Stage = '')

    $problemLines = New-Object System.Collections.Generic.List[string]
    $problemLines.Add($What)

    # Each part is left out when there is nothing to put in it.
    $parts = [ordered]@{ 'Why:' = @($Why | Where-Object { $_ }); 'What to do:' = @($Fix | Where-Object { $_ }) }

    foreach ($heading in $parts.Keys) {

        if (-not $parts[$heading].Count) {
            continue
        }

        $problemLines.Add('')
        $problemLines.Add($heading)

        foreach ($partText in $parts[$heading]) {
            foreach ($partLine in ($partText -split "`r?`n")) {
                $problemLines.Add("  $partLine")
            }
        }
    }

    $problemLines.Add('')
    $problemLines.Add('Details:')

    if ($ErrorRecord -is [System.Management.Automation.ErrorRecord]) {

        $exception = $ErrorRecord.Exception
        $problemLines.Add("  Error: $($exception.Message)")
        $problemLines.Add(('  Error type: {0} (0x{1:X8})' -f $exception.GetType().FullName, $exception.HResult))

        # An error often wraps the one that caused it, and that one usually says more.
        $innerException = $exception.InnerException

        while ($innerException) {
            $problemLines.Add("  Caused by: $($innerException.Message) ($($innerException.GetType().FullName))")
            $innerException = $innerException.InnerException
        }

        $location = $ErrorRecord.InvocationInfo

        if ($location -and $location.ScriptName) {
            $problemLines.Add("  Where: $(Split-Path -Leaf $location.ScriptName), line $($location.ScriptLineNumber): $(([string]$location.Line).Trim())")
        }
    }
    elseif ($ErrorRecord) {
        $problemLines.Add("  Error: $ErrorRecord")
    }

    if ($Stage) {
        $problemLines.Add("  During: $Stage")
    }

    $problemLines.Add("  Time: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')")
    $problemLines.Add('  Log: C:\ProgramData\PCSetup\logs\setup.log')

    # A Windows key must never reach a log or a report, whatever error it turned up in.
    return (($problemLines -join "`n") -replace '\b[A-Za-z0-9]{5}(-[A-Za-z0-9]{5}){4}\b', '[key]')

}

# The first line of a problem, which says what went wrong.
function Get-ProblemTitle {

    param([string]$Problem)

    return ($Problem -split "`r?`n")[0]

}

# Records a problem for the report and the Finished window, with everything Format-Problem can say about it.
function Add-Failure {

    param($State, [string]$What, [string[]]$Why = @(), [string[]]$Fix = @(), $ErrorRecord = $null)

    $problem = Format-Problem -What $What -Why $Why -Fix $Fix -ErrorRecord $ErrorRecord -Stage $script:StageTitle

    Write-Log $problem 'FAIL'
    $State.failures = @($State.failures) + $problem
    Save-State $State
}

function Set-Status {

    param([string]$Stage, [string]$Step, [int]$Index = -1, [int]$Total = -1)
    
    # Every update carries the stage number: the progress window polls, and would miss one sent only at stage start.
    if ($Index -ge 0) {
        $script:StatusIndex = $Index
        $script:StatusTotal = $Total
    }
    elseif ($null -ne $script:StatusIndex) {
        $Index = $script:StatusIndex
        $Total = $script:StatusTotal
    }

    $statusObject = @{ stage = $Stage; step = $Step; index = $Index; total = $Total; time = (Get-Date -Format 'HH:mm:ss') }

    try {
        $statusObject | ConvertTo-Json | Set-Content -Path $script:StatusFile -Encoding UTF8
    }
    catch {}

    Write-Log "$Stage :: $Step"
}

# Stops a process with everything it started, plus anything still running from Folder. Stress tools such as y-cruncher launch a CPU-specific worker program; stopping only the launcher leaves the worker at full load.
function Stop-ProcessTree {

    param($Process, [string]$Folder = '')

    if ($Process) {
        & taskkill.exe /T /F /PID $Process.Id 2>$null | Out-Null

        try {
            if (-not $Process.HasExited) {
                $Process.Kill()
            }
        }
        catch {}
    }

    if ($Folder) {

        $root = $Folder.TrimEnd('\') + '\'

        Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($root, [StringComparison]::OrdinalIgnoreCase) } |
        ForEach-Object {
            Write-Log "Stopping leftover $($_.Path)" 'WARN'
            Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue
        }
    }

}

# Runs a process with a timeout; returns the exit code, or -1 on timeout/launch failure.
# $script:LastRunResult is left holding a sentence that says how it ended, for error messages.
function Invoke-Installer {

    param([string]$File, [string]$Arguments = '', [int]$TimeoutMinutes = 30, [switch]$Hidden)

    $programName = ($File -split '[\\/]')[-1]
    $script:LastRunResult = ''

    try {

        Write-Log "RUN $File $Arguments"
        $psi = @{ FilePath = $File; PassThru = $true }

        # Console tools (7-Zip) would otherwise open a window each run, flashing and stealing focus.
        if ($Hidden) {
            $psi.WindowStyle = 'Hidden'
        }

        if ($Arguments) {
            $psi.ArgumentList = $Arguments
        }
        
        $installerProcess = Start-Process @psi
        $installerProcess.Handle | Out-Null

        if (-not $installerProcess.WaitForExit($TimeoutMinutes * 60000)) {

            Write-Log "TIMEOUT after $TimeoutMinutes min: $File" 'WARN'
            $script:LastRunResult = "$programName was still running after $TimeoutMinutes minutes, so setup stopped it. It may have been waiting for a click, or downloading slowly. Command: $File $Arguments"

            # Kill the whole process tree: installers often start child processes that keep running.
            & taskkill.exe /T /F /PID $installerProcess.Id 2>$null | Out-Null

            try {
                if (-not $installerProcess.HasExited) {
                    $installerProcess.Kill()
                }
            }
            catch {}

            return -1
        }

        Write-Log "EXIT $($installerProcess.ExitCode): $File"
        $script:LastRunResult = "$programName ended with exit code $(Format-ErrorCode $installerProcess.ExitCode). Command: $File $Arguments"
        return $installerProcess.ExitCode

    }
    catch {
        Write-Log "Could not start ${File}: $_" 'WARN'
        $script:LastRunResult = "$programName could not be started: $_ Command: $File $Arguments"
        return -1
    }
}

# Spotify and a few others refuse to install elevated: run through a one-shot non-elevated task.
function Invoke-Unelevated {

    param([string]$File, [string]$Arguments = '', [int]$TimeoutMinutes = 15)

    $name = 'PCSetup-Unelevated'

    # New-ScheduledTaskAction rejects an empty argument string, so a lone space stands in for none.
    $taskArguments = if ($Arguments) {
        $Arguments
    }
    else {
        ' '
    }

    $taskAction = New-ScheduledTaskAction -Execute $File -Argument $taskArguments

    $taskPrincipal = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive -RunLevel Limited

    Register-ScheduledTask -TaskName $name -Action $taskAction -Principal $taskPrincipal -Force | Out-Null
    Start-ScheduledTask -TaskName $name

    $deadline = (Get-Date).AddMinutes($TimeoutMinutes)

    Start-Sleep -Seconds 5

    while ((Get-ScheduledTask -TaskName $name).State -eq 'Running' -and (Get-Date) -lt $deadline) {
        Start-Sleep -Seconds 5
    }

    $code = (Get-ScheduledTaskInfo -TaskName $name).LastTaskResult

    Unregister-ScheduledTask -TaskName $name -Confirm:$false

    return $code
}

function Test-Internet {

    # Microsoft's own connectivity-check host, the same one Windows uses to detect internet access.
    $probe = 'www.msftconnecttest.com'

    try {
        return [bool](Test-NetConnection -ComputerName $probe -Port 80 -InformationLevel Quiet -WarningAction SilentlyContinue)
    }
    catch {
        return $false
    }

}

# Branding: config\branding.json (company, support details, logo, colours)

# The built-in palette. Screens and the build sheet are written with these colours; branding.json can replace any of them, and Convert-Palette swaps them in one pass.
$script:PaletteDefaults = [ordered]@{
    background = '#0E1016'; panel = '#12151D'; surface = '#161A23'; border = '#262C3A'; field = '#1C2130'; fieldBorder = '#323A4E'
    text = '#E7EAF1'; textSecondary = '#C3C8D6'; muted = '#98A0B3'; accent1 = '#3B82F6'; accent2 = '#6366F1'; accent3 = '#8B5CF6'; sheetAccent = '#4F46E5'
}

function Get-Branding {

    $branding = $null

    try {
        $branding = Read-Config 'branding.json'
    }
    catch {}

    if (-not $branding) {
        $branding = [pscustomobject]@{}
    }

    $def = @{ company = ''; tagline = ''; productName = 'PC Setup'; model = 'Custom PC'; logo = ''; sheetFileName = 'Welcome to your new PC.pdf'; restorePointName = 'Factory setup' }
    
    foreach ($fieldName in $def.Keys) {
        if (-not $branding.PSObject.Properties[$fieldName] -or -not $branding.$fieldName) {
            $branding | Add-Member -NotePropertyName $fieldName -NotePropertyValue $def[$fieldName] -Force
        }
    }
    
    if (-not $branding.PSObject.Properties['support'] -or -not $branding.support) {
        $branding | Add-Member -NotePropertyName support -NotePropertyValue ([pscustomobject]@{}) -Force
    }
    
    return $branding
}

# Hex colours are only accepted as #RRGGBB, so branding.json can't inject markup into the screens.
function Get-Palette {

    param($Branding)

    $palette = [ordered]@{}

    foreach ($colorName in $script:PaletteDefaults.Keys) {
        $colorValue = if ($Branding -and $Branding.colors -and $Branding.colors.PSObject.Properties[$colorName]) {
            [string]$Branding.colors.$colorName
        }
        else {
            ''
        }

        $palette[$colorName] = if ($colorValue -match '^#[0-9A-Fa-f]{6}$') {
            $colorValue.ToUpperInvariant()
        }
        else {
            $script:PaletteDefaults[$colorName]
        }
    }

    return $palette

}

function Convert-Palette {

    param([string]$Text, $Palette)

    if (-not $Palette) {
        return $Text
    }

    $map = @{}

    foreach ($colorName in $script:PaletteDefaults.Keys) {
        $map[$script:PaletteDefaults[$colorName].ToUpperInvariant()] = $Palette[$colorName]
    }

    $rx = ($map.Keys | ForEach-Object { [regex]::Escape($_) }) -join '|'

    return [regex]::Replace($Text, $rx, {
        param($colorMatch)
        $map[$colorMatch.Value.ToUpperInvariant()]
    }, 'IgnoreCase')
}

# How easily two colours can be told apart: 1 (the same) to 21 (black on white), by the WCAG formula. Below 3 is hard to read.
function Get-ColorContrast {

    param([string]$FirstHex, [string]$SecondHex)

    $luminances = foreach ($hexColor in $FirstHex, $SecondHex) {

        $channels = foreach ($digitPosition in 1, 3, 5) {

            $channel = [Convert]::ToInt32($hexColor.Substring($digitPosition, 2), 16) / 255

            if ($channel -le 0.04045) {
                $channel / 12.92
            }
            else {
                [math]::Pow(($channel + 0.055) / 1.055, 2.4)
            }
        }

        0.2126 * $channels[0] + 0.7152 * $channels[1] + 0.0722 * $channels[2]
    }

    return (([math]::Max($luminances[0], $luminances[1]) + 0.05) / ([math]::Min($luminances[0], $luminances[1]) + 0.05))

}

# The colour for text and ticks on the accent gradient: white, unless a colour in the gradient is too light for it and dark text reads better.
function Get-AccentTextColor {

    param($Palette)

    $lowestContrast = @{}

    foreach ($textColor in '#FFFFFF', '#0E1016') {

        $contrasts = foreach ($colorName in 'accent1', 'accent2', 'accent3') {
            Get-ColorContrast $textColor $Palette[$colorName]
        }

        $lowestContrast[$textColor] = ($contrasts | Measure-Object -Minimum).Minimum
    }

    if ($lowestContrast['#FFFFFF'] -lt 3 -and $lowestContrast['#0E1016'] -gt $lowestContrast['#FFFFFF']) {
        return '#0E1016'
    }

    return '#FFFFFF'

}

# Windows title-bar colours are 0x00BBGGRR.
function ConvertTo-ColorRef {

    param([string]$Hex)

    $hexDigits = $Hex.TrimStart('#')
    return [Convert]::ToInt32($hexDigits.Substring(4, 2) + $hexDigits.Substring(2, 2) + $hexDigits.Substring(0, 2), 16)

}

# The logo named in branding.json (inside assets\), or $null.
function Get-LogoPath {

    param($Branding)

    if (-not $Branding -or -not $Branding.logo) {
        return $null
    }

    $name = Split-Path -Leaf ([string]$Branding.logo)   # file name only: no paths outside assets\

    # A logo picked in the Shop settings window is kept with the shop settings; one named by hand in branding.json is in assets\.
    foreach ($logoFolder in @($script:ShopFolder, (Join-Path $script:Bin 'assets'))) {

        $logoPath = Join-Path $logoFolder $name

        if (Test-Path -LiteralPath $logoPath) {
            return $logoPath
        }
    }

    return $null

}