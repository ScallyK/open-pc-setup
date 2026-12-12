# Open PC Setup: a window for building the USB drive on Windows, for anyone who would rather not use the command line.
#
# Start it by double-clicking "Build USB.cmd" in the project folder.
#
# The window only runs build\make-usb.ps1, one step at a time in the background, and shows what it prints. It never writes to a drive itself, so make-usb.ps1's checks still decide which drive is safe to write to.

# Stop on the first error, so a problem never goes unnoticed.
$ErrorActionPreference = 'Stop'

# The drive builder script. Its functions are loaded here to check the drive before starting, and it runs as its own process for each step.
$script:BuilderScriptPath = Join-Path $PSScriptRoot 'make-usb.ps1'

. $script:BuilderScriptPath

# The steps the window offers, in the order "make-usb.ps1 all" runs them. The universal driver pack comes before the scripts step, because the scripts step copies it to the drive.
$script:BuildSteps = @(
    @{ Command = 'ventoy'; Label = 'Windows ISO, boot menu and answer file'; TickedByDefault = $true }
    @{ Command = 'universal'; Label = 'Universal driver pack from your Library (needs Python 3 and 7-Zip)'; TickedByDefault = $false }
    @{ Command = 'scripts'; Label = 'Setup scripts and your Installers folder'; TickedByDefault = $true }
    @{ Command = 'library'; Label = 'Library (motherboard drivers and offline installers)'; TickedByDefault = $true }
    @{ Command = 'tools'; Label = 'Test tools (downloaded from each publisher)'; TickedByDefault = $true }
    @{ Command = 'linux'; Label = 'Linux and Memtest86+ boot images (downloaded)'; TickedByDefault = $true }
    @{ Command = 'verify'; Label = 'Check the drive afterwards'; TickedByDefault = $true }
)

# The window's layout. The named controls are looked up by name once the window is loaded.
$script:BuilderWindowLayout = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Open PC Setup - Build USB drive" Width="760" Height="700" MinWidth="560" MinHeight="520"
        WindowStartupLocation="CenterScreen" FontSize="13">

    <Grid Margin="16">

        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
        </Grid.RowDefinitions>

        <TextBlock Grid.Row="0" Text="Windows 11 ISO" FontWeight="SemiBold"/>

        <DockPanel Grid.Row="1" Margin="0,4,0,14">
            <Button x:Name="BrowseIso" DockPanel.Dock="Right" Content="Browse..." Width="100" Margin="8,0,0,0"/>
            <TextBox x:Name="IsoPath" Height="26" VerticalContentAlignment="Center"/>
        </DockPanel>

        <TextBlock Grid.Row="2" Text="USB drive" FontWeight="SemiBold"/>

        <DockPanel Grid.Row="3" Margin="0,4,0,14">
            <Button x:Name="RecheckDrive" DockPanel.Dock="Right" Content="Check again" Width="100" Margin="8,0,0,0" VerticalAlignment="Top"/>
            <TextBlock x:Name="DriveStatus" TextWrapping="Wrap" VerticalAlignment="Center"/>
        </DockPanel>

        <TextBlock Grid.Row="4" Text="Steps" FontWeight="SemiBold"/>

        <StackPanel x:Name="Steps" Grid.Row="5" Margin="0,4,0,14"/>

        <DockPanel Grid.Row="6" Margin="0,0,0,10">
            <Button x:Name="StartBuild" DockPanel.Dock="Left" Content="Start" Width="110" Height="30" FontWeight="SemiBold"/>
            <Button x:Name="ShopSettings" DockPanel.Dock="Right" Content="Shop settings..." Width="120" Height="30" ToolTip="Your shop's name, logo, colours, software and setup options. Saved in build\shop and copied to the drive by the scripts step."/>
            <TextBlock x:Name="RunStatus" Margin="12,0,0,0" VerticalAlignment="Center" TextWrapping="Wrap"/>
        </DockPanel>

        <TextBox x:Name="BuildLog" Grid.Row="7" IsReadOnly="True" FontFamily="Consolas" FontSize="12"
                 VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto" TextWrapping="NoWrap"/>

    </Grid>

