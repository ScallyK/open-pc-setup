# Shop settings: what the Shop settings window (Shop.ps1) saves, and the boot menu art it draws. Windows PowerShell 5.1 compatible; keep this file ASCII.
# Setup reads the saved settings through Read-Config and Set-ShopAppChoices (Common.ps1 and Apps.ps1). Without a shop.json every default is used.

# The patterns each region value must match before it goes into the answer file. They match the ones in build/make-usb.ps1 and build/make-usb.sh, so keep the three in step.
$script:RegionPatterns = [ordered]@{
    timeZone    = '[A-Za-z0-9 ().+\-]{2,64}'
    locale      = '[a-z]{2,3}-[A-Za-z]{2,4}(-[A-Za-z]+)?'
    inputLocale = '[0-9A-Fa-f]{4}:[0-9A-Fa-f]{8}(;[0-9A-Fa-f]{4}:[0-9A-Fa-f]{8})*'
    editionKey  = '[A-Z0-9]{5}(-[A-Z0-9]{5}){4}'
}

# What each region value is called in the window, and what it should look like, for error messages.
$script:RegionLabels = @{
    timeZone    = 'Time zone'
    locale      = 'Language and formats'
    inputLocale = 'Keyboard'
    editionKey  = 'Windows edition'
}

$script:RegionHelp = @{
    timeZone    = 'Pick one from the list'
    locale      = 'Use a language and a country, such as en-GB or en-US'
    inputLocale = 'Pick one from the list'
    editionKey  = 'Pick one from the list'
}

# The answer file elements each region value fills. The language fills all three language elements, as LOCALE does in config.env.
$script:RegionElements = [ordered]@{
    timeZone    = @('TimeZone')
    locale      = @('SystemLocale', 'UILanguage', 'UserLocale')
    inputLocale = @('InputLocale')
    editionKey  = @('Key')
}

# Microsoft's generic install keys. They pick the edition Windows installs but do not activate it.
$script:EditionKeys = [ordered]@{
    'Windows 11 Home' = 'YTMG3-N6DKC-DKB77-7M9GH-8HVX7'
    'Windows 11 Pro'  = 'VK7JG-NPHTM-C97JM-9MPGT-3V66T'
}

# Common keyboards, and the code the answer file needs for each: the language, then the keyboard layout. A code typed into shop.json by hand can be any other.
$script:Keyboards = [ordered]@{
    'US' = '0409:00000409'
    'UK' = '0809:00000809'
    'Irish' = '1809:00001809'
    'Canadian (English)' = '1009:00000409'
    'Canadian (French)' = '0c0c:00001009'
    'Australian' = '0c09:00000409'
    'Indian (English)' = '4009:00004009'
    'Danish' = '0406:00000406'
    'Dutch (US International)' = '0413:00020409'
    'Finnish' = '040b:0000040b'
    'French' = '040c:0000040c'
    'German' = '0407:00000407'
    'Italian' = '0410:00000410'
    'Latin American' = '080a:0000080a'
    'Norwegian' = '0414:00000414'
    'Polish' = '0415:00000415'
    'Portuguese' = '0816:00000816'
    'Portuguese (Brazil)' = '0416:00000416'
    'Spanish' = '040a:0000040a'
    'Swedish' = '041d:0000041d'
}

# Colour presets offered in the window. Each sets the three accent colours (used for buttons and the boot menu highlight) and the build sheet's accent.
$script:ColorPresets = [ordered]@{
    'Blue (default)' = [ordered]@{ accent1 = '#3B82F6'; accent2 = '#6366F1'; accent3 = '#8B5CF6'; sheetAccent = '#4F46E5' }
    'Green'          = [ordered]@{ accent1 = '#22C55E'; accent2 = '#10B981'; accent3 = '#14B8A6'; sheetAccent = '#059669' }
    'Orange'         = [ordered]@{ accent1 = '#F59E0B'; accent2 = '#F97316'; accent3 = '#EF4444'; sheetAccent = '#EA580C' }
    'Red'            = [ordered]@{ accent1 = '#EF4444'; accent2 = '#E11D48'; accent3 = '#DB2777'; sheetAccent = '#DC2626' }
    'Purple'         = [ordered]@{ accent1 = '#A855F7'; accent2 = '#8B5CF6'; accent3 = '#EC4899'; sheetAccent = '#7C3AED' }
    'Teal'           = [ordered]@{ accent1 = '#06B6D4'; accent2 = '#0EA5E9'; accent3 = '#3B82F6'; sheetAccent = '#0891B2' }
}


