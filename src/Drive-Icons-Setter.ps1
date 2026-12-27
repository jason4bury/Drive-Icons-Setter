<#
.SYNOPSIS
    Drive Icons Setter - Puts your own icons (and names) on your drives in File Explorer.

.DESCRIPTION
    PowerShell/WPF tool for putting your own icons on your drives in File Explorer.

    Lists every drive, and gives the one you pick an icon of your own: a picture (made into a proper
    multi-size .ico), an .ico file, or one of Windows' own icons. It can also change the name File
    Explorer shows for a drive. Everything is set per user under
    HKCU\Software\Classes\Applications\Explorer.exe\Drives, so no admin is needed.

    Project layout (house style):
        <project>\Source\               the git repo (this script is in Source\src\)
        <project>\Source\assets\        icon (.ico) and logo (.png)
        <project>\Builds\               "Drive Icons Setter v<version>\" release folders, their zips and
                                        "Drive Icons Setter.lnk", made by Build.cmd (no exe)
    Settings, icons and log: %APPDATA%\Drive Icons Setter

.NOTES
    Author:    Jason Rhodes
    Copyright: (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
    Version:   see $script:AppVersion below and CHANGELOG.md
    Runs in Windows PowerShell 5.1 on an STA thread (WPF needs it).
#>

#Requires -Version 5.1
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'

# The version lives here and in CHANGELOG.md; Build.cmd stops if they disagree.
# Two-digit minor: 1.00, 1.01 ... 1.10. The release folder is "Drive Icons Setter v<version>".
$script:AppName     = 'Drive Icons Setter'
$script:AppVersion  = '1.03'
$script:Description = 'PowerShell/WPF tool for putting your own icons on your drives in File Explorer'
$script:Copyright   = 'Copyright (c) 2026 Jason Rhodes'
$script:RepoUrl     = 'https://github.com/jason4bury/Drive-Icons-Setter'
$script:IsPrivate   = $false   # private tools keep their data in <project>\Data, inside the vault
$script:AppId       = 'jason4bury.Drive-Icons-Setter'   # taskbar ID; the shortcut made by New-DriveIconsSetterShortcut.ps1 uses the same one

# ---------------------------------------------------------------------------
#  Where is everything? No exe: this script runs from Source\src\ (while
#  developing) or from a release folder, Builds\Drive Icons Setter v<version>\ (or
#  wherever the release zip was unpacked), with assets\ beside it.
# ---------------------------------------------------------------------------
# WPF needs an STA thread. Started any other way, restart in Windows PowerShell with -STA.
if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    Start-Process -FilePath $ps -ArgumentList (@('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`""))
    return
}

# One taskbar button with the tool's own icon (not PowerShell's), and pinning it pins the tool.
try {
    Add-Type -Namespace 'HomeTool' -Name 'Shell' -MemberDefinition '[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string appId);'
    [void][HomeTool.Shell]::SetCurrentProcessExplicitAppUserModelID($script:AppId)
} catch { Write-Verbose "No taskbar ID: $($_.Exception.Message)" }

$script:ProgramDir = Split-Path -Parent $PSCommandPath
$script:AssetsDir  = @((Join-Path $script:ProgramDir 'assets'), (Join-Path (Split-Path -Parent $script:ProgramDir) 'assets')) |
    Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $script:AssetsDir) { $script:AssetsDir = Join-Path $script:ProgramDir 'assets' }

function Get-DataDir {
    <# Public tools: %APPDATA%\<App Name>. Never inside Source\ (keeps personal data out of git) or a
       release folder (each version has its own, so data kept there would be left behind by the next
       version). DIS_DATA_DIR overrides it (for tests). #>
    if ($env:DIS_DATA_DIR) { return $env:DIS_DATA_DIR }
    if (-not $script:IsPrivate) { return (Join-Path $env:APPDATA $script:AppName) }
    $up = Split-Path -Parent $script:ProgramDir
    if (@('Source', 'Builds') -contains (Split-Path -Leaf $up)) { return (Join-Path (Split-Path -Parent $up) 'Data') }
    return (Join-Path $script:ProgramDir 'Data')
}
$script:DataDir      = Get-DataDir
$script:SettingsPath = Join-Path $script:DataDir 'settings.json'
$script:LogPath      = Join-Path $script:DataDir "$($script:AppName).log"
if (-not (Test-Path -LiteralPath $script:DataDir)) { New-Item -ItemType Directory -Path $script:DataDir -Force | Out-Null }

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml, System.IO.Compression, System.IO.Compression.FileSystem

# ---------------------------------------------------------------------------
#  Small helpers
# ---------------------------------------------------------------------------
function Write-AppLog {
    param([string]$Message)
    try { Add-Content -LiteralPath $script:LogPath -Value ('{0}  {1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $Message) -Encoding UTF8 }
    catch { Write-Verbose "Couldn't write the log: $($_.Exception.Message)" }
}

function Get-AssetImage {
    <# A frozen image for a WPF Image or window Icon, or $null if the asset is missing. #>
    param([string]$Name)
    $path = Join-Path $script:AssetsDir $Name
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    if ($Name -like '*.ico') { return [Windows.Media.Imaging.BitmapFrame]::Create((New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))), 'None', 'OnLoad') }   # every size of the .ico, so the taskbar and title bar get a sharp, full-size icon
    $img = New-Object Windows.Media.Imaging.BitmapImage
    $img.BeginInit()
    $img.StreamSource = New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))
    $img.CacheOption = 'OnLoad'
    $img.EndInit(); $img.Freeze()
    return $img
}

function Get-AppSetting {
    <# Settings from settings.json in the data folder, with the defaults for anything unset. #>
    $s = [ordered]@{
        Look  = 'System'   # Light, Dark or System (the same as Windows)
        Scope = 'All'      # where icons are set: All (everyone on this PC, admin) or Me (just this user)
    }
    if (Test-Path -LiteralPath $script:SettingsPath) {
        try {
            $j = Get-Content -LiteralPath $script:SettingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($p in $j.PSObject.Properties) { if ($s.Contains($p.Name)) { $s[$p.Name] = [string]$p.Value } }
        } catch { Write-AppLog "settings.json couldn't be read: $($_.Exception.Message)" }
    }
    return $s
}

function Save-AppSetting {
    try { ConvertTo-Json -InputObject ([pscustomobject]$script:Settings) -Depth 3 | Set-Content -LiteralPath $script:SettingsPath -Encoding UTF8 }
    catch { Write-AppLog "settings.json couldn't be saved: $($_.Exception.Message)" }
}

# ---------------------------------------------------------------------------
#  Look: Light, Dark or System (follow Windows), used from the next start.
#  The colour is fixed: it's chosen when the app is built, not in Settings.
#  The light and dark shades are worked out from it. (DIS_PREVIEW_ACCENT is only for making colour previews.)
# ---------------------------------------------------------------------------
$script:Settings = Get-AppSetting
function Test-DarkLook {
    switch ($script:Settings.Look) {
        'Dark' { return $true }
        'System' {
            try { return ([int](Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction Stop).AppsUseLightTheme -eq 0) }
            catch { return $false }   # no Windows look setting to read: use the light look
        }
        default { return $false }
    }
}
$script:Dark = Test-DarkLook
$script:AccentColour = '#1F6F9F'   # Ocean, picked by Jason 2026-12-15
if ($env:DIS_PREVIEW_ACCENT -match '^#[0-9A-Fa-f]{6}$') { $script:AccentColour = $env:DIS_PREVIEW_ACCENT }
function Get-Mix([string]$A, [string]$B, [double]$Part) {
    <# Colour A mixed with colour B: Part 0 is all B, 1 is all A. #>
    $ca = [Windows.Media.ColorConverter]::ConvertFromString($A); $cb = [Windows.Media.ColorConverter]::ConvertFromString($B)
    $m = { param($x, $y) [byte][Math]::Round($x * $Part + $y * (1 - $Part)) }
    return '#{0:X2}{1:X2}{2:X2}' -f (& $m $ca.R $cb.R), (& $m $ca.G $cb.G), (& $m $ca.B $cb.B)
}
$tint = if ($script:Dark) {
    @{ Accent = (Get-Mix $script:AccentColour '#FFFFFF' 0.55); Select = (Get-Mix $script:AccentColour '#121418' 0.45); Hover = (Get-Mix $script:AccentColour '#121418' 0.22); Band = (Get-Mix $script:AccentColour '#121418' 0.16) }
} else {
    @{ Accent = $script:AccentColour; Select = (Get-Mix $script:AccentColour '#FFFFFF' 0.16); Hover = (Get-Mix $script:AccentColour '#FFFFFF' 0.07); Band = (Get-Mix $script:AccentColour '#FFFFFF' 0.12) }
}
$script:Palette = if ($script:Dark) {
    @{ Page = '#121418'; Card = '#1A1D23'; Line = '#2C313A'; ScrollThumb = '#2C313A'; Ink = '#E6E9EF'; Soft = '#9AA2B1'; AccentInk = '#FFFFFF'
       Field = '#101216'; Good = '#4CC38A'; Warn = '#E8A93E'; Bad = '#F07178'; Gold = '#F2B33D' }
} else {
    @{ Page = '#F4F5F8'; Card = '#FFFFFF'; Line = '#D9DCE4'; ScrollThumb = '#858B97'; Ink = '#1B1F27'; Soft = '#5A6170'; AccentInk = '#FFFFFF'
       Field = '#FFFFFF'; Good = '#1E8A57'; Warn = '#9A5B00'; Bad = '#B3261E'; Gold = '#B7791F' }
}
foreach ($k in $tint.Keys) { $script:Palette[$k] = $tint[$k] }
$script:BrushConv = New-Object Windows.Media.BrushConverter
function Get-Brush([string]$Key) { return $script:BrushConv.ConvertFromString($script:Palette[$Key]) }

function Set-TitleBar([Windows.Window]$Window) {
    <# A dark title bar in the dark look (Windows 10 20H1 and later; older Windows ignores it). #>
    if (-not $script:Dark) { return }
    try {
        if (-not ('DisDwm' -as [type])) { Add-Type -Namespace '' -Name 'DisDwm' -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(System.IntPtr h, int a, ref int v, int s);' }
        $h = (New-Object Windows.Interop.WindowInteropHelper $Window).EnsureHandle()
        $on = 1; [void][DisDwm]::DwmSetWindowAttribute($h, 20, [ref]$on, 4)
    } catch { Write-Verbose 'no dark title bar' }
}

function Expand-Xaml([string]$Xaml) {
    <# Puts the look's colours into a window's XAML ({Page}, {Ink} ...) and the shared styles in place of STYLES. #>
    $Xaml = $Xaml.Replace('STYLES', $script:Styles)
    foreach ($k in $script:Palette.Keys) { $Xaml = $Xaml.Replace("{$k}", $script:Palette[$k]) }
    return $Xaml
}

function New-XamlWindow {
    param([Parameter(Mandatory)][string]$Xaml, [Windows.Window]$Owner)
    $w = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader ([xml](Expand-Xaml $Xaml))))
    if ($Owner) { $w.Owner = $Owner; $w.Icon = $Owner.Icon }
    elseif ($script:AppIcon) { $w.Icon = $script:AppIcon }
    $w.Add_SourceInitialized({ Set-TitleBar $this })
    return $w
}
$script:AppIcon = Get-AssetImage 'Drive-Icons-Setter.ico'

