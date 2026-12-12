# Shop settings: your shop's name, logo, colours, software, setup options, Windows region and checklist, set in a window instead of by editing files.

# Started from the PC Toolbox or the setup window (editing the drive's settings), or from "Build USB.cmd" (editing the project's build\shop folder, which make-usb copies to every drive it builds).

# Everything is saved to shop.json in the shop folder, holding only what differs from the defaults. Without that file, setup uses the defaults, so nobody has to open this window.

param(

    # The folder to save to. Left out, it is the shop folder on the drive this script runs from.
    [string]$ShopFolder = ''

)

$ErrorActionPreference = 'Continue'

# Kept for the Import button, which opens this window again. Click handlers can't rely on $PSCommandPath.
$script:SelfPath = $PSCommandPath

# Common.ps1 sets $script:ShopFolder, which is this same variable, so the folder asked for is kept under another name.
$script:RequestedShopFolder = $ShopFolder

. "$PSScriptRoot\lib\Common.ps1"

# The shop folder must be set before Gui.ps1 loads, because Gui.ps1 reads the branding (and so the shop's colours) as it loads.
if ($script:RequestedShopFolder) {
    $script:ShopFolder = [IO.Path]::GetFullPath($script:RequestedShopFolder)
}

foreach ($libraryName in 'Gui', 'Drivers', 'Apps', 'Shop') {
    . "$PSScriptRoot\lib\$libraryName.ps1"
}

Add-Type -AssemblyName System.Windows.Forms, System.Drawing

# The drive's root holds the ventoy folder. Without one (and without a ShopFolder), this is the copy on a PC that was set up, and saving there would change nothing.
$script:DriveRoot = Split-Path -Parent $script:Bin
$script:OnDrive = Test-Path -LiteralPath (Join-Path $script:DriveRoot 'ventoy')

if (-not $script:RequestedShopFolder -and -not $script:OnDrive) {
    [void][System.Windows.MessageBox]::Show('Shop settings can''t be opened from this copy. It is the copy that setup left on this PC, and changing settings here would not change the setup drive.' + "`n`n" + 'Open Shop settings from the USB drive (the PC Toolbox or the setup window), or from "Build USB.cmd" on the computer that builds the drive.', 'Shop settings')
    exit
}


# What the window starts with

# The defaults are the project's own files; the current values have the saved shop settings laid over them.
$script:DefaultBranding = Read-Json (Join-Path $script:Bin 'config\branding.json')
$script:DefaultSettings = Read-Json (Join-Path $script:Bin 'config\settings.json')
$script:SavedShopSettings = Get-ShopSettings
$script:CurrentBranding = Get-Branding
$script:CurrentSettings = Read-Config 'settings.json'

# The apps a shop can choose for. The extra installers on the drive are included when this runs from the drive.
$appList = @(Read-Config 'apps.json')

if ($script:OnDrive -and -not $script:RequestedShopFolder) {
    $appList += @(Get-ExtraInstallerApps $script:DriveRoot)
}

$appList = @($appList | Where-Object { $_.group -in 'core', 'gaming', 'utility' })

# Each app's default choice is worked out before the shop's choices are applied, because applying them changes the app entries.
$script:DefaultAppChoices = [ordered]@{}

foreach ($app in $appList) {
    $script:DefaultAppChoices[$app.id] = Get-AppChoice $app
}

$appList = @(Set-ShopAppChoices $appList $script:SavedShopSettings | Where-Object { $_.id -notlike 'shop-*' })

$script:ExtraWingetApps = New-Object System.Collections.ArrayList

foreach ($shopApp in @($script:SavedShopSettings.extraApps | Where-Object { $_ })) {
    [void]$script:ExtraWingetApps.Add([ordered]@{ name = [string]$shopApp.name; winget = [string]$shopApp.winget })
}

# The logo: a newly picked file waits here until Save copies it into the shop folder.
$script:LogoFileName = [string]$script:CurrentBranding.logo
$script:PickedLogoPath = ''

$savedRegion = $script:SavedShopSettings.region

if (-not $savedRegion) {
    $savedRegion = [pscustomobject]@{}
}


# The window

$xaml = @'

