
# WPF dialogs. Requires an STA PowerShell process.

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

$script:Branding = Get-Branding
$script:Palette = Get-Palette $script:Branding
$script:CaptionBg = ConvertTo-ColorRef $script:Palette.background
$script:CaptionText = ConvertTo-ColorRef $script:Palette.text

# Dark title bars in the theme's background colour (Windows 11; ignored on older Windows).
if (-not ('PCS.Dwm' -as [type])) {
  try {
    Add-Type -Namespace PCS -Name Dwm -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr h, int a, ref int v, int s);'
  }
  catch {}
}

# Theme. Written in the default palette; Convert-Palette applies branding.json colours (see Common.ps1).
$script:Style = @'

<ResourceDictionary

	xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
	xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">

	<SolidColorBrush x:Key="CardBg" Color="#161A23"/>
	<SolidColorBrush x:Key="CardBorder" Color="#262C3A"/>
	<SolidColorBrush x:Key="Field" Color="#1C2130"/>
	<SolidColorBrush x:Key="FieldBorder" Color="#323A4E"/>
	<SolidColorBrush x:Key="Text" Color="#E7EAF1"/>
	<SolidColorBrush x:Key="Muted" Color="#98A0B3"/>

	<LinearGradientBrush x:Key="Brand" StartPoint="0,0" EndPoint="1,0">
		<GradientStop Color="#3B82F6" Offset="0"/>
		<GradientStop Color="#6366F1" Offset="0.5"/>
		<GradientStop Color="#8B5CF6" Offset="1"/>
	</LinearGradientBrush>

	<SolidColorBrush x:Key="BrandText" Color="BRAND_TEXT_COLOR"/>

	<Style TargetType="TextBlock">
		<Setter Property="Foreground" Value="{StaticResource Text}"/>
		<Setter Property="FontSize" Value="13"/>
	</Style>

	<Style x:Key="H" TargetType="TextBlock">
		<Setter Property="Foreground" Value="{StaticResource Text}"/>
		<Setter Property="FontSize" Value="15"/>
		<Setter Property="FontWeight" Value="SemiBold"/>
		<Setter Property="VerticalAlignment" Value="Center"/>
	</Style>

	<Style x:Key="Lbl" TargetType="TextBlock">
		<Setter Property="Foreground" Value="{StaticResource Muted}"/>
		<Setter Property="FontSize" Value="12"/>
		<Setter Property="Margin" Value="0,8,0,4"/>
	</Style>

	<Style x:Key="Hint" TargetType="TextBlock">
		<Setter Property="Foreground" Value="{StaticResource Muted}"/>
		<Setter Property="FontSize" Value="11.5"/>
		<Setter Property="TextWrapping" Value="Wrap"/>
		<Setter Property="Margin" Value="0,4,0,0"/>
	</Style>

	<Style x:Key="Ico" TargetType="TextBlock">
		<Setter Property="FontFamily" Value="Segoe Fluent Icons, Segoe MDL2 Assets"/>
		<Setter Property="FontSize" Value="17"/>
		<Setter Property="Foreground" Value="{StaticResource Brand}"/>
		<Setter Property="Margin" Value="0,0,10,0"/>
		<Setter Property="VerticalAlignment" Value="Center"/>
	</Style>

	<Style x:Key="Card" TargetType="Border">
		<Setter Property="Background" Value="{StaticResource CardBg}"/>
		<Setter Property="BorderBrush" Value="{StaticResource CardBorder}"/>
		<Setter Property="BorderThickness" Value="1"/>
		<Setter Property="CornerRadius" Value="12"/>
		<Setter Property="Padding" Value="18,14"/>
		<Setter Property="Margin" Value="0,0,0,14"/>
	</Style>

	<ControlTemplate x:Key="FieldTpl" TargetType="Control">

		<Border x:Name="bd" Background="{StaticResource Field}" BorderBrush="{StaticResource FieldBorder}" BorderThickness="1" CornerRadius="8">
			<ScrollViewer x:Name="PART_ContentHost" Margin="8,4" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/>
		</Border>

		<ControlTemplate.Triggers>

			<Trigger Property="IsKeyboardFocusWithin" Value="True">
				<Setter TargetName="bd" Property="BorderBrush" Value="#6366F1"/>
			</Trigger>

		</ControlTemplate.Triggers>
    
	</ControlTemplate>

	<Style TargetType="TextBox">
		<Setter Property="Foreground" Value="{StaticResource Text}"/>
		<Setter Property="CaretBrush" Value="White"/>
		<Setter Property="SelectionBrush" Value="#6366F1"/>
		<Setter Property="MinHeight" Value="34"/>
		<Setter Property="VerticalContentAlignment" Value="Center"/>
		<Setter Property="Template" Value="{StaticResource FieldTpl}"/>
	</Style>

	<Style TargetType="PasswordBox">
		<Setter Property="Foreground" Value="{StaticResource Text}"/>
		<Setter Property="CaretBrush" Value="White"/>
		<Setter Property="SelectionBrush" Value="#6366F1"/>
		<Setter Property="MinHeight" Value="34"/>
		<Setter Property="VerticalContentAlignment" Value="Center"/>
		<Setter Property="Template" Value="{StaticResource FieldTpl}"/>
	</Style>

	<Style TargetType="Button">

		<Setter Property="Foreground" Value="{StaticResource Text}"/>
		<Setter Property="Background" Value="#20263A"/>
		<Setter Property="BorderBrush" Value="{StaticResource FieldBorder}"/>
		<Setter Property="BorderThickness" Value="1"/>
		<Setter Property="Padding" Value="14,7"/>
		<Setter Property="Margin" Value="8,0,0,0"/>
		<Setter Property="Cursor" Value="Hand"/>
		<Setter Property="Template">

			<Setter.Value>
      
				<ControlTemplate TargetType="Button">

					<Grid>
						<Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="8"/>
						<Border x:Name="hl" Background="White" Opacity="0" CornerRadius="8"/>
						<ContentPresenter Margin="{TemplateBinding Padding}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
					</Grid>
					<ControlTemplate.Triggers>

						<Trigger Property="IsMouseOver" Value="True">
							<Setter TargetName="hl" Property="Opacity" Value="0.08"/>
						</Trigger>

						<Trigger Property="IsPressed" Value="True">
							<Setter TargetName="hl" Property="Opacity" Value="0.16"/>
						</Trigger>

						<Trigger Property="IsEnabled" Value="False">
							<Setter Property="Opacity" Value="0.45"/>
						</Trigger>

					</ControlTemplate.Triggers>

				</ControlTemplate>

			</Setter.Value>

		</Setter>

	</Style>

	<Style x:Key="Primary" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">

		<Setter Property="Background" Value="{StaticResource Brand}"/>
		<Setter Property="BorderThickness" Value="0"/>
		<Setter Property="Foreground" Value="{StaticResource BrandText}"/>
		<Setter Property="FontWeight" Value="SemiBold"/>
		<Setter Property="FontSize" Value="14"/>
		<Setter Property="Padding" Value="28,10"/>

		<!-- The label is set here because the theme's TextBlock style would override the button's own text colour. -->
		<Setter Property="ContentTemplate">

			<Setter.Value>

				<DataTemplate>
					<TextBlock Text="{Binding}" Foreground="{StaticResource BrandText}"/>
				</DataTemplate>

			</Setter.Value>

		</Setter>

	</Style>

	<Style TargetType="CheckBox">

		<Setter Property="Foreground" Value="{StaticResource Text}"/>
		<Setter Property="Margin" Value="0,5,18,5"/>
		<Setter Property="Cursor" Value="Hand"/>
		<Setter Property="Template">

			<Setter.Value>

				<ControlTemplate TargetType="CheckBox">

					<StackPanel Orientation="Horizontal" Background="Transparent">

						<Grid Width="38" Height="20" VerticalAlignment="Center">
							<Border x:Name="track" CornerRadius="10" Background="#222839" BorderBrush="#3A4358" BorderThickness="1"/>
							<Ellipse x:Name="knob" Width="14" Height="14" Fill="#B8BFD0" HorizontalAlignment="Left" Margin="3,0,0,0"/>
						</Grid>

						<ContentPresenter Margin="9,0,0,0" VerticalAlignment="Center" RecognizesAccessKey="True"/>

					</StackPanel>

					<ControlTemplate.Triggers>

						<Trigger Property="IsChecked" Value="True">
							<Setter TargetName="track" Property="Background" Value="{StaticResource Brand}"/>
							<Setter TargetName="track" Property="BorderThickness" Value="0"/>
							<Setter TargetName="knob" Property="HorizontalAlignment" Value="Right"/>
							<Setter TargetName="knob" Property="Margin" Value="0,0,3,0"/>
							<Setter TargetName="knob" Property="Fill" Value="{StaticResource BrandText}"/>
						</Trigger>

						<Trigger Property="IsEnabled" Value="False">
							<Setter Property="Opacity" Value="0.45"/>
						</Trigger>

					</ControlTemplate.Triggers>

				</ControlTemplate>

			</Setter.Value>

		</Setter>

	</Style>

	<Style x:Key="TickBox" TargetType="CheckBox">

		<Setter Property="Foreground" Value="{StaticResource Text}"/>
		<Setter Property="Cursor" Value="Hand"/>

		<Setter Property="Template">

			<Setter.Value>

				<ControlTemplate TargetType="CheckBox">

					<StackPanel Orientation="Horizontal" Background="Transparent">

						<Grid Width="20" Height="20" VerticalAlignment="Center">
							<Border x:Name="box" CornerRadius="5" Background="#222839" BorderBrush="#3A4358" BorderThickness="1"/>
							<Path x:Name="tick" Data="M4,10 L8,14 L16,6" Stroke="{StaticResource BrandText}" StrokeThickness="2.2" Visibility="Hidden"/>
						</Grid>

						<ContentPresenter Margin="10,0,0,0" VerticalAlignment="Center"/>

					</StackPanel>

					<ControlTemplate.Triggers>

						<Trigger Property="IsChecked" Value="True">
							<Setter TargetName="box" Property="Background" Value="{StaticResource Brand}"/>
							<Setter TargetName="box" Property="BorderThickness" Value="0"/>
							<Setter TargetName="tick" Property="Visibility" Value="Visible"/>
						</Trigger>

					</ControlTemplate.Triggers>

				</ControlTemplate>

			</Setter.Value>

		</Setter>

	</Style>

	<ControlTemplate x:Key="CbToggle" TargetType="ToggleButton">
		<Border Background="Transparent"/>
	</ControlTemplate>

	<Style TargetType="ComboBox">

		<Setter Property="Foreground" Value="{StaticResource Text}"/>
		<Setter Property="Background" Value="{StaticResource Field}"/>
		<Setter Property="BorderBrush" Value="{StaticResource FieldBorder}"/>
		<Setter Property="BorderThickness" Value="1"/>
		<Setter Property="MinHeight" Value="34"/>
		<Setter Property="MaxDropDownHeight" Value="360"/>
		<Setter Property="Template">

			<Setter.Value>

				<ControlTemplate TargetType="ComboBox">

					<Grid>

						<Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="8"/>
						<ToggleButton Template="{StaticResource CbToggle}" Focusable="False" ClickMode="Press" IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}"/>
						<ContentPresenter x:Name="cp" IsHitTestVisible="False" Margin="10,0,32,0" VerticalAlignment="Center" HorizontalAlignment="Left" Content="{TemplateBinding SelectionBoxItem}" ContentTemplate="{TemplateBinding SelectionBoxItemTemplate}"/>
						<TextBox x:Name="PART_EditableTextBox" Style="{x:Null}" Visibility="Hidden" Margin="6,0,30,0" Background="Transparent" BorderThickness="0" Foreground="{TemplateBinding Foreground}" CaretBrush="White" VerticalAlignment="Center" IsReadOnly="{TemplateBinding IsReadOnly}"/>
						<Path IsHitTestVisible="False" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,13,0" Data="M0,0 L5,5 L10,0" Stroke="#B8BFD0" StrokeThickness="1.6"/>
						
            <Popup x:Name="PART_Popup" Placement="Bottom" IsOpen="{TemplateBinding IsDropDownOpen}" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade">
							
            <Border Background="#181C27" BorderBrush="{StaticResource FieldBorder}" BorderThickness="1" CornerRadius="8" Margin="0,4,0,0" MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}" MaxHeight="{TemplateBinding MaxDropDownHeight}">
								
                <ScrollViewer Margin="4" HorizontalScrollBarVisibility="Disabled">
									<ItemsPresenter KeyboardNavigation.DirectionalNavigation="Contained"/>
								</ScrollViewer>

							</Border>

						</Popup>

					</Grid>

					<ControlTemplate.Triggers>

						<Trigger Property="IsEditable" Value="True">
							<Setter TargetName="PART_EditableTextBox" Property="Visibility" Value="Visible"/>
							<Setter TargetName="cp" Property="Visibility" Value="Hidden"/>
						</Trigger>

						<Trigger Property="IsKeyboardFocusWithin" Value="True">
							<Setter TargetName="bd" Property="BorderBrush" Value="#6366F1"/>
						</Trigger>

						<Trigger Property="IsEnabled" Value="False">
							<Setter Property="Opacity" Value="0.45"/>
						</Trigger>

					</ControlTemplate.Triggers>

				</ControlTemplate>

			</Setter.Value>

		</Setter>

	</Style>

	<Style TargetType="ComboBoxItem">

		<Setter Property="Foreground" Value="{StaticResource Text}"/>

		<Setter Property="Template">

			<Setter.Value>

				<ControlTemplate TargetType="ComboBoxItem">

					<Border x:Name="bd" Padding="10,6" CornerRadius="6" Background="Transparent">
						<ContentPresenter/>
					</Border>

					<ControlTemplate.Triggers>

						<Trigger Property="IsSelected" Value="True">
							<Setter TargetName="bd" Property="Background" Value="#2A3350"/>
						</Trigger>

						<Trigger Property="IsHighlighted" Value="True">
							<Setter TargetName="bd" Property="Background" Value="#232A40"/>
						</Trigger>

					</ControlTemplate.Triggers>

				</ControlTemplate>

			</Setter.Value>

		</Setter>

	</Style>

	<Style TargetType="ScrollBar">

		<Setter Property="Width" Value="10"/>
		<Setter Property="MinWidth" Value="10"/>
		<Setter Property="Template">

			<Setter.Value>

				<ControlTemplate TargetType="ScrollBar">

					<Grid Background="Transparent">

						<Track x:Name="PART_Track" IsDirectionReversed="True" Orientation="{TemplateBinding Orientation}">

							<Track.Thumb>

								<Thumb>

									<Thumb.Template>

										<ControlTemplate TargetType="Thumb">
											<Border CornerRadius="4" Background="#323A4E" Margin="2"/>
										</ControlTemplate>

									</Thumb.Template>

								</Thumb>

							</Track.Thumb>

						</Track>

					</Grid>

				</ControlTemplate>

			</Setter.Value>

		</Setter>

		<Style.Triggers>

			<Trigger Property="Orientation" Value="Horizontal">
				<Setter Property="Width" Value="Auto"/>
				<Setter Property="MinWidth" Value="0"/>
				<Setter Property="Height" Value="10"/>
			</Trigger>

		</Style.Triggers>

	</Style>