# The little x inside a type-in box empties it (any TextBox using the ClearBox style).
[Windows.EventManager]::RegisterClassHandler([Windows.Controls.TextBox], [Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler]{
        param($s, $e)
        if ($e.OriginalSource -is [Windows.Controls.Button] -and $e.OriginalSource.Name -eq 'ClearX') { $s.Clear(); [void]$s.Focus(); $e.Handled = $true }
    })

# Shared styles: rounded buttons (normal and accent), slim scroll bars, text boxes (ClearBox has
# its own clear button), tick boxes, round choice buttons, drop-down lists, list rows, menus and the calendar.
$script:Styles = @'
    <Style TargetType="Button">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="Padding" Value="14,6"/><Setter Property="Margin" Value="0,0,8,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Background" Value="{Select}"/><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Accent" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="{Accent}"/><Setter Property="Foreground" Value="{AccentInk}"/><Setter Property="BorderBrush" Value="{Accent}"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderThickness="0" CornerRadius="6" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Opacity" Value="0.88"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Opacity" Value="0.7"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.45"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Small" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Padding" Value="9,4"/><Setter Property="Margin" Value="0,0,6,0"/><Setter Property="FontSize" Value="13"/>
    </Style>
    <Style x:Key="Icon" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Padding" Value="8,5"/><Setter Property="Margin" Value="0,0,4,0"/><Setter Property="FontFamily" Value="Segoe MDL2 Assets"/><Setter Property="FontSize" Value="13"/>
    </Style>
    <Style x:Key="BuThumb" TargetType="Thumb">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Thumb">
        <Border x:Name="T" CornerRadius="4" Background="{ScrollThumb}"/>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="T" Property="Background" Value="{Soft}"/></Trigger>
          <Trigger Property="IsDragging" Value="True"><Setter TargetName="T" Property="Background" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="BuPage" TargetType="RepeatButton">
      <Setter Property="Focusable" Value="False"/><Setter Property="IsTabStop" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ScrollBar">
      <Setter Property="Background" Value="Transparent"/>
      <Style.Triggers>
        <Trigger Property="Orientation" Value="Vertical">
          <Setter Property="Width" Value="12"/><Setter Property="MinWidth" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" IsDirectionReversed="True" Width="6" HorizontalAlignment="Center" Margin="0,3">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageUpCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource BuThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageDownCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Width" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
        <Trigger Property="Orientation" Value="Horizontal">
          <Setter Property="Height" Value="12"/><Setter Property="MinHeight" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" Height="6" VerticalAlignment="Center" Margin="3,0">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageLeftCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource BuThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageRightCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Height" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
      </Style.Triggers>
    </Style>
    <Style TargetType="TextBox">
      <Setter Property="Background" Value="{Field}"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="CaretBrush" Value="{Ink}"/><Setter Property="Padding" Value="8,0"/><Setter Property="VerticalContentAlignment" Value="Center"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6">
          <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Margin" Value="0,8,0,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox">
        <StackPanel Orientation="Horizontal" Background="Transparent">
          <Border x:Name="Box" Width="18" Height="18" CornerRadius="4" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" VerticalAlignment="Center">
            <TextBlock x:Name="Tick" Text="&#xE73E;" FontFamily="Segoe MDL2 Assets" FontSize="11" Foreground="{AccentInk}" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
          </Border>
          <ContentPresenter Margin="10,0,0,0" VerticalAlignment="Center"/>
        </StackPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Box" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Box" Property="Background" Value="{Accent}"/><Setter TargetName="Box" Property="BorderBrush" Value="{Accent}"/>
            <Setter TargetName="Tick" Property="Visibility" Value="Visible"/>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="ComboToggle" TargetType="ToggleButton">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ToggleButton">
        <Border x:Name="B" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6">
          <TextBlock Text="&#xE70D;" FontFamily="Segoe MDL2 Assets" FontSize="10" Foreground="{Soft}" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,12,0"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ComboBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Height" Value="32"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Margin" Value="0,4,0,0"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBox">
        <Grid>
          <ToggleButton Style="{StaticResource ComboToggle}" Focusable="False" ClickMode="Press"
                        IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}"/>
          <ContentPresenter Content="{TemplateBinding SelectionBoxItem}" Margin="10,0,32,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
          <Popup IsOpen="{TemplateBinding IsDropDownOpen}" Placement="Bottom" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade">
            <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4" Margin="0,4,0,0"
                    MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}">
              <ScrollViewer MaxHeight="360" VerticalScrollBarVisibility="Auto"><ItemsPresenter/></ScrollViewer>
            </Border>
          </Popup>
        </Grid>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ComboBoxItem">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,7" CornerRadius="4"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ListBoxItem">
      <Setter Property="Padding" Value="0"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/><Setter Property="Foreground" Value="{Ink}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,7" CornerRadius="6" Margin="0,0,0,2"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ContextMenu">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ContextMenu">
        <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4"><StackPanel IsItemsHost="True"/></Border>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="MenuItem">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="MenuItem">
        <Border x:Name="B" Background="Transparent" Padding="12,7" CornerRadius="4"><ContentPresenter ContentSource="Header"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Head" TargetType="TextBlock">
      <Setter Property="FontSize" Value="15"/><Setter Property="FontWeight" Value="SemiBold"/>
    </Style>
    <Style x:Key="Label" TargetType="TextBlock">
      <Setter Property="Foreground" Value="{Soft}"/><Setter Property="Margin" Value="0,10,0,4"/>
    </Style>
    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="CornerRadius" Value="8"/>
    </Style>
    <!-- The date calendar, in the app's own look (Windows' one stays light in the dark look) -->
    <Style x:Key="CalNav" TargetType="Button">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Focusable" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="Transparent" CornerRadius="4" Padding="8,5"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.4"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="CalDay" TargetType="CalendarDayButton">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CalendarDayButton">
        <Border x:Name="B" Background="Transparent" BorderBrush="Transparent" BorderThickness="1" CornerRadius="4" Margin="1" MinWidth="32" MinHeight="30">
          <TextBlock x:Name="T" Text="{TemplateBinding Content}" Foreground="{Ink}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsInactive" Value="True"><Setter TargetName="T" Property="Foreground" Value="{Soft}"/><Setter TargetName="T" Property="Opacity" Value="0.55"/></Trigger>
          <Trigger Property="IsToday" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Accent}"/><Setter TargetName="T" Property="Foreground" Value="{AccentInk}"/><Setter TargetName="T" Property="Opacity" Value="1"/></Trigger>
          <Trigger Property="IsBlackedOut" Value="True"><Setter TargetName="T" Property="Opacity" Value="0.3"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="CalMonth" TargetType="CalendarButton">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CalendarButton">
        <Border x:Name="B" Background="Transparent" CornerRadius="4" Margin="2" MinWidth="54" MinHeight="44">
          <TextBlock x:Name="T" Text="{TemplateBinding Content}" Foreground="{Ink}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsInactive" Value="True"><Setter TargetName="T" Property="Foreground" Value="{Soft}"/></Trigger>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="HasSelectedDays" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="CalItem" TargetType="CalendarItem">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CalendarItem">
        <ControlTemplate.Resources>
          <DataTemplate x:Key="{x:Static CalendarItem.DayTitleTemplateResourceKey}">
            <TextBlock Text="{Binding}" Foreground="{Soft}" FontSize="12" HorizontalAlignment="Center" Margin="0,4,0,4"/>
          </DataTemplate>
        </ControlTemplate.Resources>
        <Grid x:Name="PART_Root">
          <StackPanel>
            <DockPanel Margin="0,0,0,4">
              <Button x:Name="PART_PreviousButton" DockPanel.Dock="Left" Style="{StaticResource CalNav}" Content="&#xE76B;" FontFamily="Segoe MDL2 Assets" FontSize="11"/>
              <Button x:Name="PART_NextButton" DockPanel.Dock="Right" Style="{StaticResource CalNav}" Content="&#xE76C;" FontFamily="Segoe MDL2 Assets" FontSize="11"/>
              <Button x:Name="PART_HeaderButton" Style="{StaticResource CalNav}" FontWeight="SemiBold"/>
            </DockPanel>
            <Grid>
            <Grid x:Name="PART_MonthView" Visibility="Visible">
              <Grid.RowDefinitions><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/></Grid.RowDefinitions>
              <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/></Grid.ColumnDefinitions>
            </Grid>
            <Grid x:Name="PART_YearView" Visibility="Hidden">
              <Grid.RowDefinitions><RowDefinition/><RowDefinition/><RowDefinition/></Grid.RowDefinitions>
              <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/></Grid.ColumnDefinitions>
            </Grid>
            </Grid>
          </StackPanel>
          <Rectangle x:Name="PART_DisabledVisual" Visibility="Collapsed"/>
        </Grid>
        <ControlTemplate.Triggers>
          <DataTrigger Binding="{Binding DisplayMode, RelativeSource={RelativeSource FindAncestor, AncestorType={x:Type Calendar}}}" Value="Year">
            <Setter TargetName="PART_MonthView" Property="Visibility" Value="Collapsed"/><Setter TargetName="PART_YearView" Property="Visibility" Value="Visible"/>
          </DataTrigger>
          <DataTrigger Binding="{Binding DisplayMode, RelativeSource={RelativeSource FindAncestor, AncestorType={x:Type Calendar}}}" Value="Decade">
            <Setter TargetName="PART_MonthView" Property="Visibility" Value="Collapsed"/><Setter TargetName="PART_YearView" Property="Visibility" Value="Visible"/>
          </DataTrigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="Calendar">
      <Setter Property="CalendarItemStyle" Value="{StaticResource CalItem}"/>
      <Setter Property="CalendarDayButtonStyle" Value="{StaticResource CalDay}"/>
      <Setter Property="CalendarButtonStyle" Value="{StaticResource CalMonth}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Calendar">
        <StackPanel x:Name="PART_Root" Margin="4"><CalendarItem x:Name="PART_CalendarItem" Style="{TemplateBinding CalendarItemStyle}"/></StackPanel>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="ClearBox" TargetType="TextBox" BasedOn="{StaticResource {x:Type TextBox}}">
      <Setter Property="Height" Value="32"/><Setter Property="Padding" Value="8,0,30,0"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6">
          <Grid>
            <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/>
            <Button x:Name="ClearX" Content="&#xE711;" FontFamily="Segoe MDL2 Assets" FontSize="10" Foreground="{Soft}" HorizontalAlignment="Right" VerticalAlignment="Top"
                    Margin="0,4,4,0" Width="22" Height="22" Padding="0" Cursor="Hand" ToolTip="Clear" Focusable="False">
              <Button.Template><ControlTemplate TargetType="Button">
                <Border x:Name="C" Background="Transparent" CornerRadius="4"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
                <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="C" Property="Background" Value="{Hover}"/></Trigger></ControlTemplate.Triggers>
              </ControlTemplate></Button.Template>
            </Button>
          </Grid>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="Text" Value=""><Setter TargetName="ClearX" Property="Visibility" Value="Collapsed"/></Trigger>
          <Trigger Property="IsReadOnly" Value="True"><Setter TargetName="ClearX" Property="Visibility" Value="Collapsed"/></Trigger>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/><Setter TargetName="ClearX" Property="Visibility" Value="Collapsed"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="RadioButton">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Margin" Value="0,8,0,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">
        <StackPanel Orientation="Horizontal" Background="Transparent">
          <Border x:Name="Ring" Width="18" Height="18" CornerRadius="9" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" VerticalAlignment="Center">
            <Ellipse x:Name="Dot" Width="8" Height="8" Fill="{AccentInk}" Visibility="Collapsed"/>
          </Border>
          <ContentPresenter Margin="10,0,0,0" VerticalAlignment="Center"/>
        </StackPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Ring" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Ring" Property="Background" Value="{Accent}"/><Setter TargetName="Ring" Property="BorderBrush" Value="{Accent}"/>
            <Setter TargetName="Dot" Property="Visibility" Value="Visible"/>
          </Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Section" TargetType="TextBlock">
      <Setter Property="FontSize" Value="13"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Foreground" Value="{Accent}"/><Setter Property="Margin" Value="0,18,0,6"/>
    </Style>
    <Style x:Key="MiniList" TargetType="ListBox">
      <Setter Property="BorderThickness" Value="1"/><Setter Property="BorderBrush" Value="{Line}"/><Setter Property="Background" Value="{Field}"/><Setter Property="Padding" Value="3"/>
      <Setter Property="ScrollViewer.HorizontalScrollBarVisibility" Value="Disabled"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBox">
        <Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="6" Padding="{TemplateBinding Padding}">
          <ScrollViewer Focusable="False" VerticalScrollBarVisibility="Auto"><ItemsPresenter/></ScrollViewer>
        </Border>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