<Window
    xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
    xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
    Title="Shop settings" Width="900" Height="860" MinWidth="760" MinHeight="560" WindowStartupLocation="CenterScreen" Background="#0E1016" FontFamily="Segoe UI Variable Text, Segoe UI">

    <Grid>

        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <StackPanel Margin="26,16,26,14">
            <TextBlock FontSize="22" FontWeight="SemiBold" Text="Shop settings"/>
            <TextBlock x:Name="Where" Style="{StaticResource Hint}" FontSize="13"/>
        </StackPanel>

        <Rectangle Height="2" VerticalAlignment="Bottom" Fill="{StaticResource Brand}"/>

        <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">

            <StackPanel Margin="26,18,26,18">

                <Border Style="{StaticResource Card}">
                    <StackPanel x:Name="ShopPanel">
                        <TextBlock Style="{StaticResource H}" Text="Your shop"/>
                        <TextBlock Style="{StaticResource Hint}" Text="Shown in the setup windows, on the build sheet and in Windows' About page. Leave a field empty to leave it out."/>
                    </StackPanel>
                </Border>

                <Border Style="{StaticResource Card}">
                    <StackPanel x:Name="SoftwarePanel">
                        <TextBlock Style="{StaticResource H}" Text="Software"/>
                        <TextBlock Style="{StaticResource Hint}" Text="Always installs the app without asking. Ticked and Offered both show it in the setup window, but only Ticked selects it. Hidden apps aren't shown or installed."/>
                    </StackPanel>
                </Border>

                <Border Style="{StaticResource Card}">
                    <StackPanel x:Name="SetupPanel">
                        <TextBlock Style="{StaticResource H}" Text="Setup"/>
                    </StackPanel>
                </Border>

                <Border Style="{StaticResource Card}">
                    <StackPanel x:Name="RegionPanel">
                        <TextBlock Style="{StaticResource H}" Text="Windows region and edition"/>
                        <TextBlock Style="{StaticResource Hint}" Text="Used when Windows installs from this drive. Leave a value blank to use the one in build\config.env. The language must be one your Windows ISO includes."/>
                    </StackPanel>
                </Border>

                <Border Style="{StaticResource Card}">
                    <StackPanel x:Name="ChecklistPanel">
                        <TextBlock Style="{StaticResource H}" Text="Checklist"/>
                        <TextBlock Style="{StaticResource Hint}" Text="The steps setup shows at the end for the technician to do by hand. Untick a step your shop doesn't do."/>
                    </StackPanel>
                </Border>

            </StackPanel>

        </ScrollViewer>

        <Border Grid.Row="2" BorderBrush="#262C3A" BorderThickness="0,1,0,0" Padding="26,14" Background="#12151D">

            <Grid>

                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>

                <StackPanel Orientation="Horizontal">
                    <Button x:Name="Import" Content="Import..." Margin="0,0,8,0"/>
                    <Button x:Name="Export" Content="Export..."/>
                </StackPanel>

                <TextBlock x:Name="Status" Grid.Column="1" Margin="16,0" VerticalAlignment="Center" TextWrapping="Wrap"/>

                <StackPanel Grid.Column="2" Orientation="Horizontal">
                    <Button x:Name="Close" Content="Close" Margin="0,0,8,0"/>
                    <Button x:Name="Save" Style="{StaticResource Primary}" Content="Save" IsDefault="True"/>
                </StackPanel>

            </Grid>

        </Border>

    </Grid>

</Window>

'@

$script:Window = New-Window $xaml

$script:Window.FindName('Where').Text = "Saved in $script:ShopFolder. A drive without shop settings uses the defaults."


# Adds a labelled row to a panel and returns the control in it (a text box unless another control is given).
function Add-FieldRow {

    param($Panel, [string]$LabelText, [string]$Value = '', $Control = $null)

    $rowGrid = New-Object System.Windows.Controls.Grid
    $rowGrid.Margin = '0,8,0,0'

    $labelColumn = New-Object System.Windows.Controls.ColumnDefinition
    $labelColumn.Width = '220'
    $valueColumn = New-Object System.Windows.Controls.ColumnDefinition

    $rowGrid.ColumnDefinitions.Add($labelColumn)
    $rowGrid.ColumnDefinitions.Add($valueColumn)

    $label = New-Object System.Windows.Controls.TextBlock
    $label.Text = $LabelText
    $label.VerticalAlignment = 'Center'
    $label.TextWrapping = 'Wrap'

    if (-not $Control) {
        $Control = New-Object System.Windows.Controls.TextBox
        $Control.Text = $Value
    }

    [System.Windows.Controls.Grid]::SetColumn($Control, 1)

    [void]$rowGrid.Children.Add($label)
    [void]$rowGrid.Children.Add($Control)
    [void]$Panel.Children.Add($rowGrid)

    return $Control

}


# Makes a drop-down list. Each item shows its text and carries its value in Tag.
function New-ChoiceBox {

    param($Choices, $SelectedValue)

    $choiceBox = New-Object System.Windows.Controls.ComboBox

    foreach ($choice in $Choices) {

        $choiceItem = New-Object System.Windows.Controls.ComboBoxItem
        $choiceItem.Content = $choice.text
        $choiceItem.Tag = $choice.value

        [void]$choiceBox.Items.Add($choiceItem)

        if ($choice.value -eq $SelectedValue) {
            $choiceBox.SelectedItem = $choiceItem
        }
    }

    if ($choiceBox.SelectedIndex -lt 0) {
        $choiceBox.SelectedIndex = 0
    }

    return $choiceBox

}


# Makes a check box for a yes-or-no setting.
function New-SettingCheckBox {

    param([string]$Text, $IsTicked)

    $settingCheckBox = New-Object System.Windows.Controls.CheckBox
    $settingCheckBox.Content = $Text
    $settingCheckBox.IsChecked = ($IsTicked -ne $false)
    $settingCheckBox.Margin = '0,8,0,0'

    return $settingCheckBox

}


# Your shop

$shopPanel = $script:Window.FindName('ShopPanel')
$support = $script:CurrentBranding.support