</ResourceDictionary>
'@

# The theme is loaded once as application-wide resources, which every window then picks up (StaticResource and implicit styles fall back to Application resources). Pasting it into each window as <Window.Resources xmlns=...> failed on Windows: XAML property elements can't carry attributes.
function Initialize-Theme {

  if ($script:ThemeReady) {
    return
  }

  $dictXaml = $script:Style

  if (Get-Command Convert-Palette -ErrorAction SilentlyContinue) {
    $dictXaml = Convert-Palette $dictXaml $script:Palette
  }

  $dictXaml = $dictXaml.Replace('BRAND_TEXT_COLOR', (Get-AccentTextColor $script:Palette))

  $dict = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader ([xml]$dictXaml)))
  $app = [System.Windows.Application]::Current

  if (-not $app) {
    $app = New-Object System.Windows.Application
    $app.ShutdownMode = 'OnExplicitShutdown'
  }

  $app.Resources.MergedDictionaries.Add($dict)

  $script:ThemeReady = $true
}

function New-Window {

  param([string]$Xaml)

  Initialize-Theme
  
  $Xaml = Convert-Palette $Xaml $script:Palette
  $reader = New-Object System.Xml.XmlNodeReader ([xml]$Xaml)
  $window = [Windows.Markup.XamlReader]::Load($reader)

  # Fit the screen: on a small or scaled display the bottom buttons must stay visible (content scrolls instead).
  $wa = [System.Windows.SystemParameters]::WorkArea
  $maxW = $wa.Width - 24
  $maxH = $wa.Height - 24

  if ($window.MinWidth -gt $maxW) {
    $window.MinWidth = $maxW
  }

  if ($window.MinHeight -gt $maxH) {
    $window.MinHeight = $maxH
  }

  if (-not [double]::IsNaN($window.Width) -and $window.Width -gt $maxW) {
    $window.Width = $maxW
  }

  if (-not [double]::IsNaN($window.Height) -and $window.Height -gt $maxH) {
    $window.Height = $maxH
  }

  $window.MaxHeight = $maxH

  # Handlers run without access to script functions, so this calls the compiled type directly.
  $window.Add_SourceInitialized({

      param($senderWindow)

      try {
        $windowHandle = (New-Object System.Windows.Interop.WindowInteropHelper $senderWindow).Handle
        $on = 1
        [void][PCS.Dwm]::DwmSetWindowAttribute($windowHandle, 20, [ref]$on, 4)              # immersive dark mode
        $bg = $script:CaptionBg
        [void][PCS.Dwm]::DwmSetWindowAttribute($windowHandle, 35, [ref]$bg, 4)    # caption colour
        $txt = $script:CaptionText
        [void][PCS.Dwm]::DwmSetWindowAttribute($windowHandle, 36, [ref]$txt, 4)  # caption text
      }

      catch {}

    })

  # Come to the front when shown, without staying on top of the apps the buttons open.
  $window.Add_ContentRendered({
    param($senderWindow)
    [void]$senderWindow.Activate()
  })

  return $window

}