# Lays the colours picked in the window over the shop's saved ones, so colours the window doesn't offer (such as a background typed into shop.json) are kept.
function Merge-CustomColors {

    param($SavedColors, $PickedColors)

    $mergedColors = [ordered]@{}

    if ($SavedColors) {

        foreach ($savedColor in $SavedColors.PSObject.Properties) {
            $mergedColors[$savedColor.Name] = $savedColor.Value
        }
    }

    foreach ($pickedName in $PickedColors.Keys) {
        $mergedColors[$pickedName] = $PickedColors[$pickedName]
    }

    return $mergedColors

}


# The choice the Software tab shows for an app: "always", "ticked", "offered" or "hidden".
function Get-AppChoice {

    param($App)

    if ($App.hidden) {
        return 'hidden'
    }

    if ($App.always) {
        return 'always'
    }

    if ($App.default -eq $false) {
        return 'offered'
    }

    return 'ticked'

}


# Returns only the values that differ from the defaults, or $null when nothing differs. Groups (hashtables) are compared one value at a time, so shop.json only holds what the shop changed.
# A blank value where the default has none counts as unchanged.
# Saved is what shop.json holds already. Its values that are not in Values (typed by hand, with no field in the window) are kept.
function Get-ChangedValues {

    param($Values, $Defaults, $Saved = $null)

    if ($Values -is [System.Collections.IDictionary]) {

        $changedValues = [ordered]@{}

        if ($Saved -is [System.Management.Automation.PSCustomObject]) {

            foreach ($savedProperty in $Saved.PSObject.Properties) {
                $changedValues[$savedProperty.Name] = $savedProperty.Value
            }
        }

        foreach ($valueName in @($Values.Keys)) {

            $defaultValue = $null

            if ($Defaults -is [System.Collections.IDictionary]) {
                $defaultValue = $Defaults[$valueName]
            }
            elseif ($Defaults -and $Defaults.PSObject.Properties[$valueName]) {
                $defaultValue = $Defaults.$valueName
            }

            $changedValue = Get-ChangedValues $Values[$valueName] $defaultValue $changedValues[$valueName]

            if ($null -ne $changedValue) {
                $changedValues[$valueName] = $changedValue
            }
            else {
                $changedValues.Remove($valueName)
            }
        }

        if ($changedValues.Count -eq 0) {
            return $null
        }

        return $changedValues
    }

    # Single values are compared as JSON text, so 10 read from a file equals 10 typed into the window, and a missing default equals a blank value.
    $valueText = ConvertTo-Json -InputObject $Values -Compress
    $defaultText = ConvertTo-Json -InputObject $Defaults -Compress

    if ($null -eq $Defaults -and ($null -eq $Values -or [string]$Values -eq '')) {
        return $null
    }

    if ($valueText -eq $defaultText) {
        return $null
    }

    return $Values

}


# Checks the region values the window collected. Returns a list of problems; an empty list means every value can go into the answer file. Blank values are allowed: they keep config.env's.
function Test-RegionValues {

    param($Region)

    $problems = @()

    foreach ($regionName in $script:RegionPatterns.Keys) {

        $regionValue = [string]$Region[$regionName]

        if (-not $regionValue) {
            continue
        }

        # [regex]::IsMatch is case-sensitive (PowerShell's -match is not), and \A..\z must match the whole value.
        if (-not [regex]::IsMatch($regionValue, "\A(?:$($script:RegionPatterns[$regionName]))\z")) {
            $problems += "$($script:RegionLabels[$regionName]) is '$regionValue', which is not valid. $($script:RegionHelp[$regionName])"
        }
    }

    return $problems

}


# Writes the region values into an answer file that make-usb already wrote, so a change in the window reaches the drive without rebuilding it. Blank values leave the file's value alone.
function Set-AnswerFileRegion {

    param([string]$AnswerFilePath, $Region)

    $problems = @(Test-RegionValues $Region)

    if ($problems.Count) {
        throw ($problems -join '. ')
    }

    $answerFileText = [IO.File]::ReadAllText($AnswerFilePath, [Text.Encoding]::UTF8)

    foreach ($regionName in $script:RegionElements.Keys) {

        $regionValue = [string]$Region[$regionName]

        if (-not $regionValue) {
            continue
        }

        foreach ($elementName in $script:RegionElements[$regionName]) {

            # The value was checked above, so it holds no characters with a meaning in XML or in a regex replacement.
            $answerFileText = [regex]::Replace($answerFileText, "(<$elementName>)[^<]*(</$elementName>)", "`${1}$regionValue`${2}")
        }
    }

    # Parsing fails (and stops the save) if the finished file is not valid XML.
    [void]([xml]$answerFileText)

    [IO.File]::WriteAllText($AnswerFilePath, $answerFileText, (New-Object Text.UTF8Encoding $false))

}