$script:Fields = @{}
$script:Fields.company = Add-FieldRow $shopPanel 'Shop name' $script:CurrentBranding.company
$script:Fields.tagline = Add-FieldRow $shopPanel 'Tagline' $script:CurrentBranding.tagline
$script:Fields.model = Add-FieldRow $shopPanel 'Model name (in About)' $script:CurrentBranding.model
$script:Fields.phone = Add-FieldRow $shopPanel 'Support phone' $support.phone
$script:Fields.email = Add-FieldRow $shopPanel 'Support email' $support.email
$script:Fields.hours = Add-FieldRow $shopPanel 'Support hours' $support.hours
$script:Fields.url = Add-FieldRow $shopPanel 'Support website' $support.url
$script:Fields.sheetFileName = Add-FieldRow $shopPanel 'Build sheet file name' $script:CurrentBranding.sheetFileName
$script:Fields.bootMenuName = Add-FieldRow $shopPanel 'Boot menu name (Windows entry)' $script:CurrentBranding.bootMenuName

# The logo row: the file's name and buttons to choose or remove it.
$logoRow = New-Object System.Windows.Controls.StackPanel
$logoRow.Orientation = 'Horizontal'

$script:LogoLabel = New-Object System.Windows.Controls.TextBlock
$script:LogoLabel.VerticalAlignment = 'Center'
$script:LogoLabel.Margin = '0,0,12,0'

$pickLogoButton = New-Object System.Windows.Controls.Button
$pickLogoButton.Content = 'Choose logo...'
$pickLogoButton.Margin = '0,0,8,0'

$removeLogoButton = New-Object System.Windows.Controls.Button
$removeLogoButton.Content = 'Remove'

[void]$logoRow.Children.Add($script:LogoLabel)
[void]$logoRow.Children.Add($pickLogoButton)
[void]$logoRow.Children.Add($removeLogoButton)

[void](Add-FieldRow $shopPanel 'Logo (PNG or JPG)' -Control $logoRow)


# Shows the logo's file name, or says there is none.
function Update-LogoLabel {

    if ($script:PickedLogoPath) {
        $script:LogoLabel.Text = Split-Path -Leaf $script:PickedLogoPath
    }
    elseif ($script:LogoFileName) {
        $script:LogoLabel.Text = $script:LogoFileName
    }
    else {
        $script:LogoLabel.Text = 'No logo'
    }

}

Update-LogoLabel

$pickLogoButton.Add_Click({

    $logoDialog = New-Object Microsoft.Win32.OpenFileDialog
    $logoDialog.Filter = 'Logo images (*.png, *.jpg)|*.png;*.jpg;*.jpeg'

    if ($logoDialog.ShowDialog($script:Window)) {
        $script:PickedLogoPath = $logoDialog.FileName
        Update-LogoLabel
    }

})

$removeLogoButton.Add_Click({

    $script:PickedLogoPath = ''
    $script:LogoFileName = ''
    Update-LogoLabel

})

# Colours: the presets, plus the shop's own, which it picks one at a time.
$currentColors = $script:CurrentBranding.colors
$colorChoices = @()
$selectedPreset = 'custom'

foreach ($presetName in $script:ColorPresets.Keys) {

    $colorChoices += @{ text = $presetName; value = $presetName }

    $presetMatches = $true

    foreach ($colorName in $script:ColorPresets[$presetName].Keys) {

        if (-not $currentColors -or [string]$currentColors.$colorName -ne $script:ColorPresets[$presetName][$colorName]) {
            $presetMatches = $false
        }
    }

    if ($presetMatches) {
        $selectedPreset = $presetName
    }
}

$colorChoices += @{ text = 'Custom'; value = 'custom' }

$script:Fields.colors = Add-FieldRow $shopPanel 'Colours' -Control (New-ChoiceBox $colorChoices $selectedPreset)

# The custom colours start as the current ones. Each has a row with a sample and a button that opens Windows' colour picker.
$customColorLabels = [ordered]@{
    accent1     = 'Gradient start'
    accent2     = 'Gradient middle'
    accent3     = 'Gradient end'
    sheetAccent = 'Build sheet headings'
}

$currentPalette = Get-Palette $script:CurrentBranding
$script:CustomColors = [ordered]@{}
$script:ColorSamples = @{}

$script:CustomColorPanel = New-Object System.Windows.Controls.StackPanel
[void]$shopPanel.Children.Add($script:CustomColorPanel)


# Shows a custom colour in its sample. New-Brush is not used because it swaps the default colours for the shop's.
function Update-ColorSample {

    param([string]$ColorName)

    $script:ColorSamples[$ColorName].Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($script:CustomColors[$ColorName])

}


foreach ($colorName in $customColorLabels.Keys) {

    $script:CustomColors[$colorName] = $currentPalette[$colorName]

    $colorSample = New-Object System.Windows.Controls.Border
    $colorSample.Width = 48
    $colorSample.CornerRadius = '4'
    $colorSample.BorderThickness = '1'
    $colorSample.BorderBrush = New-Brush '#98A0B3'
    $colorSample.Margin = '0,0,8,0'
    $script:ColorSamples[$colorName] = $colorSample

    $pickColorButton = New-Object System.Windows.Controls.Button
    $pickColorButton.Content = 'Choose colour...'
    $pickColorButton.Tag = $colorName
    [System.Windows.Automation.AutomationProperties]::SetName($pickColorButton, "Choose colour: $($customColorLabels[$colorName])")

    $pickColorButton.Add_Click({

        param($clickedButton)

        $pickedName = [string]$clickedButton.Tag

        $colorDialog = New-Object System.Windows.Forms.ColorDialog
        $colorDialog.FullOpen = $true
        $colorDialog.Color = [System.Drawing.ColorTranslator]::FromHtml($script:CustomColors[$pickedName])

        if ($colorDialog.ShowDialog() -eq 'OK') {
            $script:CustomColors[$pickedName] = '#{0:X2}{1:X2}{2:X2}' -f $colorDialog.Color.R, $colorDialog.Color.G, $colorDialog.Color.B
            Update-ColorSample $pickedName
        }

    })

    $colorRow = New-Object System.Windows.Controls.StackPanel
    $colorRow.Orientation = 'Horizontal'
    [void]$colorRow.Children.Add($colorSample)
    [void]$colorRow.Children.Add($pickColorButton)

    [void](Add-FieldRow $script:CustomColorPanel $customColorLabels[$colorName] -Control $colorRow)
    Update-ColorSample $colorName
}