'@

#region MESSAGES
# ---------------------------------------------------------------------------
#  Messages and questions in the app's own look (not Windows' grey MessageBox)
# ---------------------------------------------------------------------------
$script:MessageXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="Height" Width="500" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,18,22,16">
    <TextBlock x:Name="MsgText" TextWrapping="Wrap" LineHeight="21"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,0,0">
      <Button x:Name="MsgYes" Style="{StaticResource Accent}" MinWidth="84" IsDefault="True"/>
      <Button x:Name="MsgNo" MinWidth="84" Margin="0" IsCancel="True"/>
    </StackPanel>
  </StackPanel>
</Window>
'@

function Show-AppMessage {
    <# A message, or a question (with -NoText: $true for the first button). #>
    param([Parameter(Mandatory)][string]$Text, [string]$Title = $script:AppName, [string]$YesText = 'OK', [string]$NoText,
          [Windows.Window]$Owner = $script:Window)
    $w = New-XamlWindow $script:MessageXaml $Owner
    if (-not $Owner) { $w.WindowStartupLocation = 'CenterScreen' }
    $w.Title = $Title
    $w.FindName('MsgText').Text = $Text
    $yes = $w.FindName('MsgYes'); $no = $w.FindName('MsgNo')
    $yes.Content = $YesText
    if ($NoText) { $no.Content = $NoText } else { $no.Visibility = 'Collapsed'; $yes.Margin = '0'; $yes.IsCancel = $true }
    $script:MsgAnswer = $false
    $yes.Add_Click({ $script:MsgAnswer = $true; [Windows.Window]::GetWindow($this).Close() })
    $no.Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
    return $script:MsgAnswer
}
#endregion MESSAGES

#region ABOUT-BOX
# ---------------------------------------------------------------------------
#  About box (house style): logo, name, version, the one-line description,
#  the copyright and MIT licence, the repo link and where settings live.
# ---------------------------------------------------------------------------
$script:AboutXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="WidthAndHeight" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="13" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22" MaxWidth="440">
    <StackPanel Orientation="Horizontal">
      <Image x:Name="AboutLogo" Width="64" Height="64" Margin="0,0,16,0" RenderOptions.BitmapScalingMode="HighQuality"/>
      <StackPanel VerticalAlignment="Center">
        <TextBlock x:Name="AboutName" FontSize="20" FontWeight="SemiBold" TextWrapping="Wrap"/>
        <TextBlock x:Name="AboutVersion" Foreground="{Soft}"/>
      </StackPanel>
    </StackPanel>
    <TextBlock x:Name="AboutDescription" TextWrapping="Wrap" Margin="0,14,0,0"/>
    <TextBlock x:Name="AboutData" TextWrapping="Wrap" Margin="0,10,0,0" Foreground="{Soft}"/>
    <TextBlock Margin="0,10,0,0"><Hyperlink x:Name="AboutRepo" Foreground="{Accent}"><Run x:Name="AboutRepoText"/></Hyperlink></TextBlock>
    <TextBlock x:Name="AboutCopyright" Margin="0,4,0,0" Foreground="{Soft}"/>
    <Button x:Name="AboutClose" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,16,0,0" IsDefault="True" IsCancel="True"/>
  </StackPanel>
</Window>
'@