# Builds the shop.json text from everything the window shows. Only values that differ from the defaults are kept, so a later version of this project can still change the rest.
# Apps winget cannot fetch (no winget package) whose folder on the drive has no installer yet. The Shop settings window lists them with their download page, since only the shop can add them.
function Get-AppsWithoutInstaller {

    param($AppList, [string]$DriveRoot)

    return @($AppList | Where-Object { -not $_.winget -and $_.url -and -not (Find-AppInstaller $_ $DriveRoot) })

}

# Puts a downloaded installer into an app's folder on the drive. A .zip is unpacked there; when it holds a single folder (as 3DMark's does), that folder's contents are moved up, so the installer sits where setup looks for it.
function Add-AppInstaller {

    param($App, [string]$DriveRoot, [string]$DownloadedFile)

    $appFolder = Get-AppFolder $DriveRoot $App
    [void][IO.Directory]::CreateDirectory($appFolder)

    if ($DownloadedFile -notmatch '\.zip$') {
        Copy-Item -LiteralPath $DownloadedFile -Destination $appFolder -Force
        return
    }

    Expand-Archive -LiteralPath $DownloadedFile -DestinationPath $appFolder -Force

    $unpackedItems = @(Get-ChildItem -LiteralPath $appFolder -Force | Where-Object { -not $_.Name.StartsWith('.') })

    if ($unpackedItems.Count -eq 1 -and $unpackedItems[0].PSIsContainer) {

        Get-ChildItem -LiteralPath $unpackedItems[0].FullName -Force | Move-Item -Destination $appFolder -Force
        Remove-Item -LiteralPath $unpackedItems[0].FullName -Recurse -Force
    }

}

function ConvertTo-ShopJson {

    param($Values, $Defaults, $Saved = $null)

    $allValues = [ordered]@{}

    # Regions and installer switches have no defaults (a blank region comes from config.env), so every one that is filled in is kept.
    foreach ($sectionName in 'branding', 'settings', 'apps', 'extraInstallerSwitches', 'region') {

        if ($Values[$sectionName]) {
            $allValues[$sectionName] = $Values[$sectionName]
        }
    }

    $shopSettings = Get-ChangedValues $allValues $Defaults $Saved

    if ($null -eq $shopSettings) {
        $shopSettings = [ordered]@{}
    }

    # The window shows every app the shop added, so its list replaces the saved one. Where-Object drops the $null that @() makes from a missing list.
    $extraApps = @($Values.extraApps | Where-Object { $_ })

    if ($extraApps.Count) {
        $shopSettings['extraApps'] = $extraApps
    }
    else {
        $shopSettings.Remove('extraApps')
    }

    return (ConvertTo-Json -InputObject $shopSettings -Depth 8)

}


