# TrayMenu.ps1
# Custom Apple Liquid Glass WPF Popover Menu for AeroDrop Windows Tray

$script:trayWindow = $null
$script:trayLastClosedUtc = [DateTime]::MinValue
$script:trayCtx = $null

if (-not ("AeroDropTrayWin32" -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class AeroDropTrayWin32
{
    [DllImport("user32.dll")]
    public static extern bool SetForegroundWindow(IntPtr hWnd);
}
'@
}

function Get-StartupShortcutPath {
    return (Join-Path ([Environment]::GetFolderPath("Startup")) "AirDrop-Relay.lnk")
}

function Test-AeroDropStartupEnabled {
    return (Test-Path (Get-StartupShortcutPath))
}

function Set-AeroDropStartupEnabled([bool]$enabled, [string]$listenerScriptPath) {
    $lnkPath = Get-StartupShortcutPath
    if ($enabled) {
        try {
            $targetScript = if ($listenerScriptPath -and (Test-Path $listenerScriptPath)) {
                $listenerScriptPath
            } else {
                Join-Path $env:LOCALAPPDATA "AirDrop-Relay\AirDrop-Listener.ps1"
            }
            $dir = Split-Path $targetScript -Parent
            $wsh = New-Object -ComObject WScript.Shell
            $s = $wsh.CreateShortcut($lnkPath)
            $s.TargetPath = "powershell.exe"
            $s.Arguments = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$targetScript`""
            $s.WorkingDirectory = $dir
            $s.WindowStyle = 7
            $s.Save()
            return $true
        } catch {
            return $false
        }
    } else {
        try {
            if (Test-Path $lnkPath) { Remove-Item $lnkPath -Force -ErrorAction Stop }
            return $true
        } catch {
            return $false
        }
    }
}

function Close-AeroDropTrayMenu {
    if ($script:trayWindow) {
        try {
            if ($script:trayWindow.IsVisible) {
                $script:trayWindow.Close()
            }
        } catch {}
    }
    $script:trayWindow = $null
    $script:trayCtx = $null
}

function Show-AeroDropTrayMenu {
    param(
        [System.Drawing.Point]$AnchorPoint,
        [string]$ListenerScriptPath,
        [scriptblock]$OnSendFiles,
        [scriptblock]$OnManageWeb,
        [scriptblock]$OnChangeFolder,
        [scriptblock]$OnResetFolder,
        [scriptblock]$OnOpenFolder,
        [scriptblock]$OnLanguageChanged,
        [scriptblock]$OnQuit
    )

    if ($script:trayWindow -and $script:trayWindow.IsVisible) {
        Close-AeroDropTrayMenu
        $script:trayLastClosedUtc = [DateTime]::UtcNow
        return
    }
    if (([DateTime]::UtcNow - $script:trayLastClosedUtc).TotalMilliseconds -lt 240) {
        return
    }

    $isLight = $false
    try {
        $themeVal = Get-ItemPropertyValue -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize" -Name "AppsUseLightTheme" -ErrorAction SilentlyContinue
        if ($themeVal -eq 1) { $isLight = $true }
    } catch {}

    # Liquid Glass palette harmonized with AeroDrop Web App & Windows Light/Dark
    $glassBg       = if ($isLight) { "#F2F7F7FA" } else { "#EE18181C" }
    $glassBorder   = if ($isLight) { "#22000000" } else { "#2AFFFFFF" }
    $cardBg        = if ($isLight) { "#0C000000" } else { "#18FFFFFF" }
    $cardHover     = if ($isLight) { "#16000000" } else { "#26FFFFFF" }
    $dividerColor  = if ($isLight) { "#14000000" } else { "#18FFFFFF" }
    $textPrimary   = if ($isLight) { "#1D1D1F" } else { "#F5F5F7" }
    $textSecondary = if ($isLight) { "#5E5E63" } else { "#A1A1A6" }
    $accentColor   = if ($isLight) { "#0066DC" } else { "#0A84FF" }
    $accentTint    = if ($isLight) { "#180066DC" } else { "#240A84FF" }
    $accentHover   = if ($isLight) { "#260066DC" } else { "#360A84FF" }
    $successColor  = if ($isLight) { "#1F8438" } else { "#30D158" }
    $successTint   = if ($isLight) { "#1A1F8438" } else { "#2430D158" }
    $warnColor     = if ($isLight) { "#B25000" } else { "#FF9F0A" }
    $warnTint      = if ($isLight) { "#1AFF9500" } else { "#24FF9F0A" }
    $dangerColor   = if ($isLight) { "#D70015" } else { "#FF453A" }
    $dangerTint    = if ($isLight) { "#14D70015" } else { "#1FFF453A" }
    $toggleOffBg   = if ($isLight) { "#28000000" } else { "#3A3A3D" }
    $segBg         = if ($isLight) { "#12000000" } else { "#14FFFFFF" }
    $segActiveBg   = if ($isLight) { "#FFFFFF" } else { "#0A84FF" }
    $segActiveFg   = if ($isLight) { "#1D1D1F" } else { "#FFFFFF" }

    $xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="AeroDrop Menu" Width="336" SizeToContent="Height"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        Topmost="True" ShowInTaskbar="False" WindowStartupLocation="Manual"
        ResizeMode="NoResize">
    <Window.Resources>
        <Storyboard x:Key="PopIn">
            <DoubleAnimation Storyboard.TargetName="Shell" Storyboard.TargetProperty="Opacity"
                             From="0" To="1" Duration="0:0:0.15"/>
            <DoubleAnimation Storyboard.TargetName="ShellTransform" Storyboard.TargetProperty="Y"
                             From="8" To="0" Duration="0:0:0.19">
                <DoubleAnimation.EasingFunction>
                    <CubicEase EasingMode="EaseOut"/>
                </DoubleAnimation.EasingFunction>
            </DoubleAnimation>
            <DoubleAnimation Storyboard.TargetName="ShellScale" Storyboard.TargetProperty="ScaleX"
                             From="0.97" To="1" Duration="0:0:0.19">
                <DoubleAnimation.EasingFunction>
                    <CubicEase EasingMode="EaseOut"/>
                </DoubleAnimation.EasingFunction>
            </DoubleAnimation>
            <DoubleAnimation Storyboard.TargetName="ShellScale" Storyboard.TargetProperty="ScaleY"
                             From="0.97" To="1" Duration="0:0:0.19">
                <DoubleAnimation.EasingFunction>
                    <CubicEase EasingMode="EaseOut"/>
                </DoubleAnimation.EasingFunction>
            </DoubleAnimation>
        </Storyboard>
    </Window.Resources>

    <Grid Name="Shell" Opacity="0" Margin="14">
        <Grid.RenderTransform>
            <TransformGroup>
                <ScaleTransform x:Name="ShellScale" ScaleX="0.97" ScaleY="0.97" CenterX="154" CenterY="320"/>
                <TranslateTransform x:Name="ShellTransform" X="0" Y="8"/>
            </TransformGroup>
        </Grid.RenderTransform>

        <Border Background="$glassBg" BorderBrush="$glassBorder" BorderThickness="1.1" CornerRadius="18" Padding="14">
            <Border.Effect>
                <DropShadowEffect BlurRadius="28" ShadowDepth="6" Opacity="0.48" Color="#000000"/>
            </Border.Effect>

            <StackPanel>
                <!-- Header: Updated App Squircle Icon + Device Name + Status Pill -->
                <Grid Margin="2,2,2,12">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="Auto"/>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="Auto"/>
                    </Grid.ColumnDefinitions>

                    <Border Width="38" Height="38" CornerRadius="10">
                        <Border.Background>
                            <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
                                <GradientStop Color="#0A84FF" Offset="0"/>
                                <GradientStop Color="#0055D4" Offset="1"/>
                            </LinearGradientBrush>
                        </Border.Background>
                        <Viewbox Width="23" Height="23" HorizontalAlignment="Center" VerticalAlignment="Center">
                            <Canvas Width="32" Height="32">
                                <Ellipse Canvas.Left="13.8" Canvas.Top="18.2" Width="4.4" Height="4.4" Fill="White"/>
                                <Path Stroke="White" StrokeThickness="2.4" StrokeStartLineCap="Round" StrokeEndLineCap="Round" Data="M11.4,17.2 A5.8,5.8 0 0 1 20.6,17.2"/>
                                <Path Stroke="White" StrokeThickness="2.4" StrokeStartLineCap="Round" StrokeEndLineCap="Round" Data="M7.9,13.9 A10.5,10.5 0 0 1 24.1,13.9"/>
                                <Path Stroke="White" StrokeThickness="2.4" Opacity="0.82" StrokeStartLineCap="Round" StrokeEndLineCap="Round" Data="M4.6,10.6 A15,15 0 0 1 27.4,10.6"/>
                            </Canvas>
                        </Viewbox>
                    </Border>

                    <StackPanel Grid.Column="1" Margin="11,0,8,0" VerticalAlignment="Center">
                        <TextBlock Text="AeroDrop" FontSize="15" FontWeight="SemiBold" Foreground="$textPrimary" FontFamily="Segoe UI Variable Display, Segoe UI"/>
                        <TextBlock Name="DeviceNameText" Text="" FontSize="12" Foreground="$textSecondary" FontFamily="Segoe UI" TextTrimming="CharacterEllipsis"/>
                    </StackPanel>

                    <Border Name="StatusBadge" Grid.Column="2" CornerRadius="11" Padding="9,4" VerticalAlignment="Center" Background="$successTint">
                        <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                            <Ellipse Name="StatusDot" Width="7" Height="7" Fill="$successColor" VerticalAlignment="Center" Margin="0,1,6,0"/>
                            <TextBlock Name="StatusBadgeText" Text="Connected" FontSize="11.5" FontWeight="SemiBold" Foreground="$successColor" FontFamily="Segoe UI"/>
                        </StackPanel>
                    </Border>
                </Grid>

                <!-- Primary Quick Actions -->
                <Grid Margin="0,0,0,10">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="8"/>
                        <ColumnDefinition Width="*"/>
                    </Grid.ColumnDefinitions>

                    <Button Name="SendFilesBtn" Grid.Column="0" Height="42" Cursor="Hand" BorderThickness="0">
                        <Button.Template>
                            <ControlTemplate TargetType="Button">
                                <Border Name="Bg" Background="$accentTint" BorderBrush="$glassBorder" BorderThickness="0.8" CornerRadius="12" Padding="10,0">
                                    <StackPanel Orientation="Horizontal" HorizontalAlignment="Center" VerticalAlignment="Center">
                                        <Viewbox Width="15" Height="15" Margin="0,0,7,0">
                                            <Canvas Width="24" Height="24">
                                                <Path Stroke="$accentColor" StrokeThickness="2.1" StrokeStartLineCap="Round" StrokeEndLineCap="Round" Data="M12,17 V4 M7,9 L12,4 L17,9 M4,17 V19 A2,2 0 0 0 6,21 H18 A2,2 0 0 0 20,19 V17"/>
                                            </Canvas>
                                        </Viewbox>
                                        <TextBlock Name="SendFilesLabel" Text="Send Files" FontSize="12.5" FontWeight="SemiBold" Foreground="$accentColor" FontFamily="Segoe UI"/>
                                    </StackPanel>
                                </Border>
                                <ControlTemplate.Triggers>
                                    <Trigger Property="IsMouseOver" Value="True">
                                        <Setter TargetName="Bg" Property="Background" Value="$accentHover"/>
                                    </Trigger>
                                </ControlTemplate.Triggers>
                            </ControlTemplate>
                        </Button.Template>
                    </Button>

                    <Button Name="ManageWebBtn" Grid.Column="2" Height="42" Cursor="Hand" BorderThickness="0">
                        <Button.Template>
                            <ControlTemplate TargetType="Button">
                                <Border Name="Bg" Background="$cardBg" BorderBrush="$glassBorder" BorderThickness="0.8" CornerRadius="12" Padding="10,0">
                                    <StackPanel Orientation="Horizontal" HorizontalAlignment="Center" VerticalAlignment="Center">
                                        <Viewbox Width="15" Height="15" Margin="0,0,7,0">
                                            <Canvas Width="24" Height="24">
                                                <Path Stroke="$textPrimary" StrokeThickness="1.9" StrokeStartLineCap="Round" StrokeEndLineCap="Round" Data="M12,2 A10,10 0 1 0 12,22 A10,10 0 1 0 12,2 Z M2,12 H22 M12,2 A15,15 0 0 1 12,22 M12,2 A15,15 0 0 0 12,22"/>
                                            </Canvas>
                                        </Viewbox>
                                        <TextBlock Name="ManageWebLabel" Text="Web App" FontSize="12.5" FontWeight="SemiBold" Foreground="$textPrimary" FontFamily="Segoe UI"/>
                                    </StackPanel>
                                </Border>
                                <ControlTemplate.Triggers>
                                    <Trigger Property="IsMouseOver" Value="True">
                                        <Setter TargetName="Bg" Property="Background" Value="$cardHover"/>
                                    </Trigger>
                                </ControlTemplate.Triggers>
                            </ControlTemplate>
                        </Button.Template>
                    </Button>
                </Grid>

                <!-- Save Folder Card -->
                <Border Background="$cardBg" BorderBrush="$glassBorder" BorderThickness="0.8" CornerRadius="13" Padding="11,10" Margin="0,0,0,10">
                    <StackPanel>
                        <Button Name="OpenFolderBtn" Cursor="Hand" BorderThickness="0" HorizontalContentAlignment="Stretch" Background="Transparent">
                            <Button.Template>
                                <ControlTemplate TargetType="Button">
                                    <Border Name="Row" CornerRadius="8" Padding="4,3" Background="Transparent">
                                        <Grid>
                                            <Grid.ColumnDefinitions>
                                                <ColumnDefinition Width="Auto"/>
                                                <ColumnDefinition Width="*"/>
                                                <ColumnDefinition Width="Auto"/>
                                            </Grid.ColumnDefinitions>
                                            <Viewbox Width="16" Height="16" VerticalAlignment="Center" Margin="0,0,9,0">
                                                <Canvas Width="24" Height="24">
                                                    <Path Stroke="$accentColor" StrokeThickness="1.9" StrokeStartLineCap="Round" StrokeEndLineCap="Round" Data="M3,6 A2,2 0 0 1 5,4 H9 L11,7 H19 A2,2 0 0 1 21,9 V18 A2,2 0 0 1 19,20 H5 A2,2 0 0 1 3,18 Z"/>
                                                </Canvas>
                                            </Viewbox>
                                            <StackPanel Grid.Column="1" VerticalAlignment="Center">
                                                <TextBlock Name="SaveFolderTitle" Text="Save Folder" FontSize="11" FontWeight="SemiBold" Foreground="$textSecondary" FontFamily="Segoe UI"/>
                                                <TextBlock Name="SaveFolderPathText" Text="" FontSize="12.5" FontWeight="Medium" Foreground="$textPrimary" FontFamily="Segoe UI" TextTrimming="CharacterEllipsis"/>
                                            </StackPanel>
                                            <TextBlock Grid.Column="2" Text="↗" FontSize="12" Foreground="$textSecondary" VerticalAlignment="Center" Margin="6,0,0,0"/>
                                        </Grid>
                                    </Border>
                                    <ControlTemplate.Triggers>
                                        <Trigger Property="IsMouseOver" Value="True">
                                            <Setter TargetName="Row" Property="Background" Value="$cardHover"/>
                                        </Trigger>
                                    </ControlTemplate.Triggers>
                                </ControlTemplate>
                            </Button.Template>
                        </Button>

                        <Grid Margin="0,8,0,0">
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="6"/>
                                <ColumnDefinition Width="*"/>
                            </Grid.ColumnDefinitions>
                            <Button Name="ChangeFolderBtn" Grid.Column="0" Height="28" Cursor="Hand" BorderThickness="0">
                                <Button.Template>
                                    <ControlTemplate TargetType="Button">
                                        <Border Name="B" Background="$cardBg" CornerRadius="8">
                                            <TextBlock Name="ChangeFolderLabel" Text="Change Folder..." FontSize="11.5" FontWeight="Medium" Foreground="$textPrimary" HorizontalAlignment="Center" VerticalAlignment="Center" FontFamily="Segoe UI"/>
                                        </Border>
                                        <ControlTemplate.Triggers>
                                            <Trigger Property="IsMouseOver" Value="True">
                                                <Setter TargetName="B" Property="Background" Value="$cardHover"/>
                                            </Trigger>
                                        </ControlTemplate.Triggers>
                                    </ControlTemplate>
                                </Button.Template>
                            </Button>
                            <Button Name="ResetFolderBtn" Grid.Column="2" Height="28" Cursor="Hand" BorderThickness="0">
                                <Button.Template>
                                    <ControlTemplate TargetType="Button">
                                        <Border Name="B" Background="$cardBg" CornerRadius="8">
                                            <TextBlock Name="ResetFolderLabel" Text="Downloads Default" FontSize="11.5" FontWeight="Medium" Foreground="$textSecondary" HorizontalAlignment="Center" VerticalAlignment="Center" FontFamily="Segoe UI"/>
                                        </Border>
                                        <ControlTemplate.Triggers>
                                            <Trigger Property="IsMouseOver" Value="True">
                                                <Setter TargetName="B" Property="Background" Value="$cardHover"/>
                                            </Trigger>
                                        </ControlTemplate.Triggers>
                                    </ControlTemplate>
                                </Button.Template>
                            </Button>
                        </Grid>
                    </StackPanel>
                </Border>

                <!-- Settings Toggles & Language Segmented Switch -->
                <Border Background="$cardBg" BorderBrush="$glassBorder" BorderThickness="0.8" CornerRadius="13" Padding="12,8" Margin="0,0,0,10">
                    <StackPanel>
                        <!-- Launch on Startup Toggle -->
                        <Button Name="StartupToggleBtn" Height="36" Cursor="Hand" BorderThickness="0" Background="Transparent" HorizontalContentAlignment="Stretch">
                            <Button.Template>
                                <ControlTemplate TargetType="Button">
                                    <Grid Background="Transparent">
                                        <Grid.ColumnDefinitions>
                                            <ColumnDefinition Width="*"/>
                                            <ColumnDefinition Width="Auto"/>
                                        </Grid.ColumnDefinitions>
                                        <TextBlock Name="StartupLabel" Text="Launch on Startup" FontSize="13" FontWeight="Medium" Foreground="$textPrimary" VerticalAlignment="Center" FontFamily="Segoe UI"/>
                                        <Border Name="StartupTrack" Grid.Column="1" Width="38" Height="22" CornerRadius="11" Background="$toggleOffBg" VerticalAlignment="Center">
                                            <Ellipse Name="StartupKnob" Width="18" Height="18" Fill="White" Margin="2,0" HorizontalAlignment="Left" VerticalAlignment="Center"/>
                                        </Border>
                                    </Grid>
                                </ControlTemplate>
                            </Button.Template>
                        </Button>

                        <Border Height="1" Background="$dividerColor" Margin="0,3"/>

                        <!-- Ask Every Time Toggle -->
                        <Button Name="AskToggleBtn" Height="36" Cursor="Hand" BorderThickness="0" Background="Transparent" HorizontalContentAlignment="Stretch">
                            <Button.Template>
                                <ControlTemplate TargetType="Button">
                                    <Grid Background="Transparent">
                                        <Grid.ColumnDefinitions>
                                            <ColumnDefinition Width="*"/>
                                            <ColumnDefinition Width="Auto"/>
                                        </Grid.ColumnDefinitions>
                                        <TextBlock Name="AskLabel" Text="Ask where to save" FontSize="13" FontWeight="Medium" Foreground="$textPrimary" VerticalAlignment="Center" FontFamily="Segoe UI"/>
                                        <Border Name="AskTrack" Grid.Column="1" Width="38" Height="22" CornerRadius="11" Background="$toggleOffBg" VerticalAlignment="Center">
                                            <Ellipse Name="AskKnob" Width="18" Height="18" Fill="White" Margin="2,0" HorizontalAlignment="Left" VerticalAlignment="Center"/>
                                        </Border>
                                    </Grid>
                                </ControlTemplate>
                            </Button.Template>
                        </Button>

                        <Border Height="1" Background="$dividerColor" Margin="0,3"/>

                        <!-- Language Segmented Control -->
                        <Grid Height="38">
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="Auto"/>
                            </Grid.ColumnDefinitions>
                            <TextBlock Name="LanguageLabel" Text="Language" FontSize="13" FontWeight="Medium" Foreground="$textPrimary" VerticalAlignment="Center" FontFamily="Segoe UI"/>
                            <Border Grid.Column="1" Background="$segBg" CornerRadius="9" Padding="2" VerticalAlignment="Center">
                                <StackPanel Orientation="Horizontal">
                                    <Button Name="LangEnBtn" Width="44" Height="24" Cursor="Hand" BorderThickness="0">
                                        <Button.Template>
                                            <ControlTemplate TargetType="Button">
                                                <Border Name="LangEnBg" Background="$segActiveBg" CornerRadius="7">
                                                    <TextBlock Name="LangEnText" Text="EN" FontSize="11.5" FontWeight="SemiBold" Foreground="$segActiveFg" HorizontalAlignment="Center" VerticalAlignment="Center" FontFamily="Segoe UI"/>
                                                </Border>
                                            </ControlTemplate>
                                        </Button.Template>
                                    </Button>
                                    <Button Name="LangHeBtn" Width="54" Height="24" Cursor="Hand" BorderThickness="0" Margin="2,0,0,0">
                                        <Button.Template>
                                            <ControlTemplate TargetType="Button">
                                                <Border Name="LangHeBg" Background="Transparent" CornerRadius="7">
                                                    <TextBlock Name="LangHeText" Text="עברית" FontSize="11.5" FontWeight="SemiBold" Foreground="$textSecondary" HorizontalAlignment="Center" VerticalAlignment="Center" FontFamily="Segoe UI"/>
                                                </Border>
                                            </ControlTemplate>
                                        </Button.Template>
                                    </Button>
                                </StackPanel>
                            </Border>
                        </Grid>
                    </StackPanel>
                </Border>

                <!-- Footer: Topic chip + Quit -->
                <Grid Margin="2,0,2,0">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="Auto"/>
                    </Grid.ColumnDefinitions>
                    <TextBlock Name="TopicFooterText" Text="" FontSize="11" Foreground="$textSecondary" FontFamily="Consolas, Segoe UI" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
                    <Button Name="QuitBtn" Grid.Column="1" Height="28" Padding="12,0" Cursor="Hand" BorderThickness="0">
                        <Button.Template>
                            <ControlTemplate TargetType="Button">
                                <Border Name="QBg" Background="Transparent" CornerRadius="8" Padding="10,0">
                                    <TextBlock Name="QuitLabel" Text="Quit" FontSize="12" FontWeight="SemiBold" Foreground="$dangerColor" HorizontalAlignment="Center" VerticalAlignment="Center" FontFamily="Segoe UI"/>
                                </Border>
                                <ControlTemplate.Triggers>
                                    <Trigger Property="IsMouseOver" Value="True">
                                        <Setter TargetName="QBg" Property="Background" Value="$dangerTint"/>
                                    </Trigger>
                                </ControlTemplate.Triggers>
                            </ControlTemplate>
                        </Button.Template>
                    </Button>
                </Grid>
            </StackPanel>
        </Border>
    </Grid>
</Window>
"@

    $xmlReader = [System.Xml.XmlReader]::Create([System.IO.StringReader]::new($xaml))
    $win = [System.Windows.Markup.XamlReader]::Load($xmlReader)
    $script:trayWindow = $win

    $bc = New-Object System.Windows.Media.BrushConverter
    $win.FindName("DeviceNameText").Text = if ($script:config.DeviceName) { $script:config.DeviceName } else { $env:COMPUTERNAME }
    $win.FindName("TopicFooterText").Text = if ($script:config.Topic) { $script:config.Topic } else { "not configured" }

    $script:trayCtx = @{
        Win                = $win
        AnchorPoint        = $AnchorPoint
        ListenerScriptPath = $ListenerScriptPath
        StartupEnabled     = (Test-AeroDropStartupEnabled)
        SuccessBrush       = $bc.ConvertFromString($successColor)
        SuccessTintBr      = $bc.ConvertFromString($successTint)
        WarnBrush          = $bc.ConvertFromString($warnColor)
        WarnTintBr         = $bc.ConvertFromString($warnTint)
        ToggleOffBrush     = $bc.ConvertFromString($toggleOffBg)
        SegActiveBrush     = $bc.ConvertFromString($segActiveBg)
        SegActiveText      = $bc.ConvertFromString($segActiveFg)
        SegIdleText        = $bc.ConvertFromString($textSecondary)
        TransparentBr      = [System.Windows.Media.Brushes]::Transparent
        SendFilesBtn       = $win.FindName("SendFilesBtn")
        ManageWebBtn       = $win.FindName("ManageWebBtn")
        OpenFolderBtn      = $win.FindName("OpenFolderBtn")
        ChangeFolderBtn    = $win.FindName("ChangeFolderBtn")
        ResetFolderBtn     = $win.FindName("ResetFolderBtn")
        StartupToggleBtn   = $win.FindName("StartupToggleBtn")
        AskToggleBtn       = $win.FindName("AskToggleBtn")
        LangEnBtn          = $win.FindName("LangEnBtn")
        LangHeBtn          = $win.FindName("LangHeBtn")
        QuitBtn            = $win.FindName("QuitBtn")
        StatusBadge        = $win.FindName("StatusBadge")
        StatusDot          = $win.FindName("StatusDot")
        StatusBadgeText    = $win.FindName("StatusBadgeText")
        LanguageLabel      = $win.FindName("LanguageLabel")
        OnSendFiles        = $OnSendFiles
        OnManageWeb        = $OnManageWeb
        OnChangeFolder     = $OnChangeFolder
        OnResetFolder      = $OnResetFolder
        OnOpenFolder       = $OnOpenFolder
        OnLanguageChanged  = $OnLanguageChanged
        OnQuit             = $OnQuit
    }

    $script:trayCtx.Refresh = {
        $c = $script:trayCtx
        if (-not $c) { return }
        $isHe = ($script:config.Language -eq "he")

        $sendLbl  = $c.SendFilesBtn.Template.FindName("SendFilesLabel", $c.SendFilesBtn)
        $webLbl   = $c.ManageWebBtn.Template.FindName("ManageWebLabel", $c.ManageWebBtn)
        $dirTitle = $c.OpenFolderBtn.Template.FindName("SaveFolderTitle", $c.OpenFolderBtn)
        $dirPath  = $c.OpenFolderBtn.Template.FindName("SaveFolderPathText", $c.OpenFolderBtn)
        $chgLbl   = $c.ChangeFolderBtn.Template.FindName("ChangeFolderLabel", $c.ChangeFolderBtn)
        $rstLbl   = $c.ResetFolderBtn.Template.FindName("ResetFolderLabel", $c.ResetFolderBtn)
        $stLbl    = $c.StartupToggleBtn.Template.FindName("StartupLabel", $c.StartupToggleBtn)
        $askLbl   = $c.AskToggleBtn.Template.FindName("AskLabel", $c.AskToggleBtn)
        $quitLbl  = $c.QuitBtn.Template.FindName("QuitLabel", $c.QuitBtn)

        if ($sendLbl)         { $sendLbl.Text  = if ($isHe) { "שלח קבצים..." } else { "Send Files" } }
        if ($webLbl)          { $webLbl.Text   = if ($isHe) { "מכשירים (Web)" } else { "Web App" } }
        if ($dirTitle)        { $dirTitle.Text = if ($isHe) { "תיקיית שמירה" } else { "Save Folder" } }
        if ($dirPath)         { $dirPath.Text  = if ($script:config.SaveDirectory) { $script:config.SaveDirectory } else { $defaultDownloads } }
        if ($chgLbl)          { $chgLbl.Text   = if ($isHe) { "שנה תיקייה..." } else { "Change..." } }
        if ($rstLbl)          { $rstLbl.Text   = if ($isHe) { "ברירת מחדל" } else { "Downloads" } }
        if ($stLbl)           { $stLbl.Text    = if ($isHe) { "הפעל בעליית המחשב" } else { "Launch on Startup" } }
        if ($askLbl)          { $askLbl.Text   = if ($isHe) { "שאל מיקום לכל קובץ" } else { "Ask where to save" } }
        if ($c.LanguageLabel) { $c.LanguageLabel.Text = if ($isHe) { "שפה / Language" } else { "Language" } }
        if ($quitLbl)         { $quitLbl.Text  = if ($isHe) { "יציאה" } else { "Quit" } }

        if (-not $script:config.ServerUrl -or -not $script:config.Topic -or -not $script:config.ApiKey) {
            $c.StatusBadge.Background = $c.WarnTintBr
            $c.StatusDot.Fill = $c.WarnBrush
            $c.StatusBadgeText.Foreground = $c.WarnBrush
            $c.StatusBadgeText.Text = if ($isHe) { "לא מוגדר" } else { "Setup Needed" }
        } elseif ($script:lastStatusRaw -eq "connected") {
            $c.StatusBadge.Background = $c.SuccessTintBr
            $c.StatusDot.Fill = $c.SuccessBrush
            $c.StatusBadgeText.Foreground = $c.SuccessBrush
            $c.StatusBadgeText.Text = if ($isHe) { "מחובר" } else { "Connected" }
        } elseif ($script:lastStatusRaw -eq "connecting" -or $script:lastStatusRaw -eq "resuming") {
            $c.StatusBadge.Background = $c.WarnTintBr
            $c.StatusDot.Fill = $c.WarnBrush
            $c.StatusBadgeText.Foreground = $c.WarnBrush
            $c.StatusBadgeText.Text = if ($isHe) { "מתחבר" } else { "Connecting" }
        } else {
            $c.StatusBadge.Background = $c.WarnTintBr
            $c.StatusDot.Fill = $c.WarnBrush
            $c.StatusBadgeText.Foreground = $c.WarnBrush
            $c.StatusBadgeText.Text = if ($isHe) { "ממתין" } else { "Standby" }
        }

        $stTrack = $c.StartupToggleBtn.Template.FindName("StartupTrack", $c.StartupToggleBtn)
        $stKnob  = $c.StartupToggleBtn.Template.FindName("StartupKnob", $c.StartupToggleBtn)
        if ($stTrack -and $stKnob) {
            $stTrack.Background = if ($c.StartupEnabled) { $c.SuccessBrush } else { $c.ToggleOffBrush }
            $stKnob.HorizontalAlignment = if ($c.StartupEnabled) { [System.Windows.HorizontalAlignment]::Right } else { [System.Windows.HorizontalAlignment]::Left }
        }

        $akTrack = $c.AskToggleBtn.Template.FindName("AskTrack", $c.AskToggleBtn)
        $akKnob  = $c.AskToggleBtn.Template.FindName("AskKnob", $c.AskToggleBtn)
        $isAsk   = [bool]$script:config.AskEveryTime
        if ($akTrack -and $akKnob) {
            $akTrack.Background = if ($isAsk) { $c.SuccessBrush } else { $c.ToggleOffBrush }
            $akKnob.HorizontalAlignment = if ($isAsk) { [System.Windows.HorizontalAlignment]::Right } else { [System.Windows.HorizontalAlignment]::Left }
        }

        $enBg  = $c.LangEnBtn.Template.FindName("LangEnBg", $c.LangEnBtn)
        $enTxt = $c.LangEnBtn.Template.FindName("LangEnText", $c.LangEnBtn)
        $heBg  = $c.LangHeBtn.Template.FindName("LangHeBg", $c.LangHeBtn)
        $heTxt = $c.LangHeBtn.Template.FindName("LangHeText", $c.LangHeBtn)
        if ($enBg -and $heBg -and $enTxt -and $heTxt) {
            if ($isHe) {
                $enBg.Background = $c.TransparentBr
                $enTxt.Foreground = $c.SegIdleText
                $heBg.Background = $c.SegActiveBrush
                $heTxt.Foreground = $c.SegActiveText
            } else {
                $enBg.Background = $c.SegActiveBrush
                $enTxt.Foreground = $c.SegActiveText
                $heBg.Background = $c.TransparentBr
                $heTxt.Foreground = $c.SegIdleText
            }
        }
    }

    $script:trayCtx.SendFilesBtn.Add_Click({
        $cb = $script:trayCtx.OnSendFiles
        Close-AeroDropTrayMenu
        [System.Windows.Forms.Application]::DoEvents()
        if ($cb) { & $cb }
    })

    $script:trayCtx.ManageWebBtn.Add_Click({
        $cb = $script:trayCtx.OnManageWeb
        Close-AeroDropTrayMenu
        if ($cb) { & $cb }
    })

    $script:trayCtx.OpenFolderBtn.Add_Click({
        $cb = $script:trayCtx.OnOpenFolder
        Close-AeroDropTrayMenu
        if ($cb) { & $cb }
    })

    $script:trayCtx.ChangeFolderBtn.Add_Click({
        $cb = $script:trayCtx.OnChangeFolder
        Close-AeroDropTrayMenu
        [System.Windows.Forms.Application]::DoEvents()
        if ($cb) { & $cb }
    })

    $script:trayCtx.ResetFolderBtn.Add_Click({
        $c = $script:trayCtx
        if ($c -and $c.OnResetFolder) { & $c.OnResetFolder }
        if ($c -and $c.Refresh) { & $c.Refresh }
    })

    $script:trayCtx.StartupToggleBtn.Add_Click({
        $c = $script:trayCtx
        if (-not $c) { return }
        $targetState = -not $c.StartupEnabled
        if (Set-AeroDropStartupEnabled -enabled $targetState -listenerScriptPath $c.ListenerScriptPath) {
            $c.StartupEnabled = $targetState
        }
        & $c.Refresh
    })

    $script:trayCtx.AskToggleBtn.Add_Click({
        $c = $script:trayCtx
        if (-not $c) { return }
        $script:config.AskEveryTime = -not [bool]$script:config.AskEveryTime
        Save-Config
        & $c.Refresh
    })

    $script:trayCtx.LangEnBtn.Add_Click({
        $c = $script:trayCtx
        if (-not $c) { return }
        $script:config.Language = "en"
        Save-Config
        if ($c.OnLanguageChanged) { & $c.OnLanguageChanged }
        & $c.Refresh
    })

    $script:trayCtx.LangHeBtn.Add_Click({
        $c = $script:trayCtx
        if (-not $c) { return }
        $script:config.Language = "he"
        Save-Config
        if ($c.OnLanguageChanged) { & $c.OnLanguageChanged }
        & $c.Refresh
    })

    $script:trayCtx.QuitBtn.Add_Click({
        $cb = $script:trayCtx.OnQuit
        Close-AeroDropTrayMenu
        if ($cb) { & $cb }
    })

    $win.Add_KeyDown({
        param($s, $e)
        if ($e.Key -eq [System.Windows.Input.Key]::Escape) {
            Close-AeroDropTrayMenu
            $script:trayLastClosedUtc = [DateTime]::UtcNow
        }
    })

    $win.Add_Deactivated({
        Close-AeroDropTrayMenu
        $script:trayLastClosedUtc = [DateTime]::UtcNow
    })

    $win.Add_Loaded({
        $c = $script:trayCtx
        if (-not $c) { return }
        $wObj = $c.Win
        & $c.Refresh

        $src = [System.Windows.PresentationSource]::FromVisual($wObj)
        $dpiX = if ($src -and $src.CompositionTarget) { $src.CompositionTarget.TransformToDevice.M11 } else { 1.0 }
        $dpiY = if ($src -and $src.CompositionTarget) { $src.CompositionTarget.TransformToDevice.M22 } else { 1.0 }

        $screen = [System.Windows.Forms.Screen]::FromPoint($c.AnchorPoint)
        $wa = $screen.WorkingArea
        $waLeft   = $wa.Left / $dpiX
        $waTop    = $wa.Top / $dpiY
        $waRight  = $wa.Right / $dpiX
        $waBottom = $wa.Bottom / $dpiY
        $curX = $c.AnchorPoint.X / $dpiX
        $curY = $c.AnchorPoint.Y / $dpiY

        $w = $wObj.ActualWidth
        $h = $wObj.ActualHeight

        $left = $curX - ($w / 2.0)
        $top  = $curY - $h + 6

        if (($left + $w) -gt ($waRight - 4))  { $left = $waRight - $w - 4 }
        if ($left -lt ($waLeft + 4))          { $left = $waLeft + 4 }
        if (($top + $h) -gt ($waBottom - 4))  { $top = $waBottom - $h - 4 }
        if ($top -lt ($waTop + 4))            { $top = $waTop + 4 }

        $wObj.Left = $left
        $wObj.Top  = $top

        $popIn = $wObj.Resources["PopIn"]
        if ($popIn) { $popIn.Begin($wObj) }

        try {
            $hwnd = (New-Object System.Windows.Interop.WindowInteropHelper $wObj).Handle
            if ($hwnd -ne [IntPtr]::Zero) {
                [AeroDropTrayWin32]::SetForegroundWindow($hwnd) | Out-Null
            }
        } catch {}
    })

    $win.Show()
    $win.Activate() | Out-Null
}