# The colour rows show only while Custom is chosen.
function Update-CustomColorPanel {

    if ([string]$script:Fields.colors.SelectedItem.Tag -eq 'custom') {
        $script:CustomColorPanel.Visibility = 'Visible'
    }
    else {
        $script:CustomColorPanel.Visibility = 'Collapsed'
    }

}

Update-CustomColorPanel

$script:Fields.colors.Add_SelectionChanged({ Update-CustomColorPanel })


# Software

$softwarePanel = $script:Window.FindName('SoftwarePanel')
$appChoiceOptions = @(
    @{ text = 'Always'; value = 'always' },
    @{ text = 'Ticked'; value = 'ticked' },
    @{ text = 'Offered'; value = 'offered' },
    @{ text = 'Hidden'; value = 'hidden' }
)

$script:AppChoiceBoxes = [ordered]@{}

foreach ($app in $appList) {
    $script:AppChoiceBoxes[$app.id] = Add-FieldRow $softwarePanel $app.name -Control (New-ChoiceBox $appChoiceOptions (Get-AppChoice $app))
}

# The shop's own winget apps: a list with Remove buttons, and a row to add one.
$addAppHeading = New-Object System.Windows.Controls.TextBlock
$addAppHeading.Text = "Add an app from winget (find its ID with: winget search <name>). Added apps are offered, unticked."
$addAppHeading.Margin = '0,16,0,0'
$addAppHeading.TextWrapping = 'Wrap'
[void]$softwarePanel.Children.Add($addAppHeading)

$script:ExtraAppPanel = New-Object System.Windows.Controls.StackPanel
[void]$softwarePanel.Children.Add($script:ExtraAppPanel)

$script:NewAppName = Add-FieldRow $softwarePanel 'Name'
$script:NewAppWinget = Add-FieldRow $softwarePanel 'Winget ID'

$addAppButton = New-Object System.Windows.Controls.Button
$addAppButton.Content = 'Add app'
$addAppButton.HorizontalAlignment = 'Left'
[void](Add-FieldRow $softwarePanel '' -Control $addAppButton)

# Silent switches for each .exe in Library\Apps\Extra. Without them an .exe goes on the "Your turn" checklist, because setup cannot know how to run it silently.
$script:ExtraSwitchBoxes = [ordered]@{}
$extraExeApps = @($appList | Where-Object { $_.id -like 'extra-*' -and ([string]$_.usb) -match '\.exe$' })

if ($extraExeApps.Count) {

    $switchesHeading = New-Object System.Windows.Controls.TextBlock
    $switchesHeading.Text = "Silent switches for the .exe installers in Library\Apps\Extra, for example /S or /VERYSILENT /NORESTART (the maker's site lists them). Leave one empty to click through it on the checklist instead."
    $switchesHeading.Margin = '0,16,0,0'
    $switchesHeading.TextWrapping = 'Wrap'
    [void]$softwarePanel.Children.Add($switchesHeading)

    $savedSwitches = $script:SavedShopSettings.extraInstallerSwitches

    foreach ($extraExeApp in $extraExeApps) {

        $installerName = Split-Path -Leaf ([string]$extraExeApp.usb)
        $savedSwitch = ''

        if ($savedSwitches) {
            $savedSwitch = [string]$savedSwitches.$installerName
        }

        $script:ExtraSwitchBoxes[$installerName] = Add-FieldRow $softwarePanel $installerName $savedSwitch
    }
}


# Redraws the list of the shop's winget apps.
function Update-ExtraAppPanel {

    $script:ExtraAppPanel.Children.Clear()

    foreach ($extraApp in $script:ExtraWingetApps) {

        $removeAppButton = New-Object System.Windows.Controls.Button
        $removeAppButton.Content = 'Remove'
        $removeAppButton.HorizontalAlignment = 'Left'
        $removeAppButton.Tag = $extraApp

        $removeAppButton.Add_Click({

            param($clickedButton)

            $script:ExtraWingetApps.Remove($clickedButton.Tag)
            Update-ExtraAppPanel

        })

        [void](Add-FieldRow $script:ExtraAppPanel "$($extraApp.name) ($($extraApp.winget))" -Control $removeAppButton)
    }

}

Update-ExtraAppPanel