</Window>
'@

# The controls the code works with, by the names given in the layout above.
$script:BuilderControlNames = @('IsoPath', 'BrowseIso', 'DriveStatus', 'RecheckDrive', 'Steps', 'StartBuild', 'RunStatus', 'BuildLog', 'ShopSettings')


# Joins arguments for a new process, putting quotes around any with spaces so a path like "C:\Users\Sam\Win 11.iso" arrives as one argument.
# Windows file names cannot contain quotes, and the paths passed here are always files (never ending in a backslash, which would escape the closing quote), so no other escaping is needed.
function Join-ProcessArguments {

    param([string[]]$ProcessArguments)

    $quotedArguments = foreach ($processArgument in $ProcessArguments) {

        if ($processArgument -match '\s' -or $processArgument -eq '') {
            '"' + $processArgument + '"'
        }
        else {
            $processArgument
        }
    }

    return ($quotedArguments -join ' ')

}


# Returns the PowerShell arguments that run one make-usb.ps1 step. Only the ventoy step takes the ISO.
function Get-StepArguments {

    param([string]$StepCommand, [string]$WindowsIsoPath)

    $stepArguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $script:BuilderScriptPath, $StepCommand)

    if ($StepCommand -eq 'ventoy') {
        $stepArguments += $WindowsIsoPath
    }

    return (Join-ProcessArguments $stepArguments)

}


# Returns the label the window shows for a step.
function Get-StepLabel {

    param([string]$StepCommand)

    $matchingStep = $script:BuildSteps | Where-Object { $_.Command -eq $StepCommand }

    return $matchingStep.Label

}


# Returns why the build cannot start yet, or an empty text when it can.
function Test-BuildRequest {

    param([string[]]$SelectedCommands, [string]$WindowsIsoPath)

    if (@($SelectedCommands).Count -eq 0) {
        return 'Tick at least one step.'
    }

    # Only the first step needs the ISO, so the others can be rerun without it (for example after changing the setup scripts).
    if ($SelectedCommands -contains 'ventoy') {

        if (-not $WindowsIsoPath -or -not (Test-Path -LiteralPath $WindowsIsoPath -PathType Leaf)) {

            $isoProblem = 'Pick the Windows 11 ISO first. Download it from microsoft.com/software-download/windows11, then click Browse. If the drive already has Windows on it, untick the first step instead.'

            # A path was given, but there is no file there.
            if ($WindowsIsoPath) {
                $isoProblem = "There is no file at $WindowsIsoPath. It may have been moved, renamed or deleted. Click Browse and pick the Windows 11 ISO again."
            }

            return $isoProblem
        }
    }

    return ''

}


# Runs make-usb.ps1's own drive checks and returns whether the drive is ready, with the text to show: the drive's description, or why it was refused.
# The settings file can be given for the tests; normally it is the same one make-usb.ps1 uses.
function Get-DriveStatus {

    param([string]$ConfigPath = '')

    if (-not $ConfigPath) {
        $ConfigPath = Get-BuildConfigPath
    }

    try {
        $script:Config = Import-BuildConfig $ConfigPath

        # Assert-VentoyDrive describes the drive it found with Write-Host. "6>&1" catches that text so the window can show it.
        $driveDescription = @(Assert-VentoyDrive 6>&1 | ForEach-Object { [string]$_ }) -join ' '

        return @{ Ready = $true; Text = $driveDescription }
    }
    catch {
        return @{ Ready = $false; Text = $_.Exception.Message }
    }

}


