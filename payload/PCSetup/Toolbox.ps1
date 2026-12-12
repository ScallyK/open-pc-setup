# Toolbox: PC and setup information, tests and tools for a PC after (or without) setup.

# Started from "PC Toolbox.cmd" in the drive's root. 

# The window only shows things and starts actions. Each action runs in Toolbox-Action.ps1 in its own hidden process, so long tests never freeze the window.

$ErrorActionPreference = 'Continue'

$me = New-Object Security.Principal.WindowsPrincipal ([Security.Principal.WindowsIdentity]::GetCurrent())

# Tests load hardware drivers and read protected settings, so the toolbox runs as administrator.
if (-not $me.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
	Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -ArgumentList "-STA -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`""
	exit
}

foreach ($libraryName in 'Common', 'Gui') {
	. "$PSScriptRoot\lib\$libraryName.ps1"
}

# The tests run programs from the setup folder as administrator, so it is locked first.
try {
	Protect-SetupFolder
}
catch {
	[void][System.Windows.MessageBox]::Show((Format-Problem -What 'The toolbox could not start.' -Why 'It runs programs as administrator, so it first locks down its folder, and that failed.' -Fix 'Restart the PC and try again.' -ErrorRecord $_), 'Toolbox', 'OK', 'Error')
	exit 1
}

New-Item -ItemType Directory -Path $script:LogDir -Force | Out-Null

$xaml = @'