$addAppButton.Add_Click({

    $newName = $script:NewAppName.Text.Trim()
    $newWinget = $script:NewAppWinget.Text.Trim()

    # Winget IDs are letters, digits, dots, dashes, underscores and plus signs, such as 7zip.7zip.
    if (-not $newName -or $newWinget -notmatch '^[A-Za-z0-9][A-Za-z0-9._+-]*$') {
        Set-SaveStatus 'Type a name and a winget ID (such as Notepad++.Notepad++) to add an app.' $true
        return
    }

    [void]$script:ExtraWingetApps.Add([ordered]@{ name = $newName; winget = $newWinget })

    $script:NewAppName.Text = ''
    $script:NewAppWinget.Text = ''

    Update-ExtraAppPanel

})

# Apps with no winget package need their installer copied onto the drive once. Only shown when this runs from the drive, because that is where the installers go.
if ($script:OnDrive -and -not $script:RequestedShopFolder) {

    $script:MissingInstallersHeading = New-Object System.Windows.Controls.TextBlock
    $script:MissingInstallersHeading.Margin = '0,16,0,0'
    $script:MissingInstallersHeading.TextWrapping = 'Wrap'
    [void]$softwarePanel.Children.Add($script:MissingInstallersHeading)

    $script:MissingInstallersPanel = New-Object System.Windows.Controls.StackPanel
    [void]$softwarePanel.Children.Add($script:MissingInstallersPanel)

    $script:AllApps = @(Read-Config 'apps.json')


    # Redraws the list of apps whose installer is not on the drive yet.
    function Update-MissingInstallersPanel {

        $script:MissingInstallersPanel.Children.Clear()
        $appsWithoutInstaller = @(Get-AppsWithoutInstaller $script:AllApps $script:DriveRoot)

        $script:MissingInstallersHeading.Text = if ($appsWithoutInstaller.Count) {
            "Installers to add: these apps have no winget package, so setup can only install them from the drive. Download each from its maker, then click Add installer and pick the file (an .exe, .msi or .zip). It goes into Library\Apps\<app> on this drive. Copy it into your master Library too."
        }
        else {
            'Installers to add: none. Every app without a winget package has its installer on the drive.'
        }

        foreach ($missingApp in $appsWithoutInstaller) {

            $openPageButton = New-Object System.Windows.Controls.Button
            $openPageButton.Content = 'Download page'
            $openPageButton.Tag = $missingApp

            $openPageButton.Add_Click({

                param($clickedButton)

                Start-Process ([string]$clickedButton.Tag.url)

            })

            $addInstallerButton = New-Object System.Windows.Controls.Button
            $addInstallerButton.Content = 'Add installer...'
            $addInstallerButton.Margin = '8,0,0,0'
            $addInstallerButton.Tag = $missingApp

            $addInstallerButton.Add_Click({

                param($clickedButton)

                $installerDialog = New-Object Microsoft.Win32.OpenFileDialog
                $installerDialog.Filter = 'Installers (*.exe, *.msi, *.zip)|*.exe;*.msi;*.zip'

                if (-not $installerDialog.ShowDialog($script:Window)) {
                    return
                }

                try {
                    Add-AppInstaller $clickedButton.Tag $script:DriveRoot $installerDialog.FileName
                    Set-SaveStatus "Added $($clickedButton.Tag.name) to $(Get-AppFolder $script:DriveRoot $clickedButton.Tag)"
                }
                catch {
                    Set-SaveStatus "Could not add $($clickedButton.Tag.name): $_" $true
                    Show-ShopProblem (Format-Problem -What "Could not add the installer for $($clickedButton.Tag.name)." -Why "Copying $($installerDialog.FileName) to $(Get-AppFolder $script:DriveRoot $clickedButton.Tag) failed." -Fix 'Check that the drive is plugged in, is not full and is not write-protected.', 'If it is a .zip, check that it opens. If it does not, download it again.' -ErrorRecord $_)
                }

                Update-MissingInstallersPanel

            })

            $buttonRow = New-Object System.Windows.Controls.StackPanel
            $buttonRow.Orientation = 'Horizontal'
            [void]$buttonRow.Children.Add($openPageButton)
            [void]$buttonRow.Children.Add($addInstallerButton)

            [void](Add-FieldRow $script:MissingInstallersPanel $missingApp.name -Control $buttonRow)
        }

    }

    Update-MissingInstallersPanel
}


# Setup

$setupPanel = $script:Window.FindName('SetupPanel')
$currentStress = $script:CurrentSettings.stress

# Whole-number settings: the box, and the smallest value allowed.
$script:NumberFields = [ordered]@{
    stressMinutes    = @((Add-FieldRow $setupPanel 'CPU stress test (minutes)' $currentStress.minutes), 1)
    gpuMinutes       = @((Add-FieldRow $setupPanel 'GPU stress test (minutes)' $currentStress.gpuMinutes), 1)
    updatePasses     = @((Add-FieldRow $setupPanel 'Windows Update passes' $script:CurrentSettings.updatePasses), 0)
    installerTimeout = @((Add-FieldRow $setupPanel 'Installer time limit (minutes)' $script:CurrentSettings.installerTimeoutMinutes), 1)
}

$script:RestorePointBox = New-SettingCheckBox 'Make a restore point at the end of setup' $script:CurrentSettings.restorePoint
$script:WelcomeBox = New-SettingCheckBox 'Put the build sheet on the desktop' $script:CurrentSettings.welcomeOnDesktop
$script:BlockDriversBox = New-SettingCheckBox 'Stop Windows Update replacing drivers' $script:CurrentSettings.blockWindowsUpdateDrivers