# Starts one make-usb.ps1 step as its own PowerShell process and returns the process. What it prints goes to two log files that the window reads as they grow.
function Start-BuildStep {

    param([string]$StepCommand, [string]$WindowsIsoPath, [string]$OutputLogPath, [string]$ErrorLogPath)

    # The same PowerShell that runs this window runs the step.
    $powerShellProgram = (Get-Process -Id $PID).Path

    # -NoNewWindow shares this window's hidden console, so no console window flashes up for each step.
    $stepProcess = Start-Process -FilePath $powerShellProgram -ArgumentList (Get-StepArguments $StepCommand $WindowsIsoPath) -RedirectStandardOutput $OutputLogPath -RedirectStandardError $ErrorLogPath -NoNewWindow -PassThru

    # Windows PowerShell 5.1 only reports the exit code later if the process handle is read now.
    [void]$stepProcess.Handle

    return $stepProcess

}


# Returns the text added to a log file since the last read, and moves the read position past it. The file is opened so the running step can keep writing to it.
function Read-NewLogText {

    param([string]$LogPath, [ref]$ReadPosition)

    if (-not (Test-Path -LiteralPath $LogPath)) {
        return ''
    }

    $logStream = New-Object IO.FileStream($LogPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)

    try {
        [void]$logStream.Seek($ReadPosition.Value, [IO.SeekOrigin]::Begin)

        $logReader = New-Object IO.StreamReader($logStream)
        $newLogText = $logReader.ReadToEnd()

        $ReadPosition.Value = $logStream.Position

        return $newLogText
    }
    finally {
        $logStream.Dispose()
    }

}


# The window (only when the script is run, not when the tests load its functions)

if ($MyInvocation.InvocationName -eq '.') {
    return
}

if ($env:OS -ne 'Windows_NT') {
    Write-Host 'The Build USB window needs Windows. On macOS and Linux, use build/make-usb.sh.'
    exit 1
}

Add-Type -AssemblyName PresentationFramework


# Adds text to the log box and scrolls to it.
function Add-LogText {

    param([string]$LogText)

    if (-not $LogText) {
        return
    }

    $script:Controls.BuildLog.AppendText($LogText)
    $script:Controls.BuildLog.ScrollToEnd()

}


# Shows a message next to the Start button, in red for a problem.
function Set-RunStatus {

    param([string]$StatusText, [switch]$IsProblem, [switch]$IsDone)

    $script:Controls.RunStatus.Text = $StatusText
    $script:Controls.RunStatus.FontSize = 13
    $script:Controls.RunStatus.FontWeight = 'Normal'

    if ($IsProblem) {
        $script:Controls.RunStatus.Foreground = [Windows.Media.Brushes]::Firebrick
    }
    elseif ($IsDone) {
        $script:Controls.RunStatus.Foreground = [Windows.Media.Brushes]::ForestGreen
        $script:Controls.RunStatus.FontSize = 18
        $script:Controls.RunStatus.FontWeight = 'Bold'
    }
    else {
        $script:Controls.RunStatus.Foreground = [Windows.Media.Brushes]::Black
    }

}


# Checks the drive and shows the result: green with the drive's description, or red with why it was refused.
function Update-DriveStatus {

    $driveStatus = Get-DriveStatus

    $script:Controls.DriveStatus.Text = $driveStatus.Text

    if ($driveStatus.Ready) {
        $script:Controls.DriveStatus.Foreground = [Windows.Media.Brushes]::ForestGreen
    }
    else {
        $script:Controls.DriveStatus.Foreground = [Windows.Media.Brushes]::Firebrick
    }

    return $driveStatus

}


# Turns the controls off while a build runs, and back on afterwards, so the settings cannot change halfway through.
function Set-ControlsEnabled {

    param([bool]$ControlsEnabled)

    foreach ($controlName in @('IsoPath', 'BrowseIso', 'RecheckDrive', 'Steps', 'StartBuild')) {
        $script:Controls[$controlName].IsEnabled = $ControlsEnabled
    }

}