<Window
	xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
	xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
  Title="Toolbox" Width="1180" Height="860" MinWidth="980" MinHeight="620" WindowStartupLocation="CenterScreen" Background="#0E1016" FontFamily="Segoe UI Variable Text, Segoe UI">
	
  <Grid>

		<Grid.RowDefinitions>
			<RowDefinition Height="Auto"/>
			<RowDefinition Height="*"/>
			<RowDefinition Height="Auto"/>
		</Grid.RowDefinitions>

		<Grid Margin="26,16,26,14">

			<Grid.ColumnDefinitions>
				<ColumnDefinition Width="Auto"/>
				<ColumnDefinition Width="*"/>
			</Grid.ColumnDefinitions>

			<Image x:Name="Logo" Height="60" RenderOptions.BitmapScalingMode="HighQuality"/>

			<StackPanel Grid.Column="1" Margin="18,0,0,0" VerticalAlignment="Center">
				<TextBlock x:Name="Head" FontSize="22" FontWeight="SemiBold"/>
				<TextBlock Style="{StaticResource Hint}" FontSize="13" Text="See this PC's details and setup record, or run its tests and tools again. They run from the USB drive, so keep it plugged in."/>
			</StackPanel>

		</Grid>

		<Rectangle Height="2" VerticalAlignment="Bottom" Fill="{StaticResource Brand}"/>

		<Grid Grid.Row="1" Margin="26,18,26,0">

			<Grid.ColumnDefinitions>
				<ColumnDefinition Width="*"/>
				<ColumnDefinition Width="20"/>
				<ColumnDefinition Width="370"/>
			</Grid.ColumnDefinitions>

			<ScrollViewer VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">

				<StackPanel x:Name="Info">
					<TextBlock x:Name="Loading" Style="{StaticResource Hint}" FontSize="13" Text="Reading this PC's information..."/>
				</StackPanel>

			</ScrollViewer>

			<ScrollViewer Grid.Column="2" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">

				<StackPanel>

					<Border Style="{StaticResource Card}">

						<StackPanel>
							<TextBlock Style="{StaticResource H}" Text="Build sheet"/>
							<TextBlock Style="{StaticResource Hint}" Text="Rebuilds the PDF from this PC and its latest test results, then puts it on the desktop and in the drive's Reports folder."/>
							<Button x:Name="Sheet" Content="Rebuild build sheet" Style="{StaticResource Primary}" Margin="0,10,0,0" HorizontalAlignment="Stretch"/>
						</StackPanel>

					</Border>

					<Border Style="{StaticResource Card}">

						<StackPanel>

							<TextBlock Style="{StaticResource H}" Text="Tests"/>
							<TextBlock Style="{StaticResource Hint}" Text="Results replace the old ones in this PC's setup record. Fans get loud during the stress tests."/>
							
                            <Grid Margin="0,10,0,0">

								<Grid.ColumnDefinitions>
									<ColumnDefinition Width="*"/>
									<ColumnDefinition Width="Auto"/>
								</Grid.ColumnDefinitions>

								<Button x:Name="StressCpu" Content="CPU and RAM stress test" Margin="0" HorizontalAlignment="Stretch"/>
								<ComboBox x:Name="Minutes" Grid.Column="1" Width="92" Margin="8,0,0,0"/>

							</Grid>

							<Button x:Name="StressGpu" Content="GPU stress test (5 min)" Margin="0,8,0,0" HorizontalAlignment="Stretch"/>
							<Button x:Name="Disk" Content="SSD speed test (30 s)" Margin="0,8,0,0" HorizontalAlignment="Stretch"/>
							<Button x:Name="Cinebench" Content="Cinebench CPU score (needs internet)" Margin="0,8,0,0" HorizontalAlignment="Stretch"/>

						</StackPanel>

					</Border>

					<Border Style="{StaticResource Card}">

						<StackPanel>
							<TextBlock Style="{StaticResource H}" Text="Checks and fixes"/>
							<Button x:Name="Health" Content="Health check" Margin="0,10,0,0" HorizontalAlignment="Stretch" ToolTip="RAM speed, Secure Boot, TPM, GPU slot, Resizable BAR, monitor cable, drive health, GPU-Z, missing drivers, crashes"/>
							<Button x:Name="Drivers" Content="Install missing drivers" Margin="0,8,0,0" HorizontalAlignment="Stretch" ToolTip="Applies the drive's universal driver pack to devices without a working driver"/>
							<Button x:Name="Updates" Content="Windows Update" Margin="0,8,0,0" HorizontalAlignment="Stretch"/>
						</StackPanel>

					</Border>

					<Border Style="{StaticResource Card}">

						<StackPanel>

							<TextBlock Style="{StaticResource H}" Text="Setup and logs"/>

							<Button x:Name="RunSetup" Content="Run full setup..." Margin="0,10,0,0" HorizontalAlignment="Stretch"/>
							<Button x:Name="SaveLogs" Content="Save logs to the drive" Margin="0,8,0,0" HorizontalAlignment="Stretch"/>
							<Button x:Name="ShopSettings" Content="Shop settings..." Margin="0,8,0,0" HorizontalAlignment="Stretch" ToolTip="Your shop's name, logo, colours, software and setup options, saved on the drive"/>
							
                            <Grid Margin="0,8,0,0">

								<Grid.ColumnDefinitions>
									<ColumnDefinition Width="*"/>
									<ColumnDefinition Width="8"/>
									<ColumnDefinition Width="*"/>
								</Grid.ColumnDefinitions>

								<Button x:Name="OpenLogs" Content="Logs folder" Margin="0" HorizontalAlignment="Stretch"/>
								<Button x:Name="OpenReport" Grid.Column="2" Content="Last report" Margin="0" HorizontalAlignment="Stretch"/>

							</Grid>

							<Button x:Name="Refresh" Content="Refresh information" Margin="0,8,0,0" HorizontalAlignment="Stretch"/>

						</StackPanel>

					</Border>

				</StackPanel>

			</ScrollViewer>

		</Grid>

		<Border Grid.Row="2" BorderBrush="#262C3A" BorderThickness="0,1,0,0" Padding="26,12,26,16" Background="#12151D" Margin="0,8,0,0">

			<StackPanel>
				<TextBlock x:Name="Status" Style="{StaticResource Hint}" FontSize="13" Margin="0,0,0,8" Text="Ready."/>
				<TextBox x:Name="Output" IsReadOnly="True" Height="170" TextWrapping="Wrap" VerticalContentAlignment="Top" VerticalScrollBarVisibility="Auto" FontFamily="Cascadia Mono, Consolas" FontSize="12"/>
			</StackPanel>

		</Border>

	</Grid>

</Window>
'@

$window = New-Window $xaml
$toolName = "$($script:Branding.productName) Toolbox"
$window.Title = $toolName
$window.FindName('Head').Text = $toolName

Set-Logo $window.FindName('Logo')

$minutes = $window.FindName('Minutes')

foreach ($minuteChoice in 10, 20, 30) {
	[void]$minutes.Items.Add("$minuteChoice min")
}

$minutes.SelectedIndex = 0

# Shared by the click handlers and the timer. Handlers can't call this script's functions, so everything they need is here: controls, paths, and scriptblocks that only use cmdlets and .NET.
$ui = @{
	window = $window; info = $window.FindName('Info'); status = $window.FindName('Status'); output = $window.FindName('Output'); minutes = $minutes
	buttons = @('Sheet', 'StressCpu', 'StressGpu', 'Disk', 'Cinebench', 'Health', 'Drivers', 'Updates', 'RunSetup', 'SaveLogs', 'Refresh' | ForEach-Object { $window.FindName($_) })
	worker = Join-Path $PSScriptRoot 'Toolbox-Action.ps1'; starter = Join-Path $PSScriptRoot 'Start-PCSetup.ps1'; shop = Join-Path $PSScriptRoot 'Shop.ps1'
	resultFile = Join-Path $script:Work 'toolbox-result.json'; statusFile = $script:StatusFile
	logDir = $script:LogDir; report = Join-Path $script:Work 'report.txt'
	proc = $null; action = ''; name = $toolName; muted = $script:Palette['muted']; text = $script:Palette['text']
}