foreach ($settingCheckBox in $script:RestorePointBox, $script:WelcomeBox, $script:BlockDriversBox) {
    [void]$setupPanel.Children.Add($settingCheckBox)
}


# Windows region and edition

$regionPanel = $script:Window.FindName('RegionPanel')

$timeZoneChoices = @(@{ text = '(from config.env)'; value = '' })

foreach ($timeZone in [TimeZoneInfo]::GetSystemTimeZones()) {
    $timeZoneChoices += @{ text = $timeZone.DisplayName; value = $timeZone.Id }
}

$editionChoices = @(@{ text = '(from config.env)'; value = '' })

foreach ($editionName in $script:EditionKeys.Keys) {
    $editionChoices += @{ text = $editionName; value = $script:EditionKeys[$editionName] }
}

$keyboardChoices = @(@{ text = '(from config.env)'; value = '' })

foreach ($keyboardName in $script:Keyboards.Keys) {
    $keyboardChoices += @{ text = $keyboardName; value = $script:Keyboards[$keyboardName] }
}

# A saved keyboard that is not in the list gets its own entry, so saving the window keeps it.
$savedKeyboard = [string]$savedRegion.inputLocale

if ($savedKeyboard -and $script:Keyboards.Values -notcontains $savedKeyboard) {
    $keyboardChoices += @{ text = $savedKeyboard; value = $savedKeyboard }
}

$script:RegionFields = @{}
$script:RegionFields.timeZone = Add-FieldRow $regionPanel 'Time zone' -Control (New-ChoiceBox $timeZoneChoices ([string]$savedRegion.timeZone))
$script:RegionFields.locale = Add-FieldRow $regionPanel 'Language and formats (such as en-GB)' ([string]$savedRegion.locale)
$script:RegionFields.inputLocale = Add-FieldRow $regionPanel 'Keyboard' -Control (New-ChoiceBox $keyboardChoices $savedKeyboard)
$script:RegionFields.editionKey = Add-FieldRow $regionPanel 'Windows edition' -Control (New-ChoiceBox $editionChoices ([string]$savedRegion.editionKey))


# Checklist

$checklistPanel = $script:Window.FindName('ChecklistPanel')
$currentChecklist = $script:CurrentSettings.checklist

if (-not $currentChecklist) {
    $currentChecklist = [pscustomobject]@{}
}

$checklistSteps = [ordered]@{
    malwarebytes            = 'Malwarebytes: start the trial and set it up'
    defenderScan            = 'Windows Defender periodic scanning'
    threeDMark              = '3DMark: benchmark and stress test'
    samsungOverProvisioning = 'Samsung over-provisioning (setup still sets it)'
    zenTimings              = 'RAM timings with ZenTimings (AMD)'
    chromeDefault           = 'Chrome as the default browser'
}

$script:ChecklistBoxes = [ordered]@{}

foreach ($stepName in $checklistSteps.Keys) {

    $script:ChecklistBoxes[$stepName] = New-SettingCheckBox $checklistSteps[$stepName] $currentChecklist.$stepName

    [void]$checklistPanel.Children.Add($script:ChecklistBoxes[$stepName])
}


# Saving

$script:StatusText = $script:Window.FindName('Status')


# Shows a message next to the buttons, in red for a problem.
function Set-SaveStatus {

    param([string]$Message, [bool]$IsProblem = $false)

    $script:StatusText.Text = $Message

    if ($IsProblem) {
        $script:StatusText.Foreground = New-Brush '#F87171'
    }
    else {
        $script:StatusText.Foreground = New-Brush '#98A0B3'
    }

}


# Shows an error in full in its own window. The line next to the buttons only has room for a summary.
function Show-ShopProblem {

    param([string]$Problem)

    [void][System.Windows.MessageBox]::Show($script:Window, $Problem, 'Shop settings', 'OK', 'Error')

}


# The value in a drop-down list made by New-ChoiceBox.
function Get-ChoiceValue {

    param($ChoiceBox)

    return [string]$ChoiceBox.SelectedItem.Tag

}