function Show-About {
    param([Windows.Window]$Owner)
    $w = New-XamlWindow $script:AboutXaml $Owner
    $w.Title = "About $script:AppName"
    $w.FindName('AboutLogo').Source       = Get-AssetImage 'Drive-Icons-Setter.png'
    $w.FindName('AboutName').Text         = $script:AppName
    $w.FindName('AboutVersion').Text      = "Version $script:AppVersion"
    $w.FindName('AboutDescription').Text  = $script:Description
    $w.FindName('AboutData').Text         = "Settings, icons and log: $script:DataDir"
    $w.FindName('AboutRepoText').Text     = $script:RepoUrl
    $w.FindName('AboutRepo').NavigateUri  = [Uri]$script:RepoUrl
    $w.FindName('AboutRepo').Add_RequestNavigate({ param($s, $e) Start-Process $e.Uri.AbsoluteUri; $e.Handled = $true })
    $w.FindName('AboutCopyright').Text    = "$script:Copyright  ·  MIT licence"
    $w.FindName('AboutClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}
#endregion ABOUT-BOX


# ---------------------------------------------------------------------------
#  Help
# ---------------------------------------------------------------------------
$script:HelpText = @'
=== Getting started
## What it does
Drive Icons Setter puts your own icon on any drive in File Explorer (This PC, the side panel and Open/Save boxes), and can give it a name of your own too. Pick a drive on the left, then choose its new icon on the right.
## Choosing an icon
- Choose a picture or icon file takes a picture (PNG, JPG, BMP, GIF or TIFF) or an .ico file. A picture is made into a proper icon for you: it's fitted into a square without being stretched, see-through parts stay see-through, and it's saved in every size Windows uses, so it looks sharp from the small side-panel icon up to Extra large icons. PNG pictures with a see-through background look best.
- Pick a Windows icon shows the icons that come with Windows (drives, discs, folders, devices and lots more). You can also open a program (.exe) or icon library (.dll or .icl) of your own there and pick one of its icons.
- At the top of that window, Drives and devices, Windows icons and More Windows icons show Windows' own sets of icons, and Open another file... opens a program or icon library of your own. Click an icon and press Use this icon (or double-click it).
The icon you choose is copied into the app's own icons folder, so it keeps working if you move or delete the picture you chose. Windows' own icons are used straight from Windows. Icons you set up before (by hand or with another program) are shown with where they come from, and are left where they are.
## Putting it back
Use Windows' own icon takes your icon off that drive. The drive looks as it did before.

=== Names and drives
## Name in File Explorer
Type a name and press Save name to change the name File Explorer shows for the drive, for example Photos instead of New Volume. This only changes what you see: the drive's own name (its label) isn't changed, so other PCs still see the old one. Clear the box and press Save name to go back to the drive's own name.
## Drives that aren't plugged in
Icons go with the drive letter, not the drive. So a USB drive that's E: today gets E:'s icon, and a different USB drive given E: tomorrow gets the same icon.
- To set up a letter for a drive that isn't plugged in now, choose the letter under the list and press Add letter.
- Letters you've set up that have no drive right now show as Not plugged in.
- Look again (F5) looks for drives again, for example after you plug one in.
## File Explorer not showing it yet?
The app tells File Explorer about each change straight away, and new File Explorer windows usually show it at once. If an old icon sticks, press Restart Explorer at the top: it closes and reopens File Explorer and the taskbar (your files and programs aren't touched, but open File Explorer windows close).

=== More
## Everyone on this PC, or just me
At the bottom, Icons are for chooses where your icons and names are kept:
- Everyone on this PC is the usual Windows way (the one Microsoft describes), so it works for every account on the PC, and it's where icons set by other programs or by hand usually are. Windows asks for admin each time you change something here. Its icons are kept in C:\ProgramData\Drive Icons Setter\Icons, where every account can read them.
- Just me needs no admin and only changes what you see. Its icons are kept in your own settings folder.
If a letter has an icon in both places, the app tells you under the drive, and Windows may show either one, so it's best to use just one place for each drive.
## Look
Light, Dark or the same as Windows, at the bottom right. The new look is used the next time the app starts.
## Where your settings are kept
On this PC in %APPDATA%\Drive Icons Setter: settings.json (the look and who icons are for), the Icons folder with your Just me icons, and a log. About shows the full path. Everyone on this PC icons are in C:\ProgramData\Drive Icons Setter\Icons.
Windows reads the settings from HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\DriveIcons (everyone) or HKEY_CURRENT_USER\Software\Classes\Applications\Explorer.exe\Drives (just me). Nothing is sent anywhere.
'@

function Show-Help {
    <# Help, one page per topic (buttons along the top). -Topic opens a page, such as More. #>
    param([string]$Topic = 'Getting started', $Owner = $script:Window)
    $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1100" Height="880" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14.5" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="24,18,24,16">
    <WrapPanel x:Name="HelpTabs" DockPanel.Dock="Top" Margin="0,0,0,14"/>
    <Button x:Name="HelpClose" DockPanel.Dock="Bottom" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,14,0,0" IsCancel="True" IsDefault="True"/>
    <Border BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="0,10,0,0">
      <ScrollViewer x:Name="HelpScroll" VerticalScrollBarVisibility="Auto"><StackPanel x:Name="HelpHost" Margin="0,0,14,0" MaxWidth="880" HorizontalAlignment="Left"/></ScrollViewer>
    </Border>
  </DockPanel>
</Window>
'@
    $w = New-XamlWindow $x $Owner
    $w.Title = "$script:AppName Help"
    $pages = [ordered]@{}
    $name = ''
    foreach ($line in ($script:HelpText -split "`r?`n")) {
        if ($line -match '^=== (.+)$') { $name = $Matches[1]; $pages[$name] = New-Object System.Collections.Generic.List[string]; continue }
        if ($name) { $pages[$name].Add($line) }
    }
    $state = @{ Window = $w; Pages = $pages; Host = $w.FindName('HelpHost'); Scroll = $w.FindName('HelpScroll'); Tabs = $w.FindName('HelpTabs'); Buttons = @{} }
    $state.Show = {
        param($st, [string]$Page)
        $hostPanel = $st.Host
        $hostPanel.Children.Clear()
        foreach ($k in $st.Buttons.Keys) {
            $b = $st.Buttons[$k]
            if ($k -eq $Page) { $b.Style = $st.Window.FindResource('Accent') } else { $b.ClearValue([Windows.FrameworkElement]::StyleProperty) }
        }
        $title = New-Object Windows.Controls.TextBlock
        $title.Text = $Page; $title.FontSize = 22; $title.FontWeight = 'SemiBold'; $title.Margin = '0,0,0,4'
        [void]$hostPanel.Children.Add($title)
        foreach ($line in $st.Pages[$Page]) {
            if (-not $line.Trim()) { continue }
            $tb = New-Object Windows.Controls.TextBlock
            $tb.TextWrapping = 'Wrap'; $tb.LineHeight = 22
            if ($line -match '^## (.+)$') {
                $tb.Text = $Matches[1]; $tb.FontWeight = 'SemiBold'; $tb.FontSize = 16; $tb.Foreground = Get-Brush 'Accent'; $tb.Margin = '0,16,0,6'
                [void]$hostPanel.Children.Add($tb); continue
            }
            $mark = ''
            if ($line -match '^(\d+)\. (.+)$') { $mark = "$($Matches[1])."; $line = $Matches[2] }
            elseif ($line -match '^- (.+)$') { $mark = [string][char]0x2022; $line = $Matches[1] }
            if ($mark) {
                $row = New-Object Windows.Controls.DockPanel
                $row.Margin = '6,2,0,4'
                $m = New-Object Windows.Controls.TextBlock
                $m.Text = $mark; $m.Width = 26; $m.Foreground = Get-Brush 'Accent'; $m.FontWeight = 'SemiBold'; $m.LineHeight = 22
                [Windows.Controls.DockPanel]::SetDock($m, 'Left')
                $tb.Text = $line
                [void]$row.Children.Add($m); [void]$row.Children.Add($tb)
                [void]$hostPanel.Children.Add($row); continue
            }
            $tb.Text = $line; $tb.Margin = '0,0,0,6'
            [void]$hostPanel.Children.Add($tb)
        }
        $st.Scroll.ScrollToTop()
    }
    foreach ($p in $pages.Keys) {
        $b = New-Object Windows.Controls.Button
        $b.Content = $p; $b.Margin = '0,0,8,8'; $b.MinWidth = 90; $b.Tag = @{ St = $state; Page = $p }
        $b.Add_Click({ & $this.Tag.St.Show $this.Tag.St $this.Tag.Page })
        $state.Buttons[$p] = $b
        [void]$state.Tabs.Children.Add($b)
    }
    if (-not $pages.Contains($Topic)) { $Topic = @($pages.Keys)[0] }
    & $state.Show $state $Topic
    $w.FindName('HelpClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}

#region NATIVE
# ---------------------------------------------------------------------------
#  Windows calls: icons out of .exe/.dll files, the icon Explorer shows for a
#  drive, and telling Explorer that icons have changed.
# ---------------------------------------------------------------------------
if (-not ('DriveIcons.Native' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace DriveIcons {
public static class Native {
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)] static extern uint ExtractIconEx(string file, int index, IntPtr[] large, IntPtr[] small, uint n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern uint PrivateExtractIcons(string file, int index, int cx, int cy, IntPtr[] icons, int[] ids, uint n, uint flags);
    [DllImport("user32.dll")] public static extern bool DestroyIcon(IntPtr h);
    [DllImport("shell32.dll")] static extern void SHChangeNotify(int ev, uint flags, IntPtr a, IntPtr b);
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct SHFILEINFO { public IntPtr hIcon; public int iIcon; public uint attr;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string name;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 80)] public string type; }
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)] static extern IntPtr SHGetFileInfo(string path, uint attr, ref SHFILEINFO info, uint size, uint flags);
    [DllImport("shell32.dll", EntryPoint = "#727")] static extern int SHGetImageList(int list, ref Guid riid, out IntPtr ppv);
    [DllImport("comctl32.dll")] static extern IntPtr ImageList_GetIcon(IntPtr himl, int i, int flags);

    public static int IconCount(string file) { return (int)ExtractIconEx(file, -1, null, null, 0); }
    public static IntPtr GetIcon(string file, int index, int size) {
        if (index < 0) {   // a resource ID, not a position: only the standard large size can be had
            IntPtr[] l = new IntPtr[1];
            return ExtractIconEx(file, index, l, null, 1) >= 1 ? l[0] : IntPtr.Zero;
        }
        IntPtr[] h = new IntPtr[1]; int[] ids = new int[1];
        uint n = PrivateExtractIcons(file, index, size, size, h, ids, 1, 0);
        return (n == 1) ? h[0] : IntPtr.Zero;
    }
    public static IntPtr ShellIcon(string path, bool jumbo) {
        SHFILEINFO i = new SHFILEINFO();
        IntPtr r = SHGetFileInfo(path, 0, ref i, (uint)Marshal.SizeOf(i), 0x4000);   // SHGFI_SYSICONINDEX
        if (r == IntPtr.Zero) return IntPtr.Zero;
        Guid iid = new Guid("46EB5926-582E-4017-9FDF-E8998DAA0950"); IntPtr list;
        if (SHGetImageList(jumbo ? 4 : 2, ref iid, out list) != 0 || list == IntPtr.Zero) return IntPtr.Zero;   // 256 or 48 pixels
        return ImageList_GetIcon(list, i.iIcon, 0x1);
    }
    public static void TellExplorer() { SHChangeNotify(0x08000000, 0x1000, IntPtr.Zero, IntPtr.Zero); }   // SHCNE_ASSOCCHANGED, flushed
}
}
'@
}

function ConvertFrom-HIcon([IntPtr]$Handle) {
    <# A frozen WPF image from an icon handle (the handle is freed). #>
    if ($Handle -eq [IntPtr]::Zero) { return $null }
    try {
        $b = [Windows.Interop.Imaging]::CreateBitmapSourceFromHIcon($Handle, [Windows.Int32Rect]::Empty, [Windows.Media.Imaging.BitmapSizeOptions]::FromEmptyOptions())
        $b.Freeze(); return $b
    } catch { return $null <# not an icon Windows can draw #> } finally { [void][DriveIcons.Native]::DestroyIcon($Handle) }
}
#endregion NATIVE

#region ICONS
# ---------------------------------------------------------------------------
#  Icon files: reading an icon setting ("file" or "file,index"), showing it,
#  and making a proper multi-size .ico from a picture or a program's icon.
# ---------------------------------------------------------------------------
$script:IconDir = Join-Path $script:DataDir 'Icons'
$script:IconSizes = 16, 20, 24, 32, 40, 48, 64, 96, 128, 256
$script:PictureTypes = '.png', '.jpg', '.jpeg', '.bmp', '.gif', '.tif', '.tiff'
$script:LibraryTypes = '.exe', '.dll', '.icl', '.mun'

function Split-IconSpec([string]$Spec) {
    <# "C:\x.dll,12" or "C:\x.ico" (quotes and %SystemRoot% allowed) -> File and Index (-1 = a whole .ico file). #>
    $s = $Spec.Trim()
    $file = $s; $index = -1
    if ($s -match '^(.*?),\s*(-?\d+)$') { $file = $Matches[1]; $index = [int]$Matches[2] }
    $file = [Environment]::ExpandEnvironmentVariables($file.Trim().Trim('"'))
    if ($index -eq -1 -and $script:LibraryTypes -contains [IO.Path]::GetExtension($file).ToLowerInvariant()) { $index = 0 }
    return [pscustomobject]@{ File = $file; Index = $index }
}

function Get-IconFileImage([string]$Path, [int]$Size) {
    <# The frame of an .ico (or the picture) nearest to Size, biggest when none is big enough. #>
    try {
        $dec = [Windows.Media.Imaging.BitmapDecoder]::Create((New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($Path))), 'PreservePixelFormat', 'OnLoad')
        $frames = @($dec.Frames | Sort-Object PixelWidth)
        $pick = @($frames | Where-Object { $_.PixelWidth -ge $Size }) | Select-Object -First 1
        if (-not $pick) { $pick = $frames[-1] }
        $pick.Freeze(); return $pick
    } catch { return $null }   # not an icon file that can be read: no preview
}

function Get-SpecImage([string]$Spec, [int]$Size = 96) {
    <# What an icon setting looks like, or $null if its file is missing. #>
    if (-not $Spec) { return $null }
    $p = Split-IconSpec $Spec
    if (-not (Test-Path -LiteralPath $p.File -PathType Leaf)) { return $null }
    if ($p.Index -lt 0 -and $script:LibraryTypes -notcontains [IO.Path]::GetExtension($p.File).ToLowerInvariant()) { return Get-IconFileImage $p.File $Size }
    return ConvertFrom-HIcon ([DriveIcons.Native]::GetIcon($p.File, $p.Index, $Size))
}

function Get-ShellDriveImage([string]$Letter, [bool]$Big) {
    <# The icon File Explorer shows for the drive now (Windows' own one when none is set). #>
    try { return ConvertFrom-HIcon ([DriveIcons.Native]::ShellIcon("$($Letter):\", $Big)) } catch { return $null }   # no icon from File Explorer: none shown
}

function ConvertTo-PngBytes([Windows.Media.Imaging.BitmapSource]$Image) {
    $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($Image))
    $ms = New-Object IO.MemoryStream; $enc.Save($ms)
    return , $ms.ToArray()
}

function Get-FittedImage([Windows.Media.Imaging.BitmapSource]$Source, [int]$Size) {
    <# The picture fitted into a Size x Size square (not stretched; the rest stays see-through). #>
    $scale = [Math]::Min($Size / [double]$Source.PixelWidth, $Size / [double]$Source.PixelHeight)
    $w = $Source.PixelWidth * $scale; $h = $Source.PixelHeight * $scale
    $dv = New-Object Windows.Media.DrawingVisual
    [Windows.Media.RenderOptions]::SetBitmapScalingMode($dv, 'HighQuality')
    $dc = $dv.RenderOpen()
    $dc.DrawImage($Source, (New-Object Windows.Rect (($Size - $w) / 2), (($Size - $h) / 2), $w, $h))
    $dc.Close()
    $rtb = New-Object Windows.Media.Imaging.RenderTargetBitmap $Size, $Size, 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($dv); $rtb.Freeze()
    return $rtb
}

function Write-IconFile([string]$Path, [int[]]$Sizes, [object[]]$Pngs) {
    <# An .ico holding one PNG image for each size (Windows Vista and later read these). #>
    $out = New-Object IO.MemoryStream
    $bw = New-Object IO.BinaryWriter $out
    $bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]$Sizes.Count)
    $offset = 6 + 16 * $Sizes.Count
    for ($i = 0; $i -lt $Sizes.Count; $i++) {
        $s = $Sizes[$i]; $len = $Pngs[$i].Length
        $bw.Write([byte]($s % 256)); $bw.Write([byte]($s % 256)); $bw.Write([byte]0); $bw.Write([byte]0)
        $bw.Write([uint16]1); $bw.Write([uint16]32); $bw.Write([uint32]$len); $bw.Write([uint32]$offset)
        $offset += $len
    }
    foreach ($p in $Pngs) { $bw.Write([byte[]]$p) }
    $bw.Flush()
    [IO.File]::WriteAllBytes($Path, $out.ToArray())
}

function New-IconFromPicture([string]$Picture, [string]$OutFile) {
    $src = Get-IconFileImage $Picture 4096
    if (-not $src) { throw "That picture couldn't be read. Try a PNG or JPG." }
    if ($src.PixelWidth -lt 8 -or $src.PixelHeight -lt 8) { throw 'That picture is too small to make an icon from.' }
    $pngs = foreach ($s in $script:IconSizes) { , (ConvertTo-PngBytes (Get-FittedImage $src $s)) }
    Write-IconFile $OutFile $script:IconSizes $pngs
}

function New-IconFromLibrary([string]$File, [int]$Index, [string]$OutFile) {
    <# One icon out of a program or icon library, saved as an .ico in every size the file has. #>
    $sizes = New-Object Collections.Generic.List[int]; $pngs = New-Object Collections.Generic.List[object]
    foreach ($s in $script:IconSizes) {
        $img = ConvertFrom-HIcon ([DriveIcons.Native]::GetIcon($File, $Index, $s))
        if (-not $img) { continue }
        if ($img.PixelWidth -ne $s) { $img = Get-FittedImage $img $s }
        $sizes.Add($s); $pngs.Add((ConvertTo-PngBytes $img))
    }
    if (-not $sizes.Count) { throw "That icon couldn't be read from $([IO.Path]::GetFileName($File))." }
    Write-IconFile $OutFile $sizes.ToArray() $pngs.ToArray()
}

function Test-WindowsFile([string]$File) {
    $win = $env:SystemRoot.TrimEnd('\') + '\'
    return $File.StartsWith($win, [StringComparison]::OrdinalIgnoreCase)
}
#endregion ICONS

#region DRIVES
# ---------------------------------------------------------------------------
#  Drives and their settings, in one of two places Windows reads:
#    Everyone on this PC: HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\DriveIcons\<letter>
#                         (Microsoft's documented way; changes ask for admin once each), icons in %ProgramData%
#    Just me:             HKCU\Software\Classes\Applications\Explorer.exe\Drives\<letter> (no admin), icons in %APPDATA%
#  each with DefaultIcon and DefaultLabel under the letter.
#  Tests: DIS_ALL_ROOT / DIS_ME_ROOT point at made-up keys, DIS_ALL_ICONS at a made-up folder,
#  DIS_NO_ELEVATE=1 does the "everyone" changes without the admin prompt.
# ---------------------------------------------------------------------------
$script:Roots = @{
    All = $(if ($env:DIS_ALL_ROOT) { $env:DIS_ALL_ROOT } else { 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\DriveIcons' })
    Me  = $(if ($env:DIS_ME_ROOT) { $env:DIS_ME_ROOT } else { 'HKCU:\Software\Classes\Applications\Explorer.exe\Drives' })
}
$script:IconDirs = @{
    All = $(if ($env:DIS_ALL_ICONS) { $env:DIS_ALL_ICONS } else { Join-Path $env:ProgramData "$script:AppName\Icons" })
    Me  = $script:IconDir
}
$script:ExtraLetters = New-Object Collections.Generic.List[string]
function Get-Scope { if ($script:Settings.Scope -eq 'Me') { return 'Me' } return 'All' }
function Get-OtherScope { if ((Get-Scope) -eq 'Me') { return 'All' } return 'Me' }
function Get-Root([string]$Scope = (Get-Scope)) { return $script:Roots[$Scope] }

function Get-RegDefault([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return '' }
    $v = (Get-Item -LiteralPath $Path).GetValue('')
    if ($null -eq $v) { return '' }
    return [string]$v
}

function Get-SetLetter([string]$Scope = (Get-Scope)) {
    <# Letters that have an icon or name set in this place. #>
    $root = Get-Root $Scope
    if (-not (Test-Path -LiteralPath $root)) { return @() }
    return @(Get-ChildItem -LiteralPath $root -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match '^[A-Za-z]$' } | ForEach-Object { $_.PSChildName.ToUpperInvariant() })
}

function New-IconPath([string]$Letter) {
    <# Where a new icon is made first (in this user's folder); a new file name each time, because Explorer
       remembers icons by file name, so reusing one could keep showing the old icon. #>
    if (-not (Test-Path -LiteralPath $script:IconDir)) { New-Item -ItemType Directory -Path $script:IconDir -Force | Out-Null }
    return (Join-Path $script:IconDir ("Drive {0} {1}.ico" -f $Letter, (Get-Date).ToString('yyyyMMdd-HHmmss-fff')))
}

function Test-OwnIcon([string]$File) {
    <# Is this an icon file this app made (so it may delete it)? #>
    foreach ($d in $script:IconDirs.Values) { if ($File.StartsWith($d.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)) { return $true } }
    return $false
}

$script:ChangeScript = @'
param([string]$JobFile)
$ErrorActionPreference = 'Stop'
$ops = Get-Content -LiteralPath $JobFile -Raw -Encoding UTF8 | ConvertFrom-Json
foreach ($o in @($ops)) {
    switch ($o.Op) {
        'Set' {
            if (-not (Test-Path -LiteralPath $o.Path)) { New-Item -Path $o.Path -Force | Out-Null }
            Set-ItemProperty -LiteralPath $o.Path -Name '(default)' -Value $o.Value
        }
        'RemoveKey' { if (Test-Path -LiteralPath $o.Path) { Remove-Item -LiteralPath $o.Path -Recurse -Force } }
        'RemoveIfEmpty' {
            if ((Test-Path -LiteralPath $o.Path) -and -not @(Get-ChildItem -LiteralPath $o.Path).Count -and -not (Get-Item -LiteralPath $o.Path).GetValue('')) { Remove-Item -LiteralPath $o.Path -Force }
        }
        'Copy' {
            $dir = Split-Path -Parent $o.To
            if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
            Copy-Item -LiteralPath $o.From -Destination $o.To -Force
        }
        'Delete' { Remove-Item -LiteralPath $o.Path -Force -ErrorAction SilentlyContinue }
    }
}
Set-Content -LiteralPath ($JobFile + '.done') -Value 'ok'
'@

function Invoke-Change([object[]]$Ops) {
    <# Makes a list of registry and file changes: straight away for "just me", or in one admin
       PowerShell (one Windows admin prompt) for "everyone on this PC". #>
    $job = Join-Path $script:DataDir ('change-{0}.json' -f [guid]::NewGuid().ToString('N'))
    $runner = Join-Path $script:DataDir 'Make-Change.ps1'
    ConvertTo-Json -InputObject @($Ops) -Depth 4 | Set-Content -LiteralPath $job -Encoding UTF8
    Set-Content -LiteralPath $runner -Value $script:ChangeScript -Encoding UTF8
    try {
        $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$runner`"", '-JobFile', "`"$job`"")
        if ((Get-Scope) -eq 'All' -and -not $env:DIS_NO_ELEVATE) {
            try { Start-Process -FilePath $ps -ArgumentList $argList -Verb RunAs -WindowStyle Hidden -Wait }
            catch { throw "Windows didn't give permission (the admin prompt was turned down), so nothing was changed." }
        } else {
            Start-Process -FilePath $ps -ArgumentList $argList -WindowStyle Hidden -Wait
        }
        if (-not (Test-Path -LiteralPath "$job.done")) { throw "The change couldn't be made. Nothing was changed." }
    } finally {
        Remove-Item -LiteralPath $job, "$job.done" -Force -ErrorAction SilentlyContinue
    }
}

function Get-OldIconDelete([string]$Letter, [string]$OldSpec) {
    <# A Delete step for the drive's old icon, if this app made it and no other drive uses it. #>
    if (-not $OldSpec) { return @() }
    $f = (Split-IconSpec $OldSpec).File
    if (-not (Test-OwnIcon $f)) { return @() }
    foreach ($s in 'All', 'Me') {
        foreach ($l in Get-SetLetter $s) {
            if ($s -eq (Get-Scope) -and $l -eq $Letter) { continue }
            if ((Split-IconSpec (Get-RegDefault "$(Get-Root $s)\$l\DefaultIcon")).File -eq $f) { return @() }
        }
    }
    return @(@{ Op = 'Delete'; Path = $f })
}

function Send-ExplorerRefresh {
    if ($env:DIS_NO_NOTIFY) { return }
    try { [DriveIcons.Native]::TellExplorer() } catch { Write-AppLog "Couldn't tell Explorer: $($_.Exception.Message)" }
}

function Set-DriveIcon([string]$Letter, [string]$File, [int]$Index = -1) {
    <# Gives a drive a new icon: a picture or .ico (Index -1), or icon Index of a program or library. #>
    $key = "$(Get-Root)\$Letter\DefaultIcon"
    $old = Get-RegDefault $key
    $ext = [IO.Path]::GetExtension($File).ToLowerInvariant()
    $made = $null
    if ($Index -ge 0 -or $script:LibraryTypes -contains $ext) {
        if ($Index -lt 0) { $Index = 0 }
        if (Test-WindowsFile $File) { $spec = "$File,$Index" }   # Windows' own icons stay where they are
        else { $made = New-IconPath $Letter; New-IconFromLibrary $File $Index $made }
    } elseif ($ext -eq '.ico') {
        if (-not (Get-IconFileImage $File 32)) { throw "That .ico file couldn't be read." }
        $made = New-IconPath $Letter; Copy-Item -LiteralPath $File -Destination $made -Force
    } else {
        $made = New-IconPath $Letter; New-IconFromPicture $File $made
    }
    $ops = @()
    if ($made) {
        if ((Get-Scope) -eq 'All') {
            # Everyone's icons live in ProgramData, where every account can read them.
            $spec = Join-Path $script:IconDirs.All ([IO.Path]::GetFileName($made))
            $ops += @{ Op = 'Copy'; From = $made; To = $spec }
        } else { $spec = $made }
    }
    $ops += @{ Op = 'Set'; Path = $key; Value = $spec }
    $ops += Get-OldIconDelete $Letter $old
    try { Invoke-Change $ops }
    finally { if ($made -and (Get-Scope) -eq 'All') { Remove-Item -LiteralPath $made -Force -ErrorAction SilentlyContinue } }
    Write-AppLog "${Letter}: icon set to $spec ($(Get-Scope))"
    Send-ExplorerRefresh
}

function Clear-DriveIcon([string]$Letter) {
    $key = "$(Get-Root)\$Letter\DefaultIcon"
    $old = Get-RegDefault $key
    $ops = @(@{ Op = 'RemoveKey'; Path = $key }, @{ Op = 'RemoveIfEmpty'; Path = "$(Get-Root)\$Letter" }) + @(Get-OldIconDelete $Letter $old)
    Invoke-Change $ops
    Write-AppLog "${Letter}: icon put back to Windows' own ($(Get-Scope))"
    Send-ExplorerRefresh
}

function Set-DriveName([string]$Letter, [string]$Name) {
    $key = "$(Get-Root)\$Letter\DefaultLabel"
    if ($Name.Trim()) {
        Invoke-Change @(@{ Op = 'Set'; Path = $key; Value = $Name.Trim() })
        Write-AppLog "${Letter}: name set to $($Name.Trim()) ($(Get-Scope))"
    } else {
        Invoke-Change @(@{ Op = 'RemoveKey'; Path = $key }, @{ Op = 'RemoveIfEmpty'; Path = "$(Get-Root)\$Letter" })
        Write-AppLog "${Letter}: name put back to the drive's own ($(Get-Scope))"
    }
    Send-ExplorerRefresh
}

function Format-Size([double]$Bytes) {
    if ($Bytes -ge 1TB) { return '{0:0.#} TB' -f ($Bytes / 1TB) }
    if ($Bytes -ge 1GB) { return '{0:0} GB' -f ($Bytes / 1GB) }
    if ($Bytes -ge 1MB) { return '{0:0} MB' -f ($Bytes / 1MB) }
    return '{0:0} KB' -f ($Bytes / 1KB)
}

function Get-TypeName([string]$Type) {
    switch ($Type) {
        'Fixed' { 'Local disk' } 'Removable' { 'USB or memory card' } 'Network' { 'Network drive' }
        'CDRom' { 'CD/DVD drive' } 'Ram' { 'RAM disk' } 'NotPlugged' { 'Not plugged in' } default { 'Drive' }
    }
}

function Get-DriveList {
    <# Every drive letter in use, plus letters with settings or added by hand. DIS_FAKE_DRIVES swaps in a made-up list. #>
    $found = if ($env:DIS_FAKE_DRIVES) {
        @(Get-Content -LiteralPath $env:DIS_FAKE_DRIVES -Raw -Encoding UTF8 | ConvertFrom-Json)
    } else {
        foreach ($d in [IO.DriveInfo]::GetDrives()) {
            $ready = $false; $label = ''; $total = 0; $free = 0
            try { $ready = $d.IsReady } catch { $ready = $false }   # a drive that can't be asked counts as not ready
            if ($ready) { try { $label = $d.VolumeLabel; $total = [double]$d.TotalSize; $free = [double]$d.AvailableFreeSpace } catch { Write-Verbose "no size for $($d.Name)" } }
            [pscustomobject]@{ Letter = $d.Name.Substring(0, 1).ToUpperInvariant(); Type = [string]$d.DriveType; Ready = $ready; Label = $label; Total = $total; Free = $free }
        }
    }
    $byLetter = [ordered]@{}
    foreach ($f in @($found)) { $byLetter[[string]$f.Letter] = $f }
    foreach ($l in @(Get-SetLetter) + @($script:ExtraLetters)) {
        if (-not $byLetter.Contains($l)) { $byLetter[$l] = [pscustomobject]@{ Letter = $l; Type = 'NotPlugged'; Ready = $false; Label = ''; Total = 0; Free = 0 } }
    }
    $root = Get-Root; $other = Get-Root (Get-OtherScope)
    foreach ($l in @($byLetter.Keys | Sort-Object)) {
        $f = $byLetter[$l]
        $icon = Get-RegDefault "$root\$l\DefaultIcon"
        $name = Get-RegDefault "$root\$l\DefaultLabel"
        $shown = if ($name) { $name } elseif ($f.Label) { $f.Label } else { Get-TypeName $f.Type }
        [pscustomobject]@{
            Letter = $l; Type = [string]$f.Type; Ready = [bool]$f.Ready; Label = [string]$f.Label
            Total = [double]$f.Total; Free = [double]$f.Free
            Icon = $icon; Name = $name; Shown = "$shown ($($l):)"
            Other = [bool](Get-RegDefault "$other\$l\DefaultIcon")
        }
    }
}

#endregion DRIVES

#region PICKER
# ---------------------------------------------------------------------------
#  Pick a Windows icon (or one out of any program or icon library)
# ---------------------------------------------------------------------------
$script:PickerXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="900" Height="700" MinWidth="640" MinHeight="460" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Page}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="20,16,20,16">
    <StackPanel DockPanel.Dock="Top">
      <TextBlock Text="Icons that come with Windows" Style="{StaticResource Head}"/>
      <WrapPanel Margin="0,8,0,0">
        <Button x:Name="PkDrives" Content="Drives and devices" Style="{StaticResource Small}"/>
        <Button x:Name="PkMain" Content="Windows icons" Style="{StaticResource Small}"/>
        <Button x:Name="PkOld" Content="More Windows icons" Style="{StaticResource Small}"/>
        <Button x:Name="PkBrowse" Content="Open another file..." Style="{StaticResource Small}"/>
      </WrapPanel>
      <TextBlock x:Name="PkFile" Foreground="{Soft}" Margin="0,8,0,8" TextTrimming="CharacterEllipsis"/>
    </StackPanel>
    <DockPanel DockPanel.Dock="Bottom" Margin="0,12,0,0">
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
        <Button x:Name="PkUse" Content="Use this icon" Style="{StaticResource Accent}" MinWidth="120" IsDefault="True" IsEnabled="False"/>
        <Button x:Name="PkCancel" Content="Cancel" MinWidth="84" Margin="0" IsCancel="True"/>
      </StackPanel>
      <TextBlock x:Name="PkNote" Foreground="{Soft}" VerticalAlignment="Center" Text="Click an icon, then Use this icon (or double-click it)."/>
    </DockPanel>
    <Border Style="{StaticResource Card}" Padding="6">
      <ListBox x:Name="PkList" Background="Transparent" BorderThickness="0" ScrollViewer.HorizontalScrollBarVisibility="Disabled" ScrollViewer.VerticalScrollBarVisibility="Auto">
        <ListBox.ItemsPanel><ItemsPanelTemplate><WrapPanel/></ItemsPanelTemplate></ListBox.ItemsPanel>
      </ListBox>
    </Border>
  </DockPanel>
</Window>
'@

function Show-IconPicker {
    <# Returns @{ File; Index } for the icon picked, or $null. #>
    $w = New-XamlWindow $script:PickerXaml $script:Window
    $w.Title = 'Pick an icon'
    $script:Pick = @{ Window = $w; File = ''; Result = $null }
    $list = $w.FindName('PkList'); $use = $w.FindName('PkUse')
    $load = {
        param([string]$File)
        $pk = $script:Pick
        $l = $pk.Window.FindName('PkList'); $l.Items.Clear()
        $pk.File = $File
        $n = 0; try { $n = [DriveIcons.Native]::IconCount($File) } catch { $n = 0 }   # not a file with icons in it: the list stays empty
        $pk.Window.FindName('PkFile').Text = if ($n -gt 0) { "$File  ·  $n icons" } else { "$File  ·  no icons in this file" }
        $pk.Window.Cursor = [Windows.Input.Cursors]::Wait
        try {
            for ($i = 0; $i -lt $n; $i++) {
                $img = ConvertFrom-HIcon ([DriveIcons.Native]::GetIcon($File, $i, 48))
                if (-not $img) { continue }
                $im = New-Object Windows.Controls.Image
                $im.Source = $img; $im.Width = 48; $im.Height = 48; $im.Margin = '6'
                [Windows.Media.RenderOptions]::SetBitmapScalingMode($im, 'HighQuality')
                $it = New-Object Windows.Controls.ListBoxItem
                $it.Content = $im; $it.Tag = $i; $it.ToolTip = "Icon $i"
                [void]$l.Items.Add($it)
            }
        } finally { $pk.Window.Cursor = $null }
        $pk.Window.FindName('PkUse').IsEnabled = $false
    }
    $script:Pick.Load = $load
    $sys = Join-Path $env:SystemRoot 'System32'
    $w.FindName('PkDrives').Add_Click({ & $script:Pick.Load (Join-Path ([Environment]::GetFolderPath('System')) 'imageres.dll') })
    $w.FindName('PkMain').Add_Click({ & $script:Pick.Load (Join-Path ([Environment]::GetFolderPath('System')) 'shell32.dll') })
    $w.FindName('PkOld').Add_Click({ & $script:Pick.Load (Join-Path ([Environment]::GetFolderPath('System')) 'ddores.dll') })
    $w.FindName('PkBrowse').Add_Click({
            $d = New-Object Microsoft.Win32.OpenFileDialog
            $d.Title = 'Open a program or icon library'
            $d.Filter = 'Programs and icon libraries (*.exe;*.dll;*.icl)|*.exe;*.dll;*.icl|All files (*.*)|*.*'
            if ($d.ShowDialog($script:Pick.Window)) { & $script:Pick.Load $d.FileName }
        })
    $list.Add_SelectionChanged({ $script:Pick.Window.FindName('PkUse').IsEnabled = ($null -ne $this.SelectedItem) })
    $finish = { if ($script:Pick.Window.FindName('PkList').SelectedItem) { $script:Pick.Result = @{ File = $script:Pick.File; Index = [int]$script:Pick.Window.FindName('PkList').SelectedItem.Tag }; $script:Pick.Window.Close() } }
    $script:Pick.Finish = $finish
    $use.Add_Click({ & $script:Pick.Finish })
    $list.Add_MouseDoubleClick({ & $script:Pick.Finish })
    $w.FindName('PkCancel').Add_Click({ $script:Pick.Window.Close() })
    $script:Pick.Start = if ($script:PickerStartFile) { $script:PickerStartFile } else { Join-Path $sys 'imageres.dll' }
    $w.Add_ContentRendered({ & $script:Pick.Load $script:Pick.Start })
    [void]$w.ShowDialog()
    return $script:Pick.Result
}
#endregion PICKER

#region WINDOW
# ---------------------------------------------------------------------------
#  The main window: drives on the left, the chosen drive's icon and name on the right.
# ---------------------------------------------------------------------------
$mainXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1080" Height="720" MinWidth="860" MinHeight="540" WindowStartupLocation="CenterScreen"
        FontFamily="Segoe UI" FontSize="14" Background="{Page}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Background="{Page}">
    <Border DockPanel.Dock="Top" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,0,0,1" Padding="22,16">
      <DockPanel>
        <Image x:Name="Logo" Width="44" Height="44" Margin="0,0,14,0" RenderOptions.BitmapScalingMode="HighQuality"/>
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="BtnReload" Content="Look again" MinWidth="100" ToolTip="Look for drives again (F5)"/>
          <Button x:Name="BtnRestart" Content="Restart Explorer" MinWidth="130" ToolTip="Closes and reopens File Explorer and the taskbar, so it shows the new icons"/>
          <Button x:Name="BtnHelp" Content="Help" MinWidth="70"/>
          <Button x:Name="BtnAbout" Content="About" MinWidth="70" Margin="0"/>
        </StackPanel>
        <StackPanel VerticalAlignment="Center">
          <TextBlock x:Name="TxtSummary" FontSize="19" FontWeight="SemiBold" TextWrapping="Wrap"/>
          <TextBlock x:Name="TxtSub" Foreground="{Soft}" Margin="0,2,0,0" TextWrapping="Wrap" Text="Pick a drive, then give it your own icon or name."/>
        </StackPanel>
      </DockPanel>
    </Border>
    <Border DockPanel.Dock="Bottom" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="22,10">
      <DockPanel>
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <TextBlock Text="Icons are for" VerticalAlignment="Center" Foreground="{Soft}" Margin="0,0,8,0"/>
          <ComboBox x:Name="CmbScope" Width="240" Margin="0,0,20,0" ToolTip="Everyone on this PC is Windows' usual way and asks for admin each time you change something. Just me needs no admin.">
            <ComboBoxItem Content="Everyone on this PC (admin)"/>
            <ComboBoxItem Content="Just me (no admin)"/>
          </ComboBox>
          <TextBlock Text="Look" VerticalAlignment="Center" Foreground="{Soft}" Margin="0,0,8,0"/>
          <ComboBox x:Name="CmbLook" Width="190">
            <ComboBoxItem Content="Light"/>
            <ComboBoxItem Content="Dark"/>
            <ComboBoxItem Content="The same as Windows"/>
          </ComboBox>
        </StackPanel>
        <TextBlock x:Name="TxtStatus" VerticalAlignment="Center" TextWrapping="Wrap" Margin="0,0,16,0"/>
      </DockPanel>
    </Border>
    <Grid Margin="22,16,22,16">
      <Grid.ColumnDefinitions><ColumnDefinition Width="420"/><ColumnDefinition Width="16"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
      <DockPanel>
        <Border DockPanel.Dock="Bottom" Style="{StaticResource Card}" Padding="12,10" Margin="0,10,0,0">
          <DockPanel>
            <Button x:Name="BtnAddLetter" DockPanel.Dock="Right" Content="Add letter" Style="{StaticResource Small}" Margin="8,4,0,0"/>
            <ComboBox x:Name="CmbLetter" DockPanel.Dock="Right" Width="70"/>
            <TextBlock Text="Set up a letter that isn't plugged in now" Foreground="{Soft}" VerticalAlignment="Center" TextWrapping="Wrap" Margin="0,4,8,0"/>
          </DockPanel>
        </Border>
        <Border Style="{StaticResource Card}" Padding="6">
          <ListBox x:Name="DriveList" Background="Transparent" BorderThickness="0" ScrollViewer.HorizontalScrollBarVisibility="Disabled"/>
        </Border>
      </DockPanel>
      <Border Grid.Column="2" Style="{StaticResource Card}" Padding="24,20">
        <Grid>
          <TextBlock x:Name="TxtPickOne" Text="Pick a drive on the left." Foreground="{Soft}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
          <ScrollViewer x:Name="Detail" VerticalScrollBarVisibility="Auto" Visibility="Collapsed">
            <StackPanel Margin="0,0,8,0">
              <DockPanel>
                <Border DockPanel.Dock="Left" Width="128" Height="128" Margin="0,0,20,0" Background="{Page}" CornerRadius="10">
                  <Image x:Name="BigIcon" Width="96" Height="96" RenderOptions.BitmapScalingMode="HighQuality"/>
                </Border>
                <StackPanel VerticalAlignment="Center">
                  <TextBlock x:Name="DName" FontSize="21" FontWeight="SemiBold" TextWrapping="Wrap"/>
                  <TextBlock x:Name="DInfo" Foreground="{Soft}" Margin="0,4,0,0" TextWrapping="Wrap"/>
                  <TextBlock x:Name="DFrom" Margin="0,8,0,0" TextWrapping="Wrap"/>
                </StackPanel>
              </DockPanel>
              <TextBlock x:Name="DOther" Foreground="{Warn}" TextWrapping="Wrap" Margin="0,12,0,0" Visibility="Collapsed"/>
              <TextBlock Text="ICON" Style="{StaticResource Section}"/>
              <WrapPanel>
                <Button x:Name="BtnPicture" Content="Choose a picture or icon file..." Style="{StaticResource Accent}" Margin="0,0,8,8"/>
                <Button x:Name="BtnWindows" Content="Pick a Windows icon..." Margin="0,0,8,8"/>
                <Button x:Name="BtnReset" Content="Use Windows' own icon" Margin="0,0,8,8"/>
              </WrapPanel>
              <TextBlock Foreground="{Soft}" TextWrapping="Wrap" FontSize="13"
                         Text="A picture is made into an icon in every size Windows uses, fitted into a square without stretching. PNG pictures with a see-through background look best."/>
              <TextBlock Text="NAME IN FILE EXPLORER" Style="{StaticResource Section}"/>
              <DockPanel>
                <Button x:Name="BtnSaveName" DockPanel.Dock="Right" Content="Save name" Margin="8,0,0,0"/>
                <TextBox x:Name="TxtName" Style="{StaticResource ClearBox}" MaxLength="60"/>
              </DockPanel>
              <TextBlock x:Name="TxtNameNote" Foreground="{Soft}" TextWrapping="Wrap" FontSize="13" Margin="0,6,0,0"/>
            </StackPanel>
          </ScrollViewer>
        </Grid>
      </Border>
    </Grid>
  </DockPanel>
</Window>
'@

function Set-Status([string]$Text, [string]$Tone = 'Good') {
    $script:UI.TxtStatus.Text = $Text
    $script:UI.TxtStatus.Foreground = Get-Brush $Tone
    $script:StatusTimer.Stop()
    if ($Text -and $Tone -ne 'Bad') { $script:StatusTimer.Start() }
}

function Get-DriveImage($Drive, [bool]$Big) {
    <# The drive's icon as it will look: ours if set (from its file), otherwise what Explorer shows. #>
    $size = if ($Big) { 96 } else { 48 }
    if ($Drive.Icon) { $img = Get-SpecImage $Drive.Icon $size; if ($img) { return $img } }
    if ($Drive.Type -eq 'NotPlugged' -or ($env:DIS_FAKE_DRIVES -and -not $Drive.Icon)) {
        return Get-SpecImage ('{0}\System32\imageres.dll,{1}' -f $env:SystemRoot, $(if ($Drive.Type -eq 'Removable' -or $Drive.Type -eq 'NotPlugged') { 25 } else { 27 })) $size
    }
    return Get-ShellDriveImage $Drive.Letter $Big
}

function New-DriveRow($Drive) {
    $g = New-Object Windows.Controls.Grid
    foreach ($wd in 'Auto', '*', 'Auto') { $c = New-Object Windows.Controls.ColumnDefinition; $c.Width = (New-Object Windows.GridLengthConverter).ConvertFromString($wd); $g.ColumnDefinitions.Add($c) }
    $im = New-Object Windows.Controls.Image
    $im.Width = 40; $im.Height = 40; $im.Margin = '0,0,12,0'; $im.Source = Get-DriveImage $Drive $false; $im.VerticalAlignment = 'Center'
    [Windows.Media.RenderOptions]::SetBitmapScalingMode($im, 'HighQuality')
    [void]$g.Children.Add($im)
    $sp = New-Object Windows.Controls.StackPanel; $sp.VerticalAlignment = 'Center'
    [Windows.Controls.Grid]::SetColumn($sp, 1)
    $t1 = New-Object Windows.Controls.TextBlock; $t1.Text = $Drive.Shown; $t1.FontWeight = 'SemiBold'; $t1.TextTrimming = 'CharacterEllipsis'
    [void]$sp.Children.Add($t1)
    $t2 = New-Object Windows.Controls.TextBlock; $t2.Foreground = Get-Brush 'Soft'; $t2.FontSize = 12.5; $t2.TextTrimming = 'CharacterEllipsis'
    $t2.Text = if ($Drive.Total -gt 0) { "$(Get-TypeName $Drive.Type)  ·  $(Format-Size $Drive.Free) free of $(Format-Size $Drive.Total)" } else { Get-TypeName $Drive.Type }
    [void]$sp.Children.Add($t2)
    if ($Drive.Total -gt 0) {
        $bar = New-Object Windows.Controls.Grid; $bar.Height = 4; $bar.Margin = '0,5,0,0'
        $used = [Math]::Max(0.001, $Drive.Total - $Drive.Free); $free = [Math]::Max(0.001, $Drive.Free)
        foreach ($part in @($used, $free)) { $c = New-Object Windows.Controls.ColumnDefinition; $c.Width = New-Object Windows.GridLength $part, 'Star'; $bar.ColumnDefinitions.Add($c) }
        $u = New-Object Windows.Controls.Border; $u.CornerRadius = '2,0,0,2'; $u.Background = Get-Brush $(if ($Drive.Free / $Drive.Total -lt 0.1) { 'Warn' } else { 'Accent' })
        $f = New-Object Windows.Controls.Border; $f.CornerRadius = '0,2,2,0'; $f.Background = Get-Brush 'Line'; [Windows.Controls.Grid]::SetColumn($f, 1)
        [void]$bar.Children.Add($u); [void]$bar.Children.Add($f)
        [void]$sp.Children.Add($bar)
    }
    [void]$g.Children.Add($sp)
    if ($Drive.Icon -or $Drive.Name) {
        $chip = New-Object Windows.Controls.Border; $chip.CornerRadius = '9'; $chip.Padding = '8,2'; $chip.Margin = '10,0,0,0'; $chip.VerticalAlignment = 'Center'
        $chip.Background = Get-Brush 'Band'
        $ct = New-Object Windows.Controls.TextBlock; $ct.FontSize = 12; $ct.Foreground = Get-Brush 'Accent'
        $ct.Text = if ($Drive.Icon -and $Drive.Name) { 'Your icon + name' } elseif ($Drive.Icon) { 'Your icon' } else { 'Your name' }
        if ($Drive.Icon -and -not (Test-Path -LiteralPath (Split-IconSpec $Drive.Icon).File -PathType Leaf)) { $ct.Text = 'Icon file missing'; $ct.Foreground = Get-Brush 'Bad' }
        $chip.Child = $ct
        [Windows.Controls.Grid]::SetColumn($chip, 2); [void]$g.Children.Add($chip)
    }
    return $g
}

function Update-DriveList([string]$Select) {
    $ui = $script:UI
    if (-not $Select -and $ui.DriveList.SelectedItem) { $Select = $ui.DriveList.SelectedItem.Tag.Letter }
    $script:Drives = @(Get-DriveList)
    $ui.DriveList.Items.Clear()
    foreach ($d in $script:Drives) {
        $it = New-Object Windows.Controls.ListBoxItem
        $it.Content = New-DriveRow $d; $it.Tag = $d
        if ($d.Type -eq 'NotPlugged') { $it.Opacity = 0.75 }
        [void]$ui.DriveList.Items.Add($it)
        if ($d.Letter -eq $Select) { $ui.DriveList.SelectedItem = $it }
    }
    $mine = @($script:Drives | Where-Object { $_.Icon }).Count
    $ui.TxtSummary.Text = if ($mine -eq 1) { '1 drive has your own icon' } elseif ($mine) { "$mine drives have your own icons" } else { 'Your drives' }
    $used = @($script:Drives | ForEach-Object Letter)
    $ui.CmbLetter.Items.Clear()
    foreach ($c in [char[]](67..90)) { if ($used -notcontains [string]$c) { [void]$ui.CmbLetter.Items.Add("$($c):") } }
    if ($ui.CmbLetter.Items.Count) { $ui.CmbLetter.SelectedIndex = 0 }
    $ui.BtnAddLetter.IsEnabled = $ui.CmbLetter.Items.Count -gt 0
    Show-Detail
}

function Show-Detail {
    $ui = $script:UI
    $item = $ui.DriveList.SelectedItem
    if (-not $item) { $ui.Detail.Visibility = 'Collapsed'; $ui.TxtPickOne.Visibility = 'Visible'; return }
    $d = $item.Tag
    $ui.TxtPickOne.Visibility = 'Collapsed'; $ui.Detail.Visibility = 'Visible'
    $ui.BigIcon.Source = Get-DriveImage $d $true
    $ui.DName.Text = $d.Shown
    $info = Get-TypeName $d.Type
    if ($d.Total -gt 0) { $info += "  ·  $(Format-Size $d.Free) free of $(Format-Size $d.Total)" }
    if ($d.Name -and $d.Label) { $info += "  ·  the drive's own name is $($d.Label)" }
    $ui.DInfo.Text = $info
    if ($d.Icon) {
        $p = Split-IconSpec $d.Icon
        if (-not (Test-Path -LiteralPath $p.File -PathType Leaf)) {
            $ui.DFrom.Text = "Your icon's file is missing ($($p.File)), so Windows shows its own. Choose an icon again."; $ui.DFrom.Foreground = Get-Brush 'Bad'
        } elseif (Test-WindowsFile $p.File) {
            $ui.DFrom.Text = "Your icon: a Windows icon ($([IO.Path]::GetFileName($p.File)), icon $($p.Index))"; $ui.DFrom.Foreground = Get-Brush 'Accent'
        } elseif (Test-OwnIcon $p.File) {
            $ui.DFrom.Text = 'Your icon'; $ui.DFrom.Foreground = Get-Brush 'Accent'
        } else {
            $ui.DFrom.Text = "Your icon, from $($p.File)$(if ($p.Index -ge 0) { ", icon $($p.Index)" })"; $ui.DFrom.Foreground = Get-Brush 'Accent'
        }
    } else { $ui.DFrom.Text = "Windows' own icon"; $ui.DFrom.Foreground = Get-Brush 'Soft' }
    $ui.BtnReset.IsEnabled = [bool]$d.Icon
    $ui.DOther.Text = if ((Get-Scope) -eq 'All') { "There's also an icon for this letter set just for you (choose Just me at the bottom to see or change it). Windows may show that one instead for you." }
        else { "There's also an icon for this letter set for everyone on this PC (choose Everyone on this PC at the bottom to see or change it). Windows may show that one instead." }
    $ui.DOther.Visibility = if ($d.Other) { 'Visible' } else { 'Collapsed' }
    $ui.TxtName.Text = $d.Name
    $ui.TxtNameNote.Text = if ($d.Type -eq 'NotPlugged') { 'Shown for any drive that gets this letter. Leave empty for the drive''s own name.' }
        elseif ($d.Label) { "Only changes what File Explorer shows; the drive itself stays $($d.Label). Leave empty for the drive's own name." }
        else { "Only changes what File Explorer shows. Leave empty for Windows' usual name." }
}

function Get-SelectedDrive { if ($script:UI.DriveList.SelectedItem) { return $script:UI.DriveList.SelectedItem.Tag } return $null }

function Invoke-ChoosePicture {
    $d = Get-SelectedDrive; if (-not $d) { return }
    $dlg = New-Object Microsoft.Win32.OpenFileDialog
    $dlg.Title = "Choose an icon for $($d.Letter):"
    $dlg.Filter = 'Pictures and icons (*.png;*.jpg;*.jpeg;*.bmp;*.gif;*.tif;*.tiff;*.ico)|*.png;*.jpg;*.jpeg;*.bmp;*.gif;*.tif;*.tiff;*.ico|Programs and icon libraries (*.exe;*.dll;*.icl)|*.exe;*.dll;*.icl|All files (*.*)|*.*'
    $dlg.InitialDirectory = [Environment]::GetFolderPath('MyPictures')
    if (-not $dlg.ShowDialog($script:Window)) { return }
    $file = $dlg.FileName
    $ext = [IO.Path]::GetExtension($file).ToLowerInvariant()
    if ($script:LibraryTypes -contains $ext) {
        $r = Show-IconPickerFor $file
        if (-not $r) { return }
        Set-DriveIcon $d.Letter $r.File $r.Index
    } elseif ($ext -eq '.ico' -or $script:PictureTypes -contains $ext) {
        Set-DriveIcon $d.Letter $file
    } else {
        [void](Show-AppMessage "That isn't a picture or icon file. Choose a PNG, JPG, BMP, GIF, TIFF or .ico file.")
        return
    }
    Update-DriveList $d.Letter
    Set-Status "$($d.Letter): has its new icon. File Explorer windows you open now show it."
}

function Show-IconPickerFor([string]$File) {
    <# The picker, opened on a program or library the person chose. #>
    $orig = $script:PickerStartFile
    $script:PickerStartFile = $File
    try { return Show-IconPicker } finally { $script:PickerStartFile = $orig }
}

function Invoke-PickWindowsIcon {
    $d = Get-SelectedDrive; if (-not $d) { return }
    $r = Show-IconPicker
    if (-not $r) { return }
    Set-DriveIcon $d.Letter $r.File $r.Index
    Update-DriveList $d.Letter
    Set-Status "$($d.Letter): has its new icon. File Explorer windows you open now show it."
}

function Invoke-ResetIcon {
    $d = Get-SelectedDrive; if (-not $d -or -not $d.Icon) { return }
    Clear-DriveIcon $d.Letter
    Update-DriveList $d.Letter
    Set-Status "$($d.Letter): is back to Windows' own icon."
}

function Invoke-SaveName {
    $d = Get-SelectedDrive; if (-not $d) { return }
    $name = $script:UI.TxtName.Text
    if ($name -match '[\\/:*?"<>|]') { [void](Show-AppMessage 'A drive name can''t have any of these in it:  \ / : * ? " < > |'); return }
    Set-DriveName $d.Letter $name
    Update-DriveList $d.Letter
    Set-Status $(if ($name.Trim()) { "$($d.Letter): is now called $($name.Trim()) in File Explorer." } else { "$($d.Letter): shows its own name again." })
}

function Invoke-AddLetter {
    $ui = $script:UI
    if (-not $ui.CmbLetter.SelectedItem) { return }
    $l = ([string]$ui.CmbLetter.SelectedItem).Substring(0, 1)
    if (-not $script:ExtraLetters.Contains($l)) { $script:ExtraLetters.Add($l) }
    Update-DriveList $l
    Set-Status "$($l): added. Give it an icon or name, and any drive that gets $($l): shows them." 'Soft'
}

function Invoke-RestartExplorer {
    if (-not (Show-AppMessage "Restart File Explorer now?`n`nThe taskbar and desktop disappear for a moment and come back, and any open File Explorer windows close. Your files and other programs aren't touched." -YesText 'Restart Explorer' -NoText 'Cancel')) { return }
    if ($env:DIS_ALL_ROOT -or $env:DIS_ME_ROOT) { Set-Status 'Test mode: Explorer was not restarted.' 'Soft'; return }
    Write-AppLog 'Restarting Explorer'
    Get-Process -Name explorer -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep -Milliseconds 1500
    if (-not (Get-Process -Name explorer -ErrorAction SilentlyContinue)) { Start-Process explorer.exe }
    Set-Status 'File Explorer restarted.'
}

function Invoke-Safely([scriptblock]$Action) {
    try { & $Action }
    catch { Write-AppLog "Error: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)"; [void](Show-AppMessage "Something went wrong:`n`n$($_.Exception.Message)") }
}
#endregion WINDOW

# ---------------------------------------------------------------------------
#  Start
# ---------------------------------------------------------------------------
try {
    $window = New-XamlWindow $mainXaml
    $script:Window = $window
    $window.Title = "$script:AppName v$script:AppVersion"
    $window.Icon = Get-AssetImage 'Drive-Icons-Setter.ico'
    Set-TitleBar $window
    $ui = @{}
    foreach ($n in 'Logo', 'BtnReload', 'BtnRestart', 'BtnHelp', 'BtnAbout', 'TxtSummary', 'TxtSub', 'TxtStatus', 'CmbLook', 'DriveList', 'CmbLetter', 'BtnAddLetter',
        'TxtPickOne', 'Detail', 'BigIcon', 'DName', 'DInfo', 'DFrom', 'DOther', 'CmbScope', 'BtnPicture', 'BtnWindows', 'BtnReset', 'TxtName', 'BtnSaveName', 'TxtNameNote') { $ui[$n] = $window.FindName($n) }
    $script:UI = $ui
    $script:StatusTimer = New-Object Windows.Threading.DispatcherTimer
    $script:StatusTimer.Interval = [TimeSpan]::FromSeconds(10)
    $script:StatusTimer.Add_Tick({ $script:StatusTimer.Stop(); $script:UI.TxtStatus.Text = '' })
    $ui.Logo.Source = Get-AssetImage 'Drive-Icons-Setter.png'
    $ui.CmbLook.SelectedIndex = switch ($script:Settings.Look) { 'Light' { 0 } 'Dark' { 1 } default { 2 } }
    $ui.CmbLook.Add_SelectionChanged({
            $script:Settings.Look = @('Light', 'Dark', 'System')[$ui.CmbLook.SelectedIndex]; Save-AppSetting
            Set-Status 'The new look is used the next time the app starts.' 'Soft'
        })
    $ui.CmbScope.SelectedIndex = if ((Get-Scope) -eq 'Me') { 1 } else { 0 }
    $ui.CmbScope.Add_SelectionChanged({
            Invoke-Safely {
                $script:Settings.Scope = @('All', 'Me')[$script:UI.CmbScope.SelectedIndex]; Save-AppSetting
                Update-DriveList
                Set-Status $(if ((Get-Scope) -eq 'All') { 'Showing the icons set for everyone on this PC.' } else { 'Showing the icons set just for you.' }) 'Soft'
            }
        })
    $ui.DriveList.Add_SelectionChanged({ Invoke-Safely { Show-Detail } })
    $ui.BtnPicture.Add_Click({ Invoke-Safely { Invoke-ChoosePicture } })
    $ui.BtnWindows.Add_Click({ Invoke-Safely { Invoke-PickWindowsIcon } })
    $ui.BtnReset.Add_Click({ Invoke-Safely { Invoke-ResetIcon } })
    $ui.BtnSaveName.Add_Click({ Invoke-Safely { Invoke-SaveName } })
    $ui.TxtName.Add_KeyDown({ param($s, $e) if ($e.Key -eq 'Return') { $e.Handled = $true; Invoke-Safely { Invoke-SaveName } } })
    $ui.BtnAddLetter.Add_Click({ Invoke-Safely { Invoke-AddLetter } })
    $ui.BtnReload.Add_Click({ Invoke-Safely { Update-DriveList; Set-Status 'Drives looked at again.' 'Soft' } })
    $ui.BtnRestart.Add_Click({ Invoke-Safely { Invoke-RestartExplorer } })
    $ui.BtnHelp.Add_Click({ Show-Help })
    $ui.BtnAbout.Add_Click({ Show-About $window })
    $window.Add_PreviewKeyDown({ param($s, $e) if ($e.Key -eq 'F1') { $e.Handled = $true; Show-Help } elseif ($e.Key -eq 'F5') { $e.Handled = $true; Invoke-Safely { Update-DriveList } } })
    $ui.TxtSummary.Text = 'Looking at your drives...'
    $window.Add_ContentRendered({
            Invoke-Safely {
                Update-DriveList
                if (-not $script:UI.DriveList.SelectedItem -and $script:UI.DriveList.Items.Count) { $script:UI.DriveList.SelectedIndex = 0 }
            }
            if ($env:DIS_TEST_HOOK) { Invoke-Safely { . $env:DIS_TEST_HOOK } }
        })
    Write-AppLog "Started v$script:AppVersion from $script:ProgramDir"
    [void]$window.ShowDialog()
} catch {
    $inner = $_.Exception.InnerException
    $where = if ($inner -and $inner.ErrorRecord) { $inner.ErrorRecord.InvocationInfo.PositionMessage + ' ' + $inner.ErrorRecord.ScriptStackTrace } else { $_.InvocationInfo.PositionMessage }
    Write-AppLog "Error: $($_.Exception.Message) $where"
    [void][Windows.MessageBox]::Show("$script:AppName couldn't start:`n`n$($_.Exception.Message)`n`nDetails are in $script:LogPath", $script:AppName, 'OK', 'Error')
    exit 1
}