$ui.append = {
	param([string]$Text)
	$ui.output.AppendText($Text + "`r`n")
	$ui.output.ScrollToEnd()
}.GetNewClosure()

$ui.render = {

	param($Sections)
	$ui.info.Children.Clear()
	$conv = New-Object System.Windows.Media.BrushConverter
	$colors = @{ ok = '#5BD69B'; warn = '#FFB35C'; bad = '#FF6B81'; '' = $ui.text }

	foreach ($sec in @($Sections)) {
		$card = New-Object System.Windows.Controls.Border
		$card.Style = $ui.window.FindResource('Card')
		$sp = New-Object System.Windows.Controls.StackPanel
		$heading = New-Object System.Windows.Controls.TextBlock
		$heading.Text = [string]$sec.title
		$heading.Style = $ui.window.FindResource('H')
		$heading.Margin = '0,0,0,6'
		[void]$sp.Children.Add($heading)

		foreach ($row in @($sec.rows)) {
			$rowGrid = New-Object System.Windows.Controls.Grid
			$rowGrid.Margin = '0,3,0,3'
			$c1 = New-Object System.Windows.Controls.ColumnDefinition
			$c1.Width = '190'
			$c2 = New-Object System.Windows.Controls.ColumnDefinition
			$c2.Width = '*'
			[void]$rowGrid.ColumnDefinitions.Add($c1)
			[void]$rowGrid.ColumnDefinitions.Add($c2)
			$labelText = New-Object System.Windows.Controls.TextBlock
			$labelText.Text = [string]$row.l
			$labelText.Foreground = $conv.ConvertFromString($ui.muted)
			$labelText.TextWrapping = 'Wrap'
			$valueText = New-Object System.Windows.Controls.TextBlock
			$valueText.Text = [string]$row.v
			$valueText.TextWrapping = 'Wrap'

			$key = if ($colors.ContainsKey([string]$row.s)) {
				[string]$row.s
			}
			else {
				''
			}

			$valueText.Foreground = $conv.ConvertFromString($colors[$key])
			[System.Windows.Controls.Grid]::SetColumn($valueText, 1)
			[void]$rowGrid.Children.Add($labelText)
			[void]$rowGrid.Children.Add($valueText)
			[void]$sp.Children.Add($rowGrid)
		}

		$card.Child = $sp
		[void]$ui.info.Children.Add($card)

	}

}.GetNewClosure()

$ui.start = {

	param([string]$Action, [string]$Label)

	if ($ui.proc -and -not $ui.proc.HasExited) {
		return
	}

	Remove-Item -LiteralPath $ui.resultFile -Force -ErrorAction SilentlyContinue

	foreach ($buttonInfo in $ui.buttons) {
		$buttonInfo.IsEnabled = $false
	}

	$ui.action = $Action
	$min = [int](([string]$ui.minutes.SelectedItem) -replace '\D', '')

	if (-not $min) {
		$min = 10
	}
    
	if ($Action -ne 'Info') {
		& $ui.append ("[{0}] {1}..." -f (Get-Date -Format 'HH:mm'), $Label)
	}

	$ui.status.Text = "$Label..."
	$ui.proc = Start-Process powershell.exe -WindowStyle Hidden -PassThru -ArgumentList "-STA -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$($ui.worker)`" -Action $Action -ResultFile `"$($ui.resultFile)`" -Minutes $min"

	# Windows PowerShell 5.1 only reports the exit code later if the process handle is read now.
	[void]$ui.proc.Handle

}.GetNewClosure()

# Progress while an action runs, and its result when it ends.
$timer = New-Object System.Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromSeconds(1)