# Collects everything the window shows, checks it and saves it. Returns $true when it was saved.
function Save-ShopWindow {

    $problems = @()
    $numbers = @{}
    $numberLabels = @{ stressMinutes = 'CPU stress test (minutes)'; gpuMinutes = 'GPU stress test (minutes)'; updatePasses = 'Windows Update passes'; installerTimeout = 'Installer time limit (minutes)' }

    foreach ($numberName in $script:NumberFields.Keys) {

        $numberBox = $script:NumberFields[$numberName][0]
        $smallestNumber = $script:NumberFields[$numberName][1]
        $parsedNumber = 0

        if ([int]::TryParse($numberBox.Text.Trim(), [ref]$parsedNumber) -and $parsedNumber -ge $smallestNumber) {
            $numbers[$numberName] = $parsedNumber
        }
        else {
            $problems += "$($numberLabels[$numberName]) is '$($numberBox.Text)', but it must be a whole number of at least $smallestNumber"
        }
    }

    $region = @{
        timeZone    = Get-ChoiceValue $script:RegionFields.timeZone
        locale      = $script:RegionFields.locale.Text.Trim()
        inputLocale = Get-ChoiceValue $script:RegionFields.inputLocale
        editionKey  = Get-ChoiceValue $script:RegionFields.editionKey
    }

    $problems += @(Test-RegionValues $region)

    if ($problems.Count) {
        Set-SaveStatus ('Not saved: ' + ($problems -join '. ')) $true
        return $false
    }

    # A newly picked logo is saved as logo.png or logo.jpg next to shop.json.
    if ($script:PickedLogoPath) {
        $script:LogoFileName = 'logo' + [IO.Path]::GetExtension($script:PickedLogoPath).ToLowerInvariant()
    }

    $presetName = Get-ChoiceValue $script:Fields.colors

    if ($presetName -eq 'custom') {
        $colors = Merge-CustomColors $script:SavedShopSettings.branding.colors $script:CustomColors

        if ((Get-ColorContrast $script:CustomColors.sheetAccent '#FFFFFF') -lt 3) {

            $lightColorAnswer = [System.Windows.MessageBox]::Show($script:Window, 'The build sheet heading colour is too light to read on white paper. Save it anyway?', 'Shop settings', 'YesNo', 'Warning')

            if ($lightColorAnswer -ne 'Yes') {
                Set-SaveStatus 'Not saved. Choose a darker colour for the build sheet headings.' $true
                return $false
            }
        }
    }
    else {
        $colors = $script:ColorPresets[$presetName]
    }

    $branding = [ordered]@{
        company       = $script:Fields.company.Text.Trim()
        tagline       = $script:Fields.tagline.Text.Trim()
        model         = $script:Fields.model.Text.Trim()
        logo          = $script:LogoFileName
        sheetFileName = $script:Fields.sheetFileName.Text.Trim()
        bootMenuName  = $script:Fields.bootMenuName.Text.Trim()
        support       = [ordered]@{
            phone = $script:Fields.phone.Text.Trim()
            email = $script:Fields.email.Text.Trim()
            hours = $script:Fields.hours.Text.Trim()
            url   = $script:Fields.url.Text.Trim()
        }
    }

    $branding.colors = $colors

    $checklist = [ordered]@{}

    foreach ($stepName in $script:ChecklistBoxes.Keys) {
        $checklist[$stepName] = [bool]$script:ChecklistBoxes[$stepName].IsChecked
    }

    $extraInstallerSwitches = [ordered]@{}

    foreach ($installerName in $script:ExtraSwitchBoxes.Keys) {

        # A blank one is passed on too, so clearing the box removes the saved switches.
        $extraInstallerSwitches[$installerName] = $script:ExtraSwitchBoxes[$installerName].Text.Trim()
    }

    $appChoices = [ordered]@{}

    foreach ($appId in $script:AppChoiceBoxes.Keys) {
        $appChoices[$appId] = Get-ChoiceValue $script:AppChoiceBoxes[$appId]
    }

    $values = @{
        branding  = $branding
        settings  = [ordered]@{
            installerTimeoutMinutes   = $numbers.installerTimeout
            updatePasses              = $numbers.updatePasses
            restorePoint              = [bool]$script:RestorePointBox.IsChecked
            welcomeOnDesktop          = [bool]$script:WelcomeBox.IsChecked
            blockWindowsUpdateDrivers = [bool]$script:BlockDriversBox.IsChecked
            stress                    = [ordered]@{ minutes = $numbers.stressMinutes; gpuMinutes = $numbers.gpuMinutes }
            checklist                 = $checklist
        }
        apps      = $appChoices
        extraApps = @($script:ExtraWingetApps)
        extraInstallerSwitches = $extraInstallerSwitches
        region    = $region
    }

    $defaults = @{ branding = $script:DefaultBranding; settings = $script:DefaultSettings; apps = $script:DefaultAppChoices }

    try {
        # Any copy that fails goes to the catch below, so the window never says "Saved" when it was not.
        $ErrorActionPreference = 'Stop'

        [void][IO.Directory]::CreateDirectory($script:ShopFolder)

        # Only one logo is kept, so an old logo.jpg doesn't linger after a logo.png is picked (or the logo is removed).
        if ($script:PickedLogoPath -or -not $script:LogoFileName) {
            # The picked file can be the saved logo itself, which must not be deleted.
            Get-ChildItem -LiteralPath $script:ShopFolder -Filter 'logo.*' -File | Where-Object { $_.FullName -ne $script:PickedLogoPath } | Remove-Item -Force
        }

        if ($script:PickedLogoPath) {

            $savedLogoPath = [IO.Path]::GetFullPath((Join-Path $script:ShopFolder $script:LogoFileName))

            if ($script:PickedLogoPath -ne $savedLogoPath) {
                Copy-Item -LiteralPath $script:PickedLogoPath -Destination $savedLogoPath -Force
            }

            $script:PickedLogoPath = ''
        }

        [IO.File]::WriteAllText((Join-Path $script:ShopFolder 'shop.json'), (ConvertTo-ShopJson $values $defaults $script:SavedShopSettings), (New-Object Text.UTF8Encoding $false))

        # The boot menu art is drawn from the saved branding, then copied onto the drive's boot menu when this is the drive.
        $themeFolder = Join-Path $script:ShopFolder 'theme'
        New-BootArt (Get-Branding) $themeFolder

        $driveThemeFolder = Join-Path $script:DriveRoot 'ventoy\theme'
        $driveAnswerFile = Join-Path $script:DriveRoot 'ventoy\autounattend.xml'
        $savedToDrive = $script:OnDrive -and -not $script:RequestedShopFolder

        if ($savedToDrive -and (Test-Path -LiteralPath $driveThemeFolder)) {
            Copy-Item -Path (Join-Path $themeFolder '*.png') -Destination $driveThemeFolder -Force
        }

        # The Windows entry's name in the boot menu. A blank name puts the default back.
        $driveBootMenu = Join-Path $script:DriveRoot 'ventoy\ventoy.json'

        if ($savedToDrive -and (Test-Path -LiteralPath $driveBootMenu)) {

            $bootMenuName = $branding.bootMenuName

            if (-not $bootMenuName) {
                $bootMenuName = $script:DefaultBranding.bootMenuName
            }

            $bootMenuText = [IO.File]::ReadAllText($driveBootMenu)
            [IO.File]::WriteAllText($driveBootMenu, (Set-WindowsMenuName $bootMenuText $bootMenuName), (New-Object Text.UTF8Encoding $false))
        }

        # The region goes straight into the drive's answer file. Blank values take config.env's again the next time make-usb writes the drive.
        if ($savedToDrive -and (Test-Path -LiteralPath $driveAnswerFile)) {
            Set-AnswerFileRegion $driveAnswerFile $region
        }
    }
    catch {
        Set-SaveStatus "Not saved: $($_.Exception.Message)" $true
        Show-ShopProblem (Format-Problem -What 'The shop settings were not fully saved.' -Why "Writing to $script:ShopFolder or the drive's boot menu failed partway, so some changes may be saved and others not." -Fix 'Check that the drive is plugged in, is not full and is not write-protected, and that no other program has its files open.', 'Then click Save again.' -ErrorRecord $_)
        return $false
    }

    Update-LogoLabel

    if ($script:RequestedShopFolder) {
        Set-SaveStatus 'Saved. make-usb copies these settings to the drive with the scripts step.'
    }
    else {
        Set-SaveStatus 'Saved. PCs set up from this drive from now on use these settings. Restart this window to see the new colours.'
    }

    return $true

}