# Ends a build: turns the controls back on and says how it went.
function Complete-Build {

    param([bool]$BuildSucceeded, [string]$StatusText)

    $script:RunningProcess = $null
    Set-ControlsEnabled $true

    if ($BuildSucceeded) {
        Set-RunStatus $StatusText -IsDone
        [void]$script:Window.Activate()
        [void][Windows.MessageBox]::Show($script:Window, "All done. Your USB drive is ready to use.`n`nBefore unplugging it, right-click the drive in File Explorer and choose Eject.", 'USB drive ready', 'OK', 'Information')
    }
    else {
        Set-RunStatus $StatusText -IsProblem
    }

}


# Starts the next ticked step, or ends the build when none are left.
function Start-NextBuildStep {

    if ($script:PendingCommands.Count -eq 0) {
        Complete-Build $true 'USB drive ready. You can eject it now.'
        return
    }

    $script:CurrentCommand = $script:PendingCommands.Dequeue()
    $currentLabel = Get-StepLabel $script:CurrentCommand

    Set-RunStatus "Running: $currentLabel..."
    Add-LogText "`r`n=== $currentLabel ===`r`n"

    # Each step writes to fresh log files in the user's temporary folder.
    $script:OutputLogPath = Join-Path $env:TEMP "open-pc-setup-build-$($script:CurrentCommand).log"
    $script:ErrorLogPath = Join-Path $env:TEMP "open-pc-setup-build-$($script:CurrentCommand).errors.log"
    $script:OutputReadPosition = [int64]0

    foreach ($oldLogPath in @($script:OutputLogPath, $script:ErrorLogPath)) {

        if (Test-Path -LiteralPath $oldLogPath) {
            Remove-Item -LiteralPath $oldLogPath -Force
        }
    }

    $script:RunningProcess = Start-BuildStep $script:CurrentCommand $script:Controls.IsoPath.Text $script:OutputLogPath $script:ErrorLogPath

}