$timer.Add_Tick({

		if (-not $ui.proc) {
			return
		}

		if (-not $ui.proc.HasExited) {
			try {
				$st = Get-Content -LiteralPath $ui.statusFile -Raw -ErrorAction Stop | ConvertFrom-Json

				if ($st.stage -and $st.stage -ne 'EXIT') {
					$ui.status.Text = "$($st.stage): $($st.step)  ($($st.time))"
				}
			}
			catch {}
			return
		}

		$action = $ui.action
		$exitCode = $ui.proc.ExitCode
		$ui.proc = $null

		foreach ($buttonInfo in $ui.buttons) {
			$buttonInfo.IsEnabled = $true
		}

		$res = $null

		try {
			$res = Get-Content -LiteralPath $ui.resultFile -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json
		}
		catch {}
    
		if (-not $res) {
			& $ui.append "    ! $action stopped without a result (exit code $exitCode). It was closed, or crashed before it could say why."
			& $ui.append '      What to do: check that the setup drive is plugged in, then try again. An antivirus program can also stop it.'
			& $ui.append "      The last lines of the log ($($ui.logDir)\setup.log):"

			foreach ($logLine in @(Get-Content -LiteralPath "$($ui.logDir)\setup.log" -Tail 10 -ErrorAction SilentlyContinue)) {
				& $ui.append "        $logLine"
			}

			$ui.status.Text = 'Ready.'
			return
		}

		if ($action -eq 'Info') {
			& $ui.render $res.sections
			$ui.status.Text = "Ready. Information read at $($res.time)."
			return
		}

		# A failed action gets a "!" in front of its title so it stands out in the log.
		$failMark = if ($res.ok) {
			''
		}
		else {
			'! '
		}

		& $ui.append ("    {0}{1}" -f $failMark, $res.title)
    
		foreach ($labelText in @($res.lines)) {
			if ($labelText) {
				# One result can run over several lines, and each is indented.
				foreach ($labelLine in ([string]$labelText -split "`r?`n")) {
					& $ui.append "      $labelLine"
				}
			}
		}

		$ui.status.Text = "Ready. Last: $($res.title)"
   
		# Test results and fixes change what the information panel shows.
		if ($action -ne 'SaveLogs') {
			& $ui.start 'Info' 'Refreshing information'
		}

	}.GetNewClosure())

$timer.Start()

$labels = @{ Sheet = 'Rebuilding the build sheet'; StressCpu = 'CPU and RAM stress test'; StressGpu = 'GPU stress test'; Disk = 'SSD speed test'
	Cinebench = 'Cinebench'; Health = 'Health check'; Drivers = 'Installing missing drivers'; Updates = 'Windows Update'; SaveLogs = 'Saving logs to the drive'; Refresh = 'Refreshing information' 
}
foreach ($name in $labels.Keys) {
	$action = if ($name -eq 'Refresh') {
		'Info'
	}
	else {
		$name
	}

	$label = $labels[$name]
	$window.FindName($name).Add_Click({ & $ui.start $action $label }.GetNewClosure())
}

$window.FindName('RunSetup').Add_Click({
		$msg = "Run the full setup on this PC?`n`nIt opens the setup window (PC owner, software) and then installs drivers, apps and updates, restarts, and runs the stress tests. If setup already finished here, its old record is kept as a copy and a new setup starts.`n`nOn a PC that already has Windows, setup also removes OneDrive and Windows' extra apps, turns off most startup apps and changes Windows settings. Files on the desktop and saved Wi-Fi networks are kept."

		if ([System.Windows.MessageBox]::Show($ui.window, $msg, $ui.name, 'YesNo', 'Question') -ne 'Yes') {
			return
		}

		Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$($ui.starter)`" -Confirmed"
		& $ui.append ("[{0}] Full setup started. Its window opens in a moment." -f (Get-Date -Format 'HH:mm'))
	}.GetNewClosure())

# The Shop settings window edits the settings on the drive the toolbox runs from.
$window.FindName('ShopSettings').Add_Click({
		Start-Process powershell.exe -WindowStyle Hidden -ArgumentList "-STA -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$($ui.shop)`""
	}.GetNewClosure())

$window.FindName('OpenLogs').Add_Click({ Start-Process explorer.exe $ui.logDir }.GetNewClosure())

$window.FindName('OpenReport').Add_Click({
		if (Test-Path -LiteralPath $ui.report) {
			Start-Process notepad.exe "`"$($ui.report)`""
		}
		else {
			& $ui.append '    No setup report on this PC yet.'
		}
	}.GetNewClosure())

# A running test keeps going if the window closes; say so instead of leaving it unnoticed.
$window.Add_Closing({
		param($sender, $closingArgs)
		if ($ui.proc -and -not $ui.proc.HasExited) {
			$answer = [System.Windows.MessageBox]::Show($ui.window, 'An action is still running. Close the toolbox and stop it?', $ui.name, 'YesNo', 'Warning')

			if ($answer -ne 'Yes') {
				$closingArgs.Cancel = $true
				return
			}

			& taskkill.exe /T /F /PID $ui.proc.Id 2>$null | Out-Null
		}
	}.GetNewClosure())

$window.Add_ContentRendered({ & $ui.start 'Info' 'Reading this PC' }.GetNewClosure())

[void]$window.ShowDialog()
$timer.Stop()