$script:Window.FindName('Save').Add_Click({ [void](Save-ShopWindow) })

$script:Window.FindName('Close').Add_Click({ $script:Window.Close() })

# Export copies the saved shop folder somewhere else, such as another drive or the project's build\shop folder.
$script:Window.FindName('Export').Add_Click({

    if (-not (Test-Path -LiteralPath (Join-Path $script:ShopFolder 'shop.json'))) {
        Set-SaveStatus 'There are no shop settings to export yet. Save them first.' $true
        return
    }

    $folderDialog = New-Object System.Windows.Forms.FolderBrowserDialog
    $folderDialog.Description = 'Choose a folder to copy the shop settings into (such as build\shop in the project)'

    if ($folderDialog.ShowDialog() -ne 'OK') {
        return
    }

    try {
        Copy-Item -Path (Join-Path $script:ShopFolder '*') -Destination $folderDialog.SelectedPath -Recurse -Force -ErrorAction Stop
    }
    catch {
        Set-SaveStatus "Not exported: $($_.Exception.Message)" $true
        Show-ShopProblem (Format-Problem -What 'The shop settings were not exported.' -Why "Copying them to $($folderDialog.SelectedPath) failed." -Fix 'Choose a folder you can save files in, on a drive with free space.' -ErrorRecord $_)
        return
    }

    Set-SaveStatus "Exported to $($folderDialog.SelectedPath)."

})

# Import replaces the shop settings with exported ones, then opens the window again to show them.
$script:Window.FindName('Import').Add_Click({

    $folderDialog = New-Object System.Windows.Forms.FolderBrowserDialog
    $folderDialog.Description = 'Choose a folder holding exported shop settings (shop.json)'

    if ($folderDialog.ShowDialog() -ne 'OK') {
        return
    }

    if (-not (Test-Path -LiteralPath (Join-Path $folderDialog.SelectedPath 'shop.json'))) {
        Set-SaveStatus "Not imported: $($folderDialog.SelectedPath) has no shop.json file in it. Choose the folder that Export copied the settings into." $true
        return
    }

    try {
        [void][IO.Directory]::CreateDirectory($script:ShopFolder)
        Copy-Item -Path (Join-Path $folderDialog.SelectedPath '*') -Destination $script:ShopFolder -Recurse -Force -ErrorAction Stop
    }
    catch {
        Set-SaveStatus "Not imported: $($_.Exception.Message)" $true
        Show-ShopProblem (Format-Problem -What 'The shop settings were not fully imported.' -Why "Copying them from $($folderDialog.SelectedPath) to $script:ShopFolder failed partway." -Fix 'Check that the drive is plugged in, is not full and is not write-protected, then import again.' -ErrorRecord $_)
        return
    }


    $restartArguments = "-STA -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$script:SelfPath`""

    if ($script:RequestedShopFolder) {
        $restartArguments += " -ShopFolder `"$script:RequestedShopFolder`""
    }

    Start-Process powershell.exe -WindowStyle Hidden -ArgumentList $restartArguments
    $script:Window.Close()

})

[void]$script:Window.ShowDialog()