# Draws the boot menu images from the branding: the same pictures build/make-theme.py draws, made with Windows' own graphics, so no Python is needed.
# Writes background.png (1280x720: background colour, logo, accent rule above the menu), select_c.png and select_w.png (the highlight bar) into OutputFolder.
function New-BootArt {

    param($Branding, [string]$OutputFolder)

    Add-Type -AssemblyName System.Drawing

    $palette = Get-Palette $Branding
    $backgroundColor = [System.Drawing.ColorTranslator]::FromHtml($palette.background)
    $accentColors = @('accent1', 'accent2', 'accent3') | ForEach-Object { [System.Drawing.ColorTranslator]::FromHtml($palette[$_]) }

    # The colour a given fraction (0 to 1) of the way from one colour to another.
    $blendColors = {

        param($StartColor, $EndColor, [double]$Fraction)

        [System.Drawing.Color]::FromArgb(
            [int][math]::Round($StartColor.R + ($EndColor.R - $StartColor.R) * $Fraction),
            [int][math]::Round($StartColor.G + ($EndColor.G - $StartColor.G) * $Fraction),
            [int][math]::Round($StartColor.B + ($EndColor.B - $StartColor.B) * $Fraction))
    }

    [void][IO.Directory]::CreateDirectory($OutputFolder)

    $background = New-Object System.Drawing.Bitmap 1280, 720
    $graphics = [System.Drawing.Graphics]::FromImage($background)

    try {
        $graphics.Clear($backgroundColor)
        $graphics.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic

        # The logo is scaled down (never up) to fit a 440x250 box, centred across the top of the screen.
        $logoPath = Get-LogoPath $Branding

        if ($logoPath) {

            $logo = [System.Drawing.Image]::FromFile($logoPath)

            try {
                $logoScale = [math]::Min(1, [math]::Min(440 / $logo.Width, 250 / $logo.Height))
                $logoWidth = [int][math]::Round($logo.Width * $logoScale)
                $logoHeight = [int][math]::Round($logo.Height * $logoScale)

                $graphics.DrawImage($logo, [int]((1280 - $logoWidth) / 2), [int](40 + (250 - $logoHeight) / 2), $logoWidth, $logoHeight)
            }
            finally {
                $logo.Dispose()
            }
        }
    }
    finally {
        $graphics.Dispose()
    }

    # Accent rule above the menu, two pixels high: accent1 fades into accent2 over the first half, then accent2 into accent3.
    $ruleLeft = 340
    $ruleRight = 940
    $ruleTop = 312

    for ($column = $ruleLeft; $column -lt $ruleRight; $column++) {

        $fraction = ($column - $ruleLeft) / ($ruleRight - $ruleLeft)

        if ($fraction -lt 0.5) {
            $ruleColor = & $blendColors $accentColors[0] $accentColors[1] ($fraction * 2)
        }
        else {
            $ruleColor = & $blendColors $accentColors[1] $accentColors[2] (($fraction - 0.5) * 2)
        }

        $background.SetPixel($column, $ruleTop, $ruleColor)
        $background.SetPixel($column, $ruleTop + 1, $ruleColor)
    }

    $background.Save((Join-Path $OutputFolder 'background.png'), [System.Drawing.Imaging.ImageFormat]::Png)
    $background.Dispose()

    # Highlight bar: a tinted centre (select_c) and the same tint with an accent edge three pixels wide (select_w).
    $highlightColor = & $blendColors $backgroundColor $accentColors[1] 0.28

    $highlightCentre = New-Object System.Drawing.Bitmap 8, 40
    $centreGraphics = [System.Drawing.Graphics]::FromImage($highlightCentre)
    $centreGraphics.Clear($highlightColor)
    $centreGraphics.Dispose()
    $highlightCentre.Save((Join-Path $OutputFolder 'select_c.png'), [System.Drawing.Imaging.ImageFormat]::Png)
    $highlightCentre.Dispose()

    $highlightEdge = New-Object System.Drawing.Bitmap 4, 40
    $edgeGraphics = [System.Drawing.Graphics]::FromImage($highlightEdge)
    $edgeGraphics.Clear($highlightColor)

    $edgeBrush = New-Object System.Drawing.SolidBrush $accentColors[1]
    $edgeGraphics.FillRectangle($edgeBrush, 0, 0, 3, 40)
    $edgeBrush.Dispose()

    $edgeGraphics.Dispose()
    $highlightEdge.Save((Join-Path $OutputFolder 'select_w.png'), [System.Drawing.Imaging.ImageFormat]::Png)
    $highlightEdge.Dispose()

}

# Renames the Windows entry in the boot menu (ventoy.json's menu_alias for /ISO/1-Windows11.iso) and leaves the rest of the file as it is. Quotes and backslashes are dropped from the name so the file stays valid JSON.
# build/make-usb.ps1 and build/make-usb.sh do the same when they write the drive; keep the three in step.
function Set-WindowsMenuName {

    param([string]$VentoyJsonText, [string]$Name)

    $safeName = ($Name -replace '["\\]', '').Trim()

    if (-not $safeName) {
        return $VentoyJsonText
    }

    $windowsEntryPattern = '("image"\s*:\s*"/ISO/1-Windows11\.iso"\s*,\s*"alias"\s*:\s*")[^"]*(")'

    return [regex]::Replace($VentoyJsonText, $windowsEntryPattern, [System.Text.RegularExpressions.MatchEvaluator] { param($entryMatch) $entryMatch.Groups[1].Value + $safeName + $entryMatch.Groups[2].Value })

}