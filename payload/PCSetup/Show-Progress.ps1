
# Small always-visible status window. Polls status.json written by Main.ps1.
. "$PSScriptRoot\lib\Common.ps1"

$branding = Get-Branding
$palette = Get-Palette $branding

Add-Type -AssemblyName PresentationFramework

$xaml = @"

<Window
	xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
	xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
  Title="$([Security.SecurityElement]::Escape($branding.productName)) is running" Width="640" SizeToContent="Height" Background="#0E1016" WindowStartupLocation="Manual" Left="30" Top="30" ResizeMode="CanMinimize" FontFamily="Segoe UI Variable Text, Segoe UI">
	
  <Grid>

		<Grid.RowDefinitions>
			<RowDefinition Height="Auto"/>
			<RowDefinition Height="Auto"/>
		</Grid.RowDefinitions>

		<Grid Margin="22,18,22,18">

			<Grid.ColumnDefinitions>
				<ColumnDefinition Width="Auto"/>
				<ColumnDefinition Width="*"/>
			</Grid.ColumnDefinitions>

			<Image x:Name="Logo" Height="62" Margin="0,0,18,0" VerticalAlignment="Top" RenderOptions.BitmapScalingMode="HighQuality"/>

			<StackPanel Grid.Column="1">

				<TextBlock x:Name="Count" Foreground="#98A0B3" FontSize="12"/>
				<TextBlock x:Name="Stage" Foreground="#E7EAF1" FontSize="19" FontWeight="SemiBold" TextWrapping="Wrap" Margin="0,2,0,0"/>
				<TextBlock x:Name="Step" Foreground="#C3C8D6" TextWrapping="Wrap" Margin="0,4,0,12"/>

				<ProgressBar x:Name="Bar" Height="10" Minimum="0" Maximum="1">

					<ProgressBar.Template>

						<ControlTemplate TargetType="ProgressBar">

							<Grid>

								<Border x:Name="PART_Track" CornerRadius="5" Background="#20263A"/>
								<Border x:Name="PART_Indicator" CornerRadius="5" HorizontalAlignment="Left">

									<Border.Background>

										<LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
											<GradientStop Color="#3B82F6" Offset="0"/>
											<GradientStop Color="#6366F1" Offset="0.5"/>
											<GradientStop Color="#8B5CF6" Offset="1"/>
										</LinearGradientBrush>

									</Border.Background>

								</Border>

							</Grid>

						</ControlTemplate>

					</ProgressBar.Template>

				</ProgressBar>

			</StackPanel>

		</Grid>

		<Border Grid.Row="1" Background="#12151D" BorderBrush="#262C3A" BorderThickness="0,1,0,0" Padding="22,10">
			<TextBlock Foreground="#98A0B3" FontSize="12" TextWrapping="Wrap" Text="Please leave this PC on. Any window that needs you will appear on top."/>
		</Border>

	</Grid>

</Window>
"@

$script:CaptionBg = ConvertTo-ColorRef $palette.background

$window = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader ([xml](Convert-Palette $xaml $palette))))
$stage = $window.FindName('Stage')
$step = $window.FindName('Step')
$bar = $window.FindName('Bar')
$count = $window.FindName('Count')
$logo = Get-LogoPath $branding

if ($logo) {
    $bi = New-Object System.Windows.Media.Imaging.BitmapImage
    $bi.BeginInit()
    $bi.UriSource = [Uri]$logo
    $bi.CacheOption = 'OnLoad'
    $bi.EndInit()
    $window.FindName('Logo').Source = $bi
}

else { 
    $window.FindName('Logo').Visibility = 'Collapsed' 
}

$file = 'C:\ProgramData\PCSetup\status.json'
$timer = New-Object System.Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromSeconds(2)

$timer.Add_Tick({

        try {
            $status = Get-Content -LiteralPath $file -Raw -ErrorAction Stop | ConvertFrom-Json

            if ($status.stage -eq 'EXIT') {
                $script:done = $true
                $timer.Stop()
                $window.Close()
                return
            }

            $stage.Text = $status.stage
            $step.Text = "$($status.step)  ($($status.time))"

            if ($status.total -gt 0) {
                $bar.Maximum = $status.total
                $bar.Value = $status.index
                $count.Text = "STEP $($status.index) OF $($status.total)"
            }
        }

        catch {}

    })


# Closing it by accident would hide progress until the next sign-in, so the X minimizes instead.
$script:done = $false

$window.Add_Closing({
    param($senderObject, $closingArgs)

    if (-not $script:done) {
        $closingArgs.Cancel = $true
        $window.WindowState = 'Minimized'
    }
})

$window.Add_SourceInitialized({

        try {
            Add-Type -Namespace PCS -Name Dwm -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr h, int a, ref int v, int s);' -ErrorAction SilentlyContinue
            $windowHandle = (New-Object System.Windows.Interop.WindowInteropHelper $window).Handle
            $on = 1
            [void][PCS.Dwm]::DwmSetWindowAttribute($windowHandle, 20, [ref]$on, 4)
            $bg = $script:CaptionBg
            [void][PCS.Dwm]::DwmSetWindowAttribute($windowHandle, 35, [ref]$bg, 4)
        }

        catch {}
        
    })

$timer.Start()

[void]$window.ShowDialog()