function New-Brush {

  param([string]$Hex)

  return [System.Windows.Media.BrushConverter]::new().ConvertFromString((Convert-Palette $Hex $script:Palette))

}

# Puts the logo from branding.json into an Image control; hides it when there is none.
function Set-Logo {

  param($Image)

  $path = Get-LogoPath $script:Branding

  if (-not $path) {
    $Image.Visibility = 'Collapsed'
    return
  }

  $bi = New-Object System.Windows.Media.Imaging.BitmapImage
  $bi.BeginInit()
  $bi.UriSource = [Uri]$path
  $bi.CacheOption = 'OnLoad'
  $bi.EndInit()

  $Image.Source = $bi

}

function Add-CheckBoxes {

  param($Panel, $Items)   # Items: id, name, checked

  $boxes = @{}

  foreach ($item in $Items) {

    $checkBox = New-Object System.Windows.Controls.CheckBox
    $checkBox.Content = $item.name
    $checkBox.IsChecked = [bool]$item.checked
    $checkBox.Tag = $item.id

    [void]$Panel.Children.Add($checkBox)

    $boxes[$item.id] = $checkBox
  }

  return $boxes

}

function Show-SetupForm {

  param($Hw, $Catalog, $Apps, [string[]]$RgbSuggested, $RgbReasons, $BoardBest, [string]$Customer, [string]$UsbRoot, $Platform)

  $xaml = @"

<Window

	xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
	xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"

  Title="$([Security.SecurityElement]::Escape($script:Branding.productName))" Width="1200" Height="920" MinWidth="1000" MinHeight="640" WindowStartupLocation="CenterScreen" Background="#0E1016" Topmost="True" FontFamily="Segoe UI Variable Text, Segoe UI">
	
  <Grid>

		<Grid.RowDefinitions>
			<RowDefinition Height="Auto"/>
			<RowDefinition Height="*"/>
			<RowDefinition Height="Auto"/>
		</Grid.RowDefinitions>

		<Grid Grid.Row="0" Margin="28,18,28,16">

			<Grid.ColumnDefinitions>
				<ColumnDefinition Width="Auto"/>
				<ColumnDefinition Width="*"/>
				<ColumnDefinition Width="Auto"/>
			</Grid.ColumnDefinitions>

			<Image x:Name="Logo" Height="84" RenderOptions.BitmapScalingMode="HighQuality"/>

			<StackPanel Grid.Column="1" VerticalAlignment="Center" Margin="22,0,0,0">
				<TextBlock Text="New build setup" FontSize="26" FontWeight="SemiBold"/>
				<TextBlock Text="Check the details below, then click Start setup." Style="{StaticResource Hint}" FontSize="13"/>
			</StackPanel>

			<Border Grid.Column="2" Style="{StaticResource Card}" Margin="0" Padding="16,10" VerticalAlignment="Center">
				<StackPanel>
					<CheckBox x:Name="Unattended" IsChecked="True" Margin="0" FontWeight="SemiBold" Content="Run unattended"/>
					<TextBlock Style="{StaticResource Hint}" Text="Your steps come after updates and restarts" Margin="47,2,0,0"/>
				</StackPanel>
			</Border>

		</Grid>

		<Rectangle Grid.Row="0" Height="2" VerticalAlignment="Bottom" Fill="{StaticResource Brand}"/>

		<ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">

			<Grid Margin="28,20,28,6">

				<Grid.ColumnDefinitions>
					<ColumnDefinition Width="*"/>
					<ColumnDefinition Width="18"/>
					<ColumnDefinition Width="*"/>
				</Grid.ColumnDefinitions>

				<StackPanel Grid.Column="0">

					<Border Style="{StaticResource Card}">

						<StackPanel>
							<StackPanel Orientation="Horizontal" Margin="0,0,0,4">
								<TextBlock Style="{StaticResource H}" Text="PC owner"/>
							</StackPanel>

							<Grid>

								<Grid.ColumnDefinitions>
									<ColumnDefinition Width="*"/>
									<ColumnDefinition Width="12"/>
									<ColumnDefinition Width="*"/>
								</Grid.ColumnDefinitions>

								<StackPanel Grid.Column="0">
									<TextBlock Style="{StaticResource Lbl}" Text="First name"/>
									<TextBox x:Name="Customer"/>
								</StackPanel>

								<StackPanel Grid.Column="2">
									<TextBlock Style="{StaticResource Lbl}" Text="PC name"/>
									<TextBox x:Name="PcName"/>
								</StackPanel>

							</Grid>

							<Grid>

								<Grid.ColumnDefinitions>
									<ColumnDefinition Width="*"/>
									<ColumnDefinition Width="12"/>
									<ColumnDefinition Width="*"/>
								</Grid.ColumnDefinitions>

								<StackPanel Grid.Column="0">
									<TextBlock Style="{StaticResource Lbl}" Text="Order number"/>
									<TextBox x:Name="OrderNo"/>
								</StackPanel>

								<StackPanel Grid.Column="2">
									<TextBlock Style="{StaticResource Lbl}" Text="Windows key (optional)"/>
									<TextBox x:Name="ProductKey" CharacterCasing="Upper" FontFamily="Consolas" MaxLength="29"/>
								</StackPanel>

							</Grid>

							<TextBlock Style="{StaticResource Hint}" Text="Retail key as XXXXX-XXXXX-XXXXX-XXXXX-XXXXX. Leave it blank to skip activation."/>
							<TextBlock Style="{StaticResource Lbl}" Text="Time zone"/>

							<ComboBox x:Name="TimeZone"/>

							<TextBlock Style="{StaticResource Lbl}" Text="Notes"/>
							<TextBox x:Name="Notes" Height="58" AcceptsReturn="True" TextWrapping="Wrap" VerticalContentAlignment="Top" VerticalScrollBarVisibility="Auto"/>
						
              </StackPanel>

					</Border>

					<Border Style="{StaticResource Card}">

						<StackPanel>
							<StackPanel Orientation="Horizontal" Margin="0,0,0,8">
								<TextBlock Style="{StaticResource H}" Text="Hardware"/>
							</StackPanel>

							<Border Background="#12151D" CornerRadius="8" Padding="12,10">
								<TextBlock x:Name="Detected" TextWrapping="Wrap" FontFamily="Consolas" FontSize="12" Foreground="#C3C8D6" LineHeight="18"/>
							</Border>

							<TextBlock Style="{StaticResource Lbl}" Text="Motherboard driver folder"/>

							<ComboBox x:Name="Board" BorderThickness="1.5"/>

							<TextBlock x:Name="BoardInfo" Style="{StaticResource Hint}"/>
							<TextBlock Style="{StaticResource Lbl}" Text="GPU driver"/>

							<ComboBox x:Name="Gpu"/>

							<Grid Margin="0,12,0,0">

								<Grid.ColumnDefinitions>
									<ColumnDefinition Width="*"/>
									<ColumnDefinition Width="Auto"/>
									<ColumnDefinition Width="90"/>
								</Grid.ColumnDefinitions>

								<CheckBox x:Name="Samsung" Content="Samsung NVMe: install Magician"/>

								<TextBlock x:Name="OpLbl" Grid.Column="1" Text="Over-provisioning" Foreground="#98A0B3" VerticalAlignment="Center" Margin="0,0,8,0"/>

								<ComboBox x:Name="OpPct" Grid.Column="2"/>

							</Grid>

							<CheckBox x:Name="Ryzen" Content="AMD CPU: install Ryzen Master"/>
							<CheckBox x:Name="Xtu" Content="Intel CPU: install Extreme Tuning Utility"/>

							<Grid Margin="0,4,0,0">

								<Grid.ColumnDefinitions>
									<ColumnDefinition Width="*"/>
									<ColumnDefinition Width="Auto"/>
									<ColumnDefinition Width="90"/>
								</Grid.ColumnDefinitions>

								<CheckBox x:Name="Stress" Content="Stress test CPU, RAM and GPU at the end" IsChecked="True"/>
								<TextBlock x:Name="StressLbl" Grid.Column="1" Text="Length" Foreground="#98A0B3" VerticalAlignment="Center" Margin="0,0,8,0"/>
								<ComboBox x:Name="StressMin" Grid.Column="2"/>

							</Grid>

						</StackPanel>

					</Border>

				</StackPanel>

				<StackPanel Grid.Column="2">

					<Border Style="{StaticResource Card}">
          
						<StackPanel>

							<StackPanel Orientation="Horizontal" Margin="0,0,0,8">
								<TextBlock Style="{StaticResource H}" Text="Build checks"/>
							</StackPanel>

							<StackPanel x:Name="Checks"/>
            </StackPanel>

					</Border>

					<Border Style="{StaticResource Card}">

						<StackPanel>

							<StackPanel Orientation="Horizontal" Margin="0,0,0,6">
								<TextBlock Style="{StaticResource H}" Text="Software"/>
							</StackPanel>

							<TextBlock Style="{StaticResource Hint}" Text="Untick anything you don't want. Chrome, Steam, .NET, Visual C++ and DirectX are always installed." Margin="0,0,0,6"/>
							<WrapPanel x:Name="Soft"/>

              <TextBlock Style="{StaticResource Lbl}" Text="Tools and benchmarks" Margin="0,10,0,2"/>
							<WrapPanel x:Name="Tools"/>

              <TextBlock Style="{StaticResource Lbl}" Text="Game launchers" Margin="0,10,0,2"/>
							<WrapPanel x:Name="Games"/>
							
              <TextBlock Style="{StaticResource Lbl}" Text="Optional, off by default" Margin="0,10,0,2"/>
							<WrapPanel x:Name="SoftOpt"/>
						
              </StackPanel>

					</Border>

					<Border Style="{StaticResource Card}">

						<StackPanel>

							<StackPanel Orientation="Horizontal" Margin="0,0,0,6">
								<TextBlock Style="{StaticResource H}" Text="RGB, peripheral and motherboard software"/>
							</StackPanel>

							<StackPanel x:Name="Rgb"/></StackPanel>

					</Border>

					<Border Style="{StaticResource Card}">

						<StackPanel>

							<StackPanel Orientation="Horizontal" Margin="0,0,0,6">
								<TextBlock Style="{StaticResource H}" Text="Blank drives to format (GPT, NTFS)"/>
							</StackPanel>

							<WrapPanel x:Name="Disks"/>

						</StackPanel>

					</Border>

					<Border Style="{StaticResource Card}">

						<StackPanel>
							<StackPanel Orientation="Horizontal" Margin="0,0,0,2">
								<TextBlock Style="{StaticResource H}" Text="Internet"/>
							</StackPanel>

							<TextBlock x:Name="NetworkStatus" TextWrapping="Wrap"/>
							<TextBlock Style="{StaticResource Hint}" Text="Connect in Windows with an Ethernet cable or Wi-Fi. Apps with no copy on this USB are downloaded. Without internet, Windows updates are skipped."/>

							<StackPanel Orientation="Horizontal" Margin="0,10,0,0">
								<Button x:Name="OpenWifi" Content="Open Wi-Fi settings"/>
								<Button x:Name="CheckNetwork" Content="Check again" Margin="8,0,0,0"/>
							</StackPanel>

							<CheckBox x:Name="Remember" Content="Remember this PC's Wi-Fi network on the USB" IsChecked="True" Margin="0,10,0,0"/>
							<CheckBox x:Name="ForgetWifi" Content="Forget this PC's Wi-Fi networks when setup finishes" IsChecked="True" Margin="0,10,0,0"/>

						</StackPanel>

					</Border>

				</StackPanel>

			</Grid>

		</ScrollViewer>

		<Border Grid.Row="2" BorderBrush="#262C3A" BorderThickness="0,1,0,0" Padding="28,14" Background="#12151D">

			<Grid>
				<StackPanel Orientation="Horizontal" HorizontalAlignment="Left" VerticalAlignment="Center">
					<Button x:Name="ShopSettings" Content="Shop settings..."/>
					<TextBlock x:Name="ShopNote" Style="{StaticResource Hint}" Margin="12,0,0,0" VerticalAlignment="Center" Text="Changes apply from the next PC set up from this drive."/>
				</StackPanel>
				<Button x:Name="Go" Style="{StaticResource Primary}" Content="Start setup" IsDefault="True" HorizontalAlignment="Right"/>
			</Grid>

		</Border>

	</Grid>

</Window>
"@

  $window = New-Window $xaml
  $form = @{}

  foreach ($controlName in 'Logo', 'Unattended', 'Customer', 'PcName', 'OrderNo', 'Notes', 'TimeZone', 'ProductKey', 'Detected', 'Board', 'BoardInfo', 'Gpu', 'Samsung', 'OpPct', 'OpLbl', 'Ryzen', 'Xtu', 'Stress', 'StressMin', 'StressLbl', 'Checks', 'Disks', 'Soft', 'Tools', 'Games', 'SoftOpt', 'Rgb', 'NetworkStatus', 'OpenWifi', 'CheckNetwork', 'Remember', 'ForgetWifi', 'Go', 'ShopSettings', 'ShopNote') {
    $form[$controlName] = $window.FindName($controlName)
  }

  # The Shop settings window edits the drive's settings. This PC was already started with the old ones, so changes apply from the next PC.
  $shopScript = ''

  if ($UsbRoot) {
    $shopScript = Join-Path $UsbRoot 'PCSetup\Shop.ps1'
  }

  if (-not $shopScript -or -not (Test-Path -LiteralPath $shopScript)) {
    $form.ShopSettings.Visibility = 'Collapsed'
    $form.ShopNote.Visibility = 'Collapsed'
  }
  elseif (-not (Test-Path -LiteralPath (Join-Path $UsbRoot 'PCSetup\shop\shop.json'))) {
    $form.ShopNote.Text = 'This drive uses the default settings. Set your shop name, logo and software here.'
  }

  $form.ShopSettings.Add_Click({
      Start-Process powershell.exe -WindowStyle Hidden -ArgumentList "-STA -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$shopScript`""
      $form.ShopNote.Text = 'Changes apply from the next PC set up from this drive.'
    }.GetNewClosure())
  
  # Closures cannot see script functions, so pass them in as variables.
  $nameFor = ${function:Get-ComputerNameFor}
  $nameCheck = ${function:Test-ComputerName}
  $biosWarn = ${function:Get-BiosWarning}
  $measureBoard = ${function:Measure-BoardFolder}
  $online = ${function:Test-Internet}

  $libraryRoot = if ($UsbRoot) {
    Get-LibraryFolder $UsbRoot
  }
  $orange = New-Brush '#F5A524'
  $green = New-Brush '#4ADE80'
  $red = New-Brush '#FF5D73'
  $grey = New-Brush '#98A0B3'
  $field = New-Brush '#323A4E'
  $iconFont = New-Object System.Windows.Media.FontFamily 'Segoe Fluent Icons, Segoe MDL2 Assets'
  
  Set-Logo $form.Logo

  $form.Customer.Text = $Customer
  $form.PcName.Text = & $nameFor $Customer
  $form.Customer.Add_TextChanged({ $form.PcName.Text = & $nameFor $form.Customer.Text }.GetNewClosure())

  $tzNow = (Get-TimeZone).Id
  
  foreach ($tz in [System.TimeZoneInfo]::GetSystemTimeZones()) {
    $timeZoneItem = New-Object System.Windows.Controls.ComboBoxItem
    $timeZoneItem.Content = $tz.DisplayName
    $timeZoneItem.Tag = $tz.Id
    [void]$form.TimeZone.Items.Add($timeZoneItem)

    if ($tz.Id -eq $tzNow) {
      $form.TimeZone.SelectedItem = $timeZoneItem
    }
  }

  $form.Detected.Text = "Board  $($Hw.boardMaker) $($Hw.boardName)`nBIOS   $($Hw.biosVersion)`nCPU    $($Hw.cpuName)`nGPU    $(($Hw.gpuNames) -join ', ')`nRAM    $($Hw.ramGB) GB  $((@($Hw.ramParts) | Select-Object -Unique) -join ', ')"

  # Board list, match confidence and per-board BIOS check.
  $boards = @($Catalog | Sort-Object vendor, name)
  
  foreach ($board in $boards) {

    $label = "$($board.vendor) - $($board.name)"

    if ($board.empty) {
      $label += '  (EMPTY FOLDER)'
    }

    [void]$form.Board.Items.Add($label)

  }
  
  [void]$form.Board.Items.Add('None - skip motherboard drivers')
  
  $guessIdx = -1
  
  if ($BoardBest -and $BoardBest.board -and $BoardBest.score -ge 0.6) {
    $guessIdx = [array]::IndexOf(@($boards | ForEach-Object { $_.folder }), $BoardBest.board.folder)
  }
  
  $ctx = @{ bios = $null }

  $render = {

    $form.Checks.Children.Clear()
    $lines = @($Platform.ram, $Platform.secureBoot, $Platform.tpm, $Platform.gpuLink, $ctx.bios) | Where-Object { $_ }

    $row = {

      param($glyph, $brush, $text)

      $rowGrid = New-Object System.Windows.Controls.Grid
      $rowGrid.Margin = New-Object System.Windows.Thickness 0, 3, 0, 3

      [void]$rowGrid.ColumnDefinitions.Add((New-Object System.Windows.Controls.ColumnDefinition -Property @{ Width = [System.Windows.GridLength]::Auto }))
      [void]$rowGrid.ColumnDefinitions.Add((New-Object System.Windows.Controls.ColumnDefinition))
      
      $timeZoneItem = New-Object System.Windows.Controls.TextBlock
      $timeZoneItem.Text = [string][char]$glyph
      $timeZoneItem.FontFamily = $iconFont
      $timeZoneItem.Foreground = $brush
      $timeZoneItem.FontSize = 15
      $timeZoneItem.Margin = New-Object System.Windows.Thickness 0, 1, 10, 0
      $rowText = New-Object System.Windows.Controls.TextBlock
      $rowText.Text = $text
      $rowText.TextWrapping = 'Wrap'
      [System.Windows.Controls.Grid]::SetColumn($rowText, 1)
      
      [void]$rowGrid.Children.Add($timeZoneItem)
      [void]$rowGrid.Children.Add($rowText)
      [void]$form.Checks.Children.Add($rowGrid)
    }

    if (-not $lines.Count) {
      & $row 0xE73E $green 'All checks passed: RAM speed, Secure Boot, TPM, GPU slot and BIOS version.'
    }
    
    foreach ($line in $lines) {
      & $row 0xE7BA $orange $line
    }
    
    $ctx.lines = $lines
  }.GetNewClosure()

  $onBoard = {
    $idx = $form.Board.SelectedIndex
    $ctx.bios = $null
    
    if ($idx -lt 0 -or $idx -ge $boards.Count) {

      $form.Board.BorderBrush = $red
      $form.BoardInfo.Foreground = $red
      
      $near = if ($BoardBest -and $BoardBest.board) {
        " Closest folder: $($BoardBest.board.name) ($([math]::Round($BoardBest.score * 100))% match, too low to pick automatically)."
      }
      else {
        ''
      }
      
      $form.BoardInfo.Text = "No board folder selected, so motherboard drivers will be skipped and Windows Update has to find them.$near"
    }

    else {
      $board = $boards[$idx]
      $form.Board.BorderBrush = $field
      $form.BoardInfo.Foreground = $grey
      
      $how = if ($idx -eq $guessIdx) {
        "Matched $([math]::Round($BoardBest.score * 100))% to the detected board"
      }
      else {
        'Picked by you'
      }

      $extra = if ($board.extraItems) {
        ", including $($board.extraItems) vendor download(s)"
      }
      else {
        ''
      }
      
      $form.BoardInfo.Text = "$how$extra."
      
      if ($UsbRoot) {

        # The board's Library folder and its vendor downloads folder are measured only when the board is picked, so opening the window stays quick with a large Library.
        $boardLibraryFolder = Join-Path $libraryRoot ($board.folder -replace '/', '\')
        $boardVendorDownloadsFolder = Join-Path (Join-Path $UsbRoot 'Installers\Boards') ($board.folder -replace '/', '\')
        $boardMeasurement = & $measureBoard @($boardLibraryFolder, $boardVendorDownloadsFolder)

        $form.BoardInfo.Text = "$how. $($boardMeasurement.infCount) driver files, $($boardMeasurement.sizeMB) MB$extra."

        $names = @(Get-ChildItem -LiteralPath $boardLibraryFolder -Force -ErrorAction SilentlyContinue | ForEach-Object { $_.Name })
        $ctx.bios = & $biosWarn $Hw.biosVersion $board.vendor $names
      }
      
    }
    & $render
  }.GetNewClosure()
  
  $form.Board.Add_SelectionChanged($onBoard)
  $form.Board.SelectedIndex = if ($guessIdx -ge 0) {
    $guessIdx
  }
  else {
    $boards.Count
  }
  & $onBoard

  foreach ($rowGrid in 'NVIDIA', 'AMD', 'INTEL', 'NONE') {
    [void]$form.Gpu.Items.Add($rowGrid)
  }

  $form.Gpu.SelectedItem = $Hw.gpuVendor

  foreach ($option in 'Off', '10%', '20%') {
    [void]$form.OpPct.Items.Add($option)
  }

  $form.OpPct.SelectedIndex = 1

  $form.Samsung.IsChecked = $Hw.samsung

  # A disabled option's label dims with it.
  $syncOp = {
    $on = [bool]$form.Samsung.IsChecked
    $form.OpPct.IsEnabled = $on
    $form.OpLbl.Opacity = if ($on) {
      1
    }
    else {
      0.45
    }
  }.GetNewClosure()
  & $syncOp
  
  $form.Samsung.Add_Click($syncOp)
  $form.Ryzen.IsChecked = ($Hw.cpuVendor -eq 'AMD')
  $form.Xtu.IsChecked = ($Hw.cpuVendor -eq 'INTEL')
  
  foreach ($option in '10 min', '20 min', '30 min') {
    [void]$form.StressMin.Items.Add($option)
  }
  
  $form.StressMin.SelectedIndex = 0
  $form.Stress.Add_Click({
    $on = [bool]$form.Stress.IsChecked
    $form.StressMin.IsEnabled = $on
    $form.StressLbl.Opacity = if ($on) {
      1
    }
    else {
      0.45
    }
  }.GetNewClosure())

  # Unticked: a full drive with a damaged partition table, or an encrypted one, looks blank to Windows too.
  $diskBoxes = Add-CheckBoxes $form.Disks @($Hw.blankDisks | ForEach-Object { @{ id = [string]$_.number; name = "Disk $($_.number): $($_.name) ($($_.gb) GB)"; checked = $false } })

  if ($diskBoxes.Count -eq 0) {
    $rowText = New-Object System.Windows.Controls.TextBlock
    $rowText.Text = 'No blank drives found.'
    [void]$form.Disks.Children.Add($rowText)
  }

  # Apps marked "always" in apps.json (Chrome, Steam, .NET, Visual C++, DirectX) are installed without asking. The Shop settings window can change which ones, or hide an app.
  $optional = @($Apps | Where-Object { $_.group -in 'core', 'gaming', 'utility' -and -not $_.always -and -not $_.hidden })
  $gameBoxes = Add-CheckBoxes $form.Games @($optional | Where-Object { $_.group -eq 'gaming' } | ForEach-Object { @{ id = $_.id; name = $_.name; checked = ($_.default -ne $false) } })
  # shortcut: Tools is the ticked-by-default utility apps, so a utility the shop sets to "ticked" (VLC, say) shows here too; give apps.json a "tools" group if that matters.
  $toolBoxes = Add-CheckBoxes $form.Tools @($optional | Where-Object { $_.group -eq 'utility' -and $_.default -ne $false } | ForEach-Object { @{ id = $_.id; name = $_.name; checked = $true } })
  $optional = @($optional | Where-Object { $_.group -ne 'gaming' -and -not ($_.group -eq 'utility' -and $_.default -ne $false) })
  $softBoxes = Add-CheckBoxes $form.Soft @($optional | Where-Object { $_.default -ne $false } | ForEach-Object { @{ id = $_.id; name = $_.name; checked = $true } })
  $optBoxes = Add-CheckBoxes $form.SoftOpt @($optional | Where-Object { $_.default -eq $false } | ForEach-Object { @{ id = $_.id; name = $_.name; checked = $false } })

  $rgbBoxes = Add-CheckBoxes $form.Rgb @($Apps | Where-Object { $_.group -eq 'rgb' } | ForEach-Object {
    
      $label = New-Object System.Windows.Controls.TextBlock

      [void]$label.Inlines.Add((New-Object System.Windows.Documents.Run $_.name))
      
      if ($RgbReasons -and $RgbReasons[$_.id]) {
          $reasonRun = New-Object System.Windows.Documents.Run "   $($RgbReasons[$_.id])"
          $reasonRun.Foreground = $grey
          $reasonRun.FontSize = 11.5
          [void]$label.Inlines.Add($reasonRun)
      }
      
      @{ id = $_.id; name = $label; checked = ($RgbSuggested -contains $_.id) } })

  # Found before the window opens, because the Start button's handler cannot reach the function that checks the drive.
  $downloadApps = @($Apps | Where-Object { Test-AppNeedsInternet $_ $UsbRoot })

  $checkNetwork = {

    $form.NetworkStatus.Foreground = $grey
    $form.NetworkStatus.Text = 'Checking the connection...'
    [void]$window.Dispatcher.Invoke([action] {}, [System.Windows.Threading.DispatcherPriority]::Background)

    if (& $online) {
      $form.NetworkStatus.Foreground = $green
      $form.NetworkStatus.Text = 'This PC is online.'
      return $true
    }

    $form.NetworkStatus.Foreground = $orange
    $form.NetworkStatus.Text = 'This PC is not online.'
    return $false

  }.GetNewClosure()

  [void](& $checkNetwork)

  # A PC that already had Windows keeps the networks it had before setup, so the checkbox says so.
  if (Test-ExistingPC) {
    $form.ForgetWifi.Content = 'Forget Wi-Fi networks joined during setup'
    $form.ForgetWifi.ToolTip = 'Networks saved before setup started are kept, including yours if you joined it then.'
  }

  $form.CheckNetwork.Add_Click({ [void](& $checkNetwork) }.GetNewClosure())
  $form.OpenWifi.Add_Click({ Start-Process 'ms-settings:network-wifi' })

  # The window opens in front, then lets other windows cover it, so Wi-Fi can be set up in Windows.
  $window.Add_ContentRendered({ $window.Topmost = $false }.GetNewClosure())

  # Windows key: capitals and dashes are filled in while typing or pasting (XXXXX-XXXXX-XXXXX-XXXXX-XXXXX).
  $form.ProductKey.Add_TextChanged({

      $box = $form.ProductKey
      $before = ($box.Text.Substring(0, [math]::Min($box.CaretIndex, $box.Text.Length)) -replace '[^A-Za-z0-9]', '').Length
      $raw = ($box.Text -replace '[^A-Za-z0-9]', '').ToUpperInvariant()

      if ($raw.Length -gt 25) {
          $raw = $raw.Substring(0, 25)
      }

      $fmt = (($raw -split '(.{5})' | Where-Object { $_ }) -join '-')

      if ($raw.Length -in 5, 10, 15, 20 -and $box.Text.EndsWith('-')) {
          $fmt += '-'
      }

      if ($fmt -cne $box.Text) {
        $box.Text = $fmt
        $pos = $before + [math]::Floor([math]::Max(0, $before - 1) / 5)

        if ($before -gt 0 -and $before % 5 -eq 0 -and $before -lt 25 -and $fmt.Length -gt $pos) {
          $pos++
        }

        $box.CaretIndex = [math]::Min($pos, $fmt.Length)
      }

    }.GetNewClosure())

  $result = @{}

  $form.Go.Add_Click({

      if (-not $form.Customer.Text.Trim()) {
          [void][Windows.MessageBox]::Show($window, 'The First name box is empty. Enter the PC owner''s name: the PC name, the build sheet and the report all use it.', 'PC Setup')
          return
      }

      $bad = & $nameCheck $form.PcName.Text.Trim()

      if ($bad) {
          [void][Windows.MessageBox]::Show($window, "The PC name '$($form.PcName.Text.Trim())' can't be used.`n`n$bad", 'PC Setup')
          return
      }
      
      if ($form.PcName.Text.Trim().Length -gt 15 -and [Windows.MessageBox]::Show($window, "The PC name is longer than 15 characters, so older network tools will only see the first 15 ($($form.PcName.Text.Trim().Substring(0, 15))). Keep it anyway?", 'PC name', 'YesNo') -ne 'Yes') {
          return
      }
      
      $key = $form.ProductKey.Text.Trim().ToUpperInvariant()

      if ($key -and $key -notmatch '^[A-Z0-9]{5}(-[A-Z0-9]{5}){4}$') {
          [void][Windows.MessageBox]::Show($window, 'The Windows key is not in the right form. It should be 25 letters and numbers in five groups, like XXXXX-XXXXX-XXXXX-XXXXX-XXXXX. Check it for missing or extra characters, or leave it blank to activate Windows later.', 'PC Setup')
          return
      }
      
      $result.customer = $form.Customer.Text.Trim()
      $result.pcName = $form.PcName.Text.Trim()
      $result.orderNo = $form.OrderNo.Text.Trim()
      $result.notes = $form.Notes.Text.Trim()
      $result.productKey = $key
      $result.timeZone = [string]$form.TimeZone.SelectedItem.Tag
      $result.unattended = [bool]$form.Unattended.IsChecked
      $result.board = $null
      
      if ($form.Board.SelectedIndex -ge 0 -and $form.Board.SelectedIndex -lt $boards.Count) {
          $result.board = $boards[$form.Board.SelectedIndex].folder
      }
      
      $result.gpu = [string]$form.Gpu.SelectedItem
      $result.samsung = [bool]$form.Samsung.IsChecked
      $result.ryzen = [bool]$form.Ryzen.IsChecked
      $result.opPercent = @(0, 10, 20)[[math]::Max(0, $form.OpPct.SelectedIndex)]
      $result.stress = [bool]$form.Stress.IsChecked
      $result.stressMinutes = @(10, 20, 30)[[math]::Max(0, $form.StressMin.SelectedIndex)]
      $result.disks = @($diskBoxes.Keys | Where-Object { $diskBoxes[$_].IsChecked } | ForEach-Object { [int]$_ })
      $result.skipApps = @($softBoxes.Keys | Where-Object { -not $softBoxes[$_].IsChecked }) + @($optBoxes.Keys | Where-Object { -not $optBoxes[$_].IsChecked }) + @($gameBoxes.Keys | Where-Object { -not $gameBoxes[$_].IsChecked }) + @($toolBoxes.Keys | Where-Object { -not $toolBoxes[$_].IsChecked })

      # Apps the shop hid are skipped too, so every step that checks for an app (such as the Malwarebytes checklist item) treats them as not installed.
      $result.skipApps += @($Apps | Where-Object { $_.hidden } | ForEach-Object { $_.id })
      $result.xtu = [bool]$form.Xtu.IsChecked
      $result.rgb = @($rgbBoxes.Keys | Where-Object { $rgbBoxes[$_].IsChecked })
      $result.checks = @($ctx.lines)
      $result.remember = [bool]$form.Remember.IsChecked
      $result.forgetWifi = [bool]$form.ForgetWifi.IsChecked

      # Setup does not start offline when something chosen has to be downloaded.
      $chosenIds = @($Apps | Where-Object { $_.group -in 'core', 'gaming', 'utility' -and $result.skipApps -notcontains $_.id } | ForEach-Object { $_.id }) + $result.rgb

      if ($result.ryzen) {
          $chosenIds += 'ryzenmaster'
      }

      if ($result.xtu) {
          $chosenIds += 'xtu'
      }

      if ($result.samsung) {
          $chosenIds += 'magician'
      }

      $needsInternet = @($downloadApps | Where-Object { $chosenIds -contains $_.id } | ForEach-Object { $_.name })

      if ($key) {
          $needsInternet += 'Windows activation (the key you entered)'
      }

      $result.needsInternet = $needsInternet.Count -gt 0

      if ($result.needsInternet -and -not (& $checkNetwork)) {
          [void][Windows.MessageBox]::Show($window, "This PC is not online, and these need internet:`n`n$($needsInternet -join ', ')`n`nConnect an Ethernet cable, or join Wi-Fi from the taskbar, then click Start setup again. To set up offline instead, untick them. Apps that are always installed need a copy in their folder under Library\Apps on the USB.", 'Internet needed')
          return
      }

      $window.DialogResult = $true
      $window.Close()

    }.GetNewClosure())

  if ($window.ShowDialog()) {
    return [pscustomobject]$result
  }

  return $null

}

# Items: title, text, optional buttons @(@{label; action=[scriptblock]})
function Show-Checklist {

  param([string]$Title, [string]$Intro, $Items, [string]$ContinueLabel = 'Continue')

  $xaml = @"

<Window

	xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
	xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"

  
  Title="$Title" Width="860" Height="860" WindowStartupLocation="CenterScreen" Background="#0E1016" FontFamily="Segoe UI Variable Text, Segoe UI">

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
				<TextBlock x:Name="Intro" Style="{StaticResource Hint}" FontSize="13"/>
			</StackPanel>

		</Grid>

		<Rectangle Height="2" VerticalAlignment="Bottom" Fill="{StaticResource Brand}"/>

		<ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
			<StackPanel x:Name="List" Margin="26,18,26,6"/>
		</ScrollViewer>

		<Border Grid.Row="2" BorderBrush="#262C3A" BorderThickness="0,1,0,0" Padding="26,14" Background="#12151D">

			<Grid>
				<Button x:Name="Done" Style="{StaticResource Primary}" IsDefault="True" HorizontalAlignment="Right"/>
			</Grid>

		</Border>

	</Grid>

</Window>
"@

  $window = New-Window $xaml
  $window.FindName('Head').Text = $Title
  $window.FindName('Intro').Text = $Intro

  Set-Logo $window.FindName('Logo')

  $list = $window.FindName('List')

  # Click handlers cannot reach the function by its name, so they are given the function itself.
  $formatProblem = ${function:Format-Problem}

  foreach ($item in $Items) {

    $box = New-Object System.Windows.Controls.Border
    $box.Style = $window.FindResource('Card')

    $sp = New-Object System.Windows.Controls.StackPanel

    # 'plain' items (the final report) are read, not ticked: no tick box, fixed-width text.
    if ($item.plain) {
      $checkBox = New-Object System.Windows.Controls.TextBlock
      $checkBox.Text = $item.title
    }
    else {
      $checkBox = New-Object System.Windows.Controls.CheckBox
      $checkBox.Style = $window.FindResource('TickBox')
      $checkBox.Content = $item.title
    }

    $checkBox.FontWeight = 'SemiBold'
    $checkBox.FontSize = 15
    [void]$sp.Children.Add($checkBox)

    $textBlock = New-Object System.Windows.Controls.TextBlock
    $textBlock.Text = $item.text
    $textBlock.TextWrapping = 'Wrap'
    $textBlock.Foreground = New-Brush '#C3C8D6'
    $textBlock.LineHeight = 19
    $textBlock.Margin = New-Object System.Windows.Thickness 30, 6, 0, 8
    
    if ($item.plain) {
      $textBlock.FontFamily = New-Object System.Windows.Media.FontFamily 'Cascadia Mono, Consolas'
      $textBlock.FontSize = 12
      $textBlock.Margin = New-Object System.Windows.Thickness 0, 8, 0, 4
    }

    [void]$sp.Children.Add($textBlock)

    $row = New-Object System.Windows.Controls.WrapPanel
    $row.Margin = New-Object System.Windows.Thickness 22, 0, 0, 0

    foreach ($buttonInfo in $item.buttons) {

      $btn = New-Object System.Windows.Controls.Button
      $btn.Content = $buttonInfo.label
      $btn.Margin = New-Object System.Windows.Thickness 8, 0, 0, 4

      $act = $buttonInfo.action
      $buttonLabel = $buttonInfo.label
      $btn.Add_Click({
        try {
          & $act
        }
        catch {
          $buttonProblem = & $formatProblem -What "The button '$buttonLabel' did not work." -Why ([string]$_) -Fix 'The program or file it opens may not be installed, or the setup drive may be unplugged. Try opening it from the Start menu instead.' -ErrorRecord $_
          [void][Windows.MessageBox]::Show($window, $buttonProblem, 'PC Setup', 'OK', 'Warning')
        }
      }.GetNewClosure())

      [void]$row.Children.Add($btn)

    }

    [void]$sp.Children.Add($row)
    
    $box.Child = $sp
    [void]$list.Children.Add($box)

  }

  $done = $window.FindName('Done')
  $done.Content = $ContinueLabel
  $done.Add_Click({ $window.Close() }.GetNewClosure())

  [void]$window.ShowDialog()

}