try {

    $script:Window = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader ([xml]$script:BuilderWindowLayout)))
    $script:Controls = @{}

    foreach ($controlName in $script:BuilderControlNames) {
        $script:Controls[$controlName] = $script:Window.FindName($controlName)
    }

    # One tick box per step, ticked or not as listed in $script:BuildSteps.
    $script:StepCheckBoxes = @{}

    foreach ($buildStep in $script:BuildSteps) {

        $stepCheckBox = New-Object Windows.Controls.CheckBox
        $stepCheckBox.Content = $buildStep.Label
        $stepCheckBox.IsChecked = $buildStep.TickedByDefault
        $stepCheckBox.Margin = New-Object Windows.Thickness 0, 3, 0, 3

        [void]$script:Controls.Steps.Children.Add($stepCheckBox)
        $script:StepCheckBoxes[$buildStep.Command] = $stepCheckBox
    }

    $script:RunningProcess = $null
    $script:PendingCommands = New-Object 'System.Collections.Generic.Queue[string]'

    $script:Controls.BrowseIso.Add_Click({

            $isoDialog = New-Object Microsoft.Win32.OpenFileDialog
            $isoDialog.Title = 'Pick the Windows 11 ISO'
            $isoDialog.Filter = 'Windows ISO (*.iso)|*.iso'
            $isoDialog.InitialDirectory = Join-Path $env:USERPROFILE 'Downloads'

            if ($isoDialog.ShowDialog($script:Window)) {
                $script:Controls.IsoPath.Text = $isoDialog.FileName
            }
        })

    # Shop settings are edited in build\shop here. The scripts step copies them to the drive.
    $script:Controls.ShopSettings.Add_Click({

            $shopWindowScript = Join-RelativePath $script:ProjectRoot 'payload/PCSetup/Shop.ps1'
            $projectShopFolder = Join-RelativePath $script:ProjectRoot 'build/shop'

            Start-Process powershell.exe -WindowStyle Hidden -ArgumentList "-STA -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$shopWindowScript`" -ShopFolder `"$projectShopFolder`""
        })

    $script:Controls.RecheckDrive.Add_Click({

            [void](Update-DriveStatus)
        })

    $script:Controls.StartBuild.Add_Click({

            $selectedCommands = @($script:BuildSteps | Where-Object { $script:StepCheckBoxes[$_.Command].IsChecked } | ForEach-Object { $_.Command })
            $requestProblem = Test-BuildRequest $selectedCommands $script:Controls.IsoPath.Text

            if ($requestProblem) {
                Set-RunStatus $requestProblem -IsProblem
                return
            }

            # The drive is checked again in case it was unplugged or swapped since the window opened. Each step also checks it again before writing.
            $driveStatus = Update-DriveStatus

            if (-not $driveStatus.Ready) {
                Set-RunStatus 'Nothing was started, because the USB drive failed its checks. The red text above says why and how to fix it. Then click Check again.' -IsProblem
                return
            }

            $script:PendingCommands.Clear()

            foreach ($selectedCommand in $selectedCommands) {
                $script:PendingCommands.Enqueue($selectedCommand)
            }

            $script:Controls.BuildLog.Clear()
            Set-ControlsEnabled $false
            Start-NextBuildStep
        })

    # Twice a second, the log box gets what the running step has printed since the last look. When the step ends, the next one starts, or the build stops if it failed.
    $logTimer = New-Object Windows.Threading.DispatcherTimer
    $logTimer.Interval = [TimeSpan]::FromMilliseconds(500)

    $logTimer.Add_Tick({

            if (-not $script:RunningProcess) {
                return
            }

            Add-LogText (Read-NewLogText $script:OutputLogPath ([ref]$script:OutputReadPosition))

            if (-not $script:RunningProcess.HasExited) {
                return
            }

            # The step has ended: show the last of its output and any errors, then move on.
            Add-LogText (Read-NewLogText $script:OutputLogPath ([ref]$script:OutputReadPosition))

            $errorReadPosition = [int64]0
            Add-LogText (Read-NewLogText $script:ErrorLogPath ([ref]$errorReadPosition))

            $stepExitCode = $script:RunningProcess.ExitCode
            $script:RunningProcess = $null

            if ($stepExitCode -ne 0) {
                Complete-Build $false "Stopped: '$(Get-StepLabel $script:CurrentCommand)' did not finish (exit code $stepExitCode). The log below says why, and what to do about it. The steps before it are done. To try again, untick them and click Start. Full log: $script:OutputLogPath"
                return
            }

            Start-NextBuildStep
        })

    $logTimer.Start()

    # Closing the window during a build asks first, then stops the step and everything it started (downloads, copies).
    $script:Window.Add_Closing({

            param($eventSource, $closingEvent)

            if (-not $script:RunningProcess) {
                return
            }

            $closeAnswer = [Windows.MessageBox]::Show('A step is still running. Stop it and close? Anything half-copied or half-downloaded is finished the next time you run that step.', 'Build USB drive', 'YesNo', 'Warning')

            if ($closeAnswer -ne 'Yes') {
                $closingEvent.Cancel = $true
                return
            }

            # /T stops the step's own downloads and copies too, not just the step's PowerShell.
            & taskkill.exe /PID $script:RunningProcess.Id /T /F | Out-Null
        })

    [void](Update-DriveStatus)

    [void]$script:Window.ShowDialog()
}
catch {
    [void][Windows.MessageBox]::Show("The Build USB window could not start.`n`nWhy:`n  $($_.Exception.Message)`n`nWhat to do:`n  Close it and open Build USB.cmd again. If it fails the same way, download the project again in case a file is damaged, or build the drive from PowerShell with build\make-usb.ps1.`n`nDetails:`n  Error type: $($_.Exception.GetType().FullName)`n  Where: line $($_.InvocationInfo.ScriptLineNumber): $(([string]$_.InvocationInfo.Line).Trim())", 'Build USB drive', 'OK', 'Error')
    exit 1
}