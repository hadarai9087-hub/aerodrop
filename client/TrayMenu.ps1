# TrayMenu.ps1
# Crisp Apple / Win11 Acrylic Tray Popover for AeroDrop

$script:trayWindow = $null
$script:trayLastClosedUtc = [DateTime]::MinValue
$script:trayCtx = $null

if (-not ("AeroDropTrayWin32" -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class AeroDropTrayWin32
{
    [StructLayout(LayoutKind.Sequential)]
    public struct POINT { public int X; public int Y; }

    [StructLayout(LayoutKind.Sequential)]
    public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }

    [StructLayout(LayoutKind.Sequential)]
    public struct APPBARDATA
    {
        public int cbSize;
        public IntPtr hWnd;
        public int uCallbackMessage;
        public int uEdge;
        public RECT rc;
        public IntPtr lParam;
    }

    [DllImport("user32.dll")]
    public static extern bool SetForegroundWindow(IntPtr hWnd);

    [DllImport("user32.dll")]
    public static extern IntPtr MonitorFromPoint(POINT pt, int dwFlags);

    [DllImport("shcore.dll")]
    public static extern int GetDpiForMonitor(IntPtr hmonitor, int dpiType, out uint dpiX, out uint dpiY);

    [DllImport("shell32.dll")]
    public static extern IntPtr SHAppBarMessage(int dwMessage, ref APPBARDATA pData);

    [DllImport("dwmapi.dll")]
    public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);

    public static double GetDpiScaleForPoint(int x, int y)
    {
        try
        {
            var pt = new POINT { X = x, Y = y };
            IntPtr mon = MonitorFromPoint(pt, 2); // MONITOR_DEFAULTTONEAREST
            if (mon != IntPtr.Zero)
            {
                uint dx, dy;
                if (GetDpiForMonitor(mon, 0, out dx, out dy) == 0 && dx > 0)
                {
                    return dx / 96.0;
                }
            }
        }
        catch {}
        return 1.0;
    }

    public static bool TryGetTaskbar(out RECT rect, out int edge)
    {
        var abd = new APPBARDATA();
        abd.cbSize = Marshal.SizeOf(typeof(APPBARDATA));
        IntPtr res = SHAppBarMessage(5, ref abd); // ABM_GETTASKBARPOS
        rect = abd.rc;
        edge = abd.uEdge;
        return res != IntPtr.Zero;
    }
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

function Get-AeroDropDirShort([string]$path) {
    if (-not $path) { return "Downloads" }
    $leaf = Split-Path $path -Leaf
    if ([string]::IsNullOrWhiteSpace($leaf)) { return $path }
    return $leaf
}

function Resolve-TrayMenuBounds {
    param(
        [System.Drawing.Point]$AnchorPoint,
        [double]$WinW,
        [double]$WinH
    )

    $dpiScale = [AeroDropTrayWin32]::GetDpiScaleForPoint($AnchorPoint.X, $AnchorPoint.Y)
    $screen = [System.Windows.Forms.Screen]::FromPoint($AnchorPoint)
    $wa = $screen.WorkingArea
    $bd = $screen.Bounds
    $waLeft   = $wa.Left / $dpiScale
    $waTop    = $wa.Top / $dpiScale
    $waRight  = $wa.Right / $dpiScale
    $waBottom = $wa.Bottom / $dpiScale
    $curX     = $AnchorPoint.X / $dpiScale
    $curY     = $AnchorPoint.Y / $dpiScale

    # Reliable taskbar edge detection comparing Screen.Bounds vs WorkingArea (works even when SHAppBarMessage fails)
    $tbBottom = ($wa.Bottom -lt $bd.Bottom)
    $tbTop    = ($wa.Top -gt $bd.Top)
    $tbLeft   = ($wa.Left -gt $bd.Left)
    $tbRight  = ($wa.Right -lt $bd.Right)
    if (-not ($tbBottom -or $tbTop -or $tbLeft -or $tbRight)) { $tbBottom = $true }

    $margin = 10.0
    $isRightHalf = ($curX -ge ($waLeft + (($waRight - $waLeft) / 2.0)))

    if ($tbTop) {
        $inTaskbar = ($AnchorPoint.Y -le $wa.Top)
        $left = if ($inTaskbar) { $curX - ($WinW / 2.0) } elseif ($isRightHalf) { $waRight - $WinW - $margin } else { $waLeft + $margin }
        $top  = $waTop + $margin
    } elseif ($tbLeft) {
        $left = $waLeft + $margin
        $top  = $waBottom - $WinH - $margin
    } elseif ($tbRight) {
        $left = $waRight - $WinW - $margin
        $top  = $waBottom - $WinH - $margin
    } else {
        # Bottom taskbar: pinned tray icons align horizontally to cursor X; overflow flyout anchors cleanly at tray corner
        $inTaskbar = ($AnchorPoint.Y -ge $wa.Bottom)
        $left = if ($inTaskbar) { $curX - ($WinW / 2.0) } elseif ($isRightHalf) { $waRight - $WinW - $margin } else { $waLeft + $margin }
        $top  = $waBottom - $WinH - $margin
    }

    if (($left + $WinW) -gt ($waRight - $margin)) { $left = $waRight - $WinW - $margin }
    if ($left -lt ($waLeft + $margin))            { $left = $waLeft + $margin }
    if (($top + $WinH) -gt ($waBottom - $margin)) { $top = $waBottom - $WinH - $margin }
    if ($top -lt ($waTop + $margin))              { $top = $waTop + $margin }

    return @{ Left = $left; Top = $top }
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

    $winBuild = [Environment]::OSVersion.Version.Build
    $useNativeWin11Acrylic = ($winBuild -ge 22621)

    $menuWidth = 268.0
    $surfaceBg     = if ($useNativeWin11Acrylic) {
        if ($isLight) { "#CCFFFFFF" } else { "#CC16161A" }
    } else {
        if ($isLight) { "#F7F8F8FA" } else { "#F718181C" }
    }
    $surfaceBorder = if ($isLight) { "#20000000" } else { "#24FFFFFF" }
    $rowHover      = if ($isLight) { "#0E000000" } else { "#18FFFFFF" }
    $dividerColor  = if ($isLight) { "#14000000" } else { "#1CFFFFFF" }
    $textPrimary   = if ($isLight) { "#1D1D1F" } else { "#F5F5F7" }
    $textSecondary = if ($isLight) { "#55555C" } else { "#AEAEB2" }
    $textQuit      = if ($isLight) { "#3A3A3C" } else { "#D1D1D6" }
    $accentColor   = if ($isLight) { "#0066DC" } else { "#3B9BFF" }
    $switchOnBg    = if ($isLight) { "#0066DC" } else { "#0A84FF" }
    $successColor  = if ($isLight) { "#1F8438" } else { "#30D158" }
    $warnColor     = if ($isLight) { "#B25000" } else { "#FF9F0A" }
    $dangerColor   = if ($isLight) { "#D70015" } else { "#FF453A" }
    $dangerHover   = if ($isLight) { "#14D70015" } else { "#22FF453A" }
    $toggleOffBg   = if ($isLight) { "#30000000" } else { "#424247" }
    $pillBg        = if ($isLight) { "#10000000" } else { "#16FFFFFF" }
    $pillActiveBg  = if ($isLight) { "#FFFFFFFF" } else { "#30FFFFFF" }

    $chromeBlock = if ($useNativeWin11Acrylic) {
        @"
    <WindowChrome.WindowChrome>
        <WindowChrome CaptionHeight="0" GlassFrameThickness="-1" ResizeBorderThickness="0"/>
    </WindowChrome.WindowChrome>
"@
    } else { "" }

    $allowsTrans = if ($useNativeWin11Acrylic) { "False" } else { "True" }
    $outerMargin = if ($useNativeWin11Acrylic) { "0" } else { "10" }
    $outerRadius = if ($useNativeWin11Acrylic) { "0" } else { "12" }
    $totalWinW   = if ($useNativeWin11Acrylic) { $menuWidth } else { $menuWidth + 20 }

    $shadowLayer = if (-not $useNativeWin11Acrylic) {
        @"
        <Border Background="$surfaceBg" CornerRadius="12" SnapsToDevicePixels="True">
            <Border.Effect>
                <DropShadowEffect BlurRadius="18" ShadowDepth="3" Opacity="0.34" Color="#000000"/>
            </Border.Effect>
        </Border>
"@
    } else { "" }

    $xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="AeroDrop" Width="$totalWinW" SizeToContent="Height"
        WindowStyle="None" AllowsTransparency="$allowsTrans" Background="Transparent"
        Topmost="True" ShowInTaskbar="False" WindowStartupLocation="Manual" ResizeMode="NoResize"
        TextOptions.TextFormattingMode="Display" TextOptions.TextRenderingMode="ClearType"
        UseLayoutRounding="True" SnapsToDevicePixels="True">
$chromeBlock
    <Grid Name="RootGrid" Margin="$outerMargin">
$shadowLayer
        <Border Background="$surfaceBg" BorderBrush="$surfaceBorder" BorderThickness="1" CornerRadius="$outerRadius">
            <StackPanel Name="ContentStack">
                <!-- Header -->
                <Grid Margin="13,11,13,10">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="Auto"/>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="Auto"/>
                    </Grid.ColumnDefinitions>

                    <Border Width="28" Height="28" CornerRadius="7" VerticalAlignment="Center">
                        <Border.Background>
                            <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
                                <GradientStop Color="#0A84FF" Offset="0"/>
                                <GradientStop Color="#0055D4" Offset="1"/>
                            </LinearGradientBrush>
                        </Border.Background>
                        <Viewbox Width="18" Height="18" HorizontalAlignment="Center" VerticalAlignment="Center">
                            <Canvas Width="32" Height="32">
                                <Ellipse Canvas.Left="13.8" Canvas.Top="18.2" Width="4.4" Height="4.4" Fill="White"/>
                                <Path Stroke="White" StrokeThickness="2.5" StrokeStartLineCap="Round" StrokeEndLineCap="Round" Data="M11.4,17.2 A5.8,5.8 0 0 1 20.6,17.2"/>
                                <Path Stroke="White" StrokeThickness="2.5" StrokeStartLineCap="Round" StrokeEndLineCap="Round" Data="M7.9,13.9 A10.5,10.5 0 0 1 24.1,13.9"/>
                                <Path Stroke="White" StrokeThickness="2.5" Opacity="0.82" StrokeStartLineCap="Round" StrokeEndLineCap="Round" Data="M4.6,10.6 A15,15 0 0 1 27.4,10.6"/>
                            </Canvas>
                        </Viewbox>
                    </Border>

                    <StackPanel Grid.Column="1" Margin="10,0,8,0" VerticalAlignment="Center">
                        <TextBlock Text="AeroDrop" FontSize="13.5" FontWeight="SemiBold" Foreground="$textPrimary" FontFamily="Segoe UI Variable Text, Segoe UI"/>
                        <TextBlock Name="DeviceNameText" Text="" FontSize="11.5" Foreground="$textSecondary" FontFamily="Segoe UI" TextTrimming="CharacterEllipsis"/>
                    </StackPanel>

                    <StackPanel Grid.Column="2" Orientation="Horizontal" VerticalAlignment="Center">
                        <Ellipse Name="StatusDot" Width="6" Height="6" Fill="$successColor" VerticalAlignment="Center" Margin="0,1,5,0"/>
                        <TextBlock Name="StatusBadgeText" Text="Connected" FontSize="11.5" Foreground="$textSecondary" FontFamily="Segoe UI" VerticalAlignment="Center"/>
                    </StackPanel>
                </Grid>

                <Border Height="1" Background="$dividerColor"/>

                <!-- Primary Menu Actions -->
                <StackPanel Margin="5,5">
                    <Button Name="SendFilesBtn" Height="32" Cursor="Hand" BorderThickness="0" HorizontalContentAlignment="Stretch" Background="Transparent">
                        <Button.Template>
                            <ControlTemplate TargetType="Button">
                                <Border Name="RowBg" CornerRadius="6" Padding="9,0" Background="Transparent">
                                    <Grid>
                                        <Grid.ColumnDefinitions>
                                            <ColumnDefinition Width="22"/>
                                            <ColumnDefinition Width="*"/>
                                        </Grid.ColumnDefinitions>
                                        <Viewbox Width="14" Height="14" HorizontalAlignment="Left" VerticalAlignment="Center">
                                            <Canvas Width="24" Height="24">
                                                <Path Stroke="$accentColor" StrokeThickness="2.1" StrokeStartLineCap="Round" StrokeEndLineCap="Round" Data="M12,17 V4 M7,9 L12,4 L17,9 M4,17 V19 A2,2 0 0 0 6,21 H18 A2,2 0 0 0 20,19 V17"/>
                                            </Canvas>
                                        </Viewbox>
                                        <TextBlock Name="SendFilesLabel" Grid.Column="1" Text="Send Files..." FontSize="13" FontWeight="SemiBold" Foreground="$textPrimary" VerticalAlignment="Center" FontFamily="Segoe UI"/>
                                    </Grid>
                                </Border>
                                <ControlTemplate.Triggers>
                                    <Trigger Property="IsMouseOver" Value="True">
                                        <Setter TargetName="RowBg" Property="Background" Value="$rowHover"/>
                                    </Trigger>
                                </ControlTemplate.Triggers>
                            </ControlTemplate>
                        </Button.Template>
                    </Button>

                    <Button Name="ManageWebBtn" Height="32" Cursor="Hand" BorderThickness="0" HorizontalContentAlignment="Stretch" Background="Transparent">
                        <Button.Template>
                            <ControlTemplate TargetType="Button">
                                <Border Name="RowBg" CornerRadius="6" Padding="9,0" Background="Transparent">
                                    <Grid>
                                        <Grid.ColumnDefinitions>
                                            <ColumnDefinition Width="22"/>
                                            <ColumnDefinition Width="*"/>
                                        </Grid.ColumnDefinitions>
                                        <Viewbox Width="14" Height="14" HorizontalAlignment="Left" VerticalAlignment="Center">
                                            <Canvas Width="24" Height="24">
                                                <Path Stroke="$textSecondary" StrokeThickness="1.8" StrokeStartLineCap="Round" StrokeEndLineCap="Round" Data="M12,2 A10,10 0 1 0 12,22 A10,10 0 1 0 12,2 Z M2,12 H22 M12,2 A15,15 0 0 1 12,22 M12,2 A15,15 0 0 0 12,22"/>
                                            </Canvas>
                                        </Viewbox>
                                        <TextBlock Name="ManageWebLabel" Grid.Column="1" Text="Manage Devices" FontSize="13" Foreground="$textPrimary" VerticalAlignment="Center" FontFamily="Segoe UI"/>
                                    </Grid>
                                </Border>
                                <ControlTemplate.Triggers>
                                    <Trigger Property="IsMouseOver" Value="True">
                                        <Setter TargetName="RowBg" Property="Background" Value="$rowHover"/>
                                    </Trigger>
                                </ControlTemplate.Triggers>
                            </ControlTemplate>
                        </Button.Template>
                    </Button>

                    <Button Name="OpenFolderBtn" Height="32" Cursor="Hand" BorderThickness="0" HorizontalContentAlignment="Stretch" Background="Transparent">
                        <Button.Template>
                            <ControlTemplate TargetType="Button">
                                <Border Name="RowBg" CornerRadius="6" Padding="9,0" Background="Transparent">
                                    <Grid>
                                        <Grid.ColumnDefinitions>
                                            <ColumnDefinition Width="22"/>
                                            <ColumnDefinition Width="*"/>
                                            <ColumnDefinition Width="Auto"/>
                                        </Grid.ColumnDefinitions>
                                        <Viewbox Width="14" Height="14" HorizontalAlignment="Left" VerticalAlignment="Center">
                                            <Canvas Width="24" Height="24">
                                                <Path Stroke="$textSecondary" StrokeThickness="1.8" StrokeStartLineCap="Round" StrokeEndLineCap="Round" Data="M3,6 A2,2 0 0 1 5,4 H9 L11,7 H19 A2,2 0 0 1 21,9 V18 A2,2 0 0 1 19,20 H5 A2,2 0 0 1 3,18 Z"/>
                                            </Canvas>
                                        </Viewbox>
                                        <TextBlock Name="OpenFolderLabel" Grid.Column="1" Text="Open Save Folder" FontSize="13" Foreground="$textPrimary" VerticalAlignment="Center" FontFamily="Segoe UI"/>
                                        <TextBlock Name="SaveFolderLeafText" Grid.Column="2" Text="Downloads" FontSize="11.5" Foreground="$textSecondary" VerticalAlignment="Center" MaxWidth="82" TextTrimming="CharacterEllipsis" FontFamily="Segoe UI"/>
                                    </Grid>
                                </Border>
                                <ControlTemplate.Triggers>
                                    <Trigger Property="IsMouseOver" Value="True">
                                        <Setter TargetName="RowBg" Property="Background" Value="$rowHover"/>
                                    </Trigger>
                                </ControlTemplate.Triggers>
                            </ControlTemplate>
                        </Button.Template>
                    </Button>

                    <Grid>
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="Auto"/>
                        </Grid.ColumnDefinitions>
                        <Button Name="ChangeFolderBtn" Grid.Column="0" Height="32" Cursor="Hand" BorderThickness="0" HorizontalContentAlignment="Stretch" Background="Transparent">
                            <Button.Template>
                                <ControlTemplate TargetType="Button">
                                    <Border Name="RowBg" CornerRadius="6" Padding="9,0" Background="Transparent">
                                        <Grid>
                                            <Grid.ColumnDefinitions>
                                                <ColumnDefinition Width="22"/>
                                                <ColumnDefinition Width="*"/>
                                            </Grid.ColumnDefinitions>
                                            <Viewbox Width="14" Height="14" HorizontalAlignment="Left" VerticalAlignment="Center">
                                                <Canvas Width="24" Height="24">
                                                    <Path Stroke="$textSecondary" StrokeThickness="1.8" StrokeStartLineCap="Round" StrokeEndLineCap="Round" Data="M4,21 V14 M4,10 V3 M12,21 V12 M12,8 V3 M20,21 V16 M20,12 V3 M2,14 H6 M10,8 H14 M18,16 H22"/>
                                                </Canvas>
                                            </Viewbox>
                                            <TextBlock Name="ChangeFolderLabel" Grid.Column="1" Text="Change Save Folder..." FontSize="13" Foreground="$textPrimary" VerticalAlignment="Center" FontFamily="Segoe UI"/>
                                        </Grid>
                                    </Border>
                                    <ControlTemplate.Triggers>
                                        <Trigger Property="IsMouseOver" Value="True">
                                            <Setter TargetName="RowBg" Property="Background" Value="$rowHover"/>
                                        </Trigger>
                                    </ControlTemplate.Triggers>
                                </ControlTemplate>
                            </Button.Template>
                        </Button>
                        <Button Name="ResetFolderBtn" Grid.Column="1" Height="26" Margin="2,0,4,0" Cursor="Hand" BorderThickness="0" Visibility="Collapsed">
                            <Button.Template>
                                <ControlTemplate TargetType="Button">
                                    <Border Name="Rbg" CornerRadius="5" Padding="7,0" Background="Transparent">
                                        <TextBlock Name="ResetFolderLabel" Text="Reset" FontSize="11.5" Foreground="$accentColor" VerticalAlignment="Center" FontFamily="Segoe UI"/>
                                    </Border>
                                    <ControlTemplate.Triggers>
                                        <Trigger Property="IsMouseOver" Value="True">
                                            <Setter TargetName="Rbg" Property="Background" Value="$rowHover"/>
                                        </Trigger>
                                    </ControlTemplate.Triggers>
                                </ControlTemplate>
                            </Button.Template>
                        </Button>
                    </Grid>
                </StackPanel>

                <Border Height="1" Background="$dividerColor"/>

                <!-- Preferences -->
                <StackPanel Margin="5,5">
                    <Button Name="StartupToggleBtn" Height="32" Cursor="Hand" BorderThickness="0" HorizontalContentAlignment="Stretch" Background="Transparent">
                        <Button.Template>
                            <ControlTemplate TargetType="Button">
                                <Border Name="RowBg" CornerRadius="6" Padding="9,0" Background="Transparent">
                                    <Grid>
                                        <Grid.ColumnDefinitions>
                                            <ColumnDefinition Width="*"/>
                                            <ColumnDefinition Width="Auto"/>
                                        </Grid.ColumnDefinitions>
                                        <TextBlock Name="StartupLabel" Text="Launch at Startup" FontSize="12.5" Foreground="$textPrimary" VerticalAlignment="Center" FontFamily="Segoe UI"/>
                                        <Border Name="StartupTrack" Grid.Column="1" Width="30" Height="17" CornerRadius="8.5" Background="$toggleOffBg" VerticalAlignment="Center" FlowDirection="LeftToRight">
                                            <Ellipse Name="StartupKnob" Width="13" Height="13" Fill="White" Margin="2,0" HorizontalAlignment="Left" VerticalAlignment="Center"/>
                                        </Border>
                                    </Grid>
                                </Border>
                                <ControlTemplate.Triggers>
                                    <Trigger Property="IsMouseOver" Value="True">
                                        <Setter TargetName="RowBg" Property="Background" Value="$rowHover"/>
                                    </Trigger>
                                </ControlTemplate.Triggers>
                            </ControlTemplate>
                        </Button.Template>
                    </Button>

                    <Button Name="AskToggleBtn" Height="32" Cursor="Hand" BorderThickness="0" HorizontalContentAlignment="Stretch" Background="Transparent">
                        <Button.Template>
                            <ControlTemplate TargetType="Button">
                                <Border Name="RowBg" CornerRadius="6" Padding="9,0" Background="Transparent">
                                    <Grid>
                                        <Grid.ColumnDefinitions>
                                            <ColumnDefinition Width="*"/>
                                            <ColumnDefinition Width="Auto"/>
                                        </Grid.ColumnDefinitions>
                                        <TextBlock Name="AskLabel" Text="Ask Where to Save" FontSize="12.5" Foreground="$textPrimary" VerticalAlignment="Center" FontFamily="Segoe UI"/>
                                        <Border Name="AskTrack" Grid.Column="1" Width="30" Height="17" CornerRadius="8.5" Background="$toggleOffBg" VerticalAlignment="Center" FlowDirection="LeftToRight">
                                            <Ellipse Name="AskKnob" Width="13" Height="13" Fill="White" Margin="2,0" HorizontalAlignment="Left" VerticalAlignment="Center"/>
                                        </Border>
                                    </Grid>
                                </Border>
                                <ControlTemplate.Triggers>
                                    <Trigger Property="IsMouseOver" Value="True">
                                        <Setter TargetName="RowBg" Property="Background" Value="$rowHover"/>
                                    </Trigger>
                                </ControlTemplate.Triggers>
                            </ControlTemplate>
                        </Button.Template>
                    </Button>

                    <Grid Height="32" Margin="9,0,9,0">
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="Auto"/>
                        </Grid.ColumnDefinitions>
                        <TextBlock Name="LanguageLabel" Text="Language" FontSize="12.5" Foreground="$textPrimary" VerticalAlignment="Center" FontFamily="Segoe UI"/>
                        <Border Grid.Column="1" Background="$pillBg" CornerRadius="6" Padding="2" VerticalAlignment="Center" FlowDirection="LeftToRight">
                            <StackPanel Orientation="Horizontal">
                                <Button Name="LangEnBtn" Width="34" Height="20" Cursor="Hand" BorderThickness="0">
                                    <Button.Template>
                                        <ControlTemplate TargetType="Button">
                                            <Border Name="LangEnBg" Background="$pillActiveBg" CornerRadius="4.5">
                                                <TextBlock Name="LangEnText" Text="EN" FontSize="11" FontWeight="SemiBold" Foreground="$textPrimary" HorizontalAlignment="Center" VerticalAlignment="Center" FontFamily="Segoe UI"/>
                                            </Border>
                                        </ControlTemplate>
                                    </Button.Template>
                                </Button>
                                <Button Name="LangHeBtn" Width="46" Height="20" Cursor="Hand" BorderThickness="0" Margin="2,0,0,0">
                                    <Button.Template>
                                        <ControlTemplate TargetType="Button">
                                            <Border Name="LangHeBg" Background="Transparent" CornerRadius="4.5">
                                                <TextBlock Name="LangHeText" Text="עברית" FontSize="11" FontWeight="SemiBold" Foreground="$textSecondary" HorizontalAlignment="Center" VerticalAlignment="Center" FontFamily="Segoe UI"/>
                                            </Border>
                                        </ControlTemplate>
                                    </Button.Template>
                                </Button>
                            </StackPanel>
                        </Border>
                    </Grid>
                </StackPanel>

                <Border Height="1" Background="$dividerColor"/>

                <!-- Footer Quit Row -->
                <StackPanel Margin="5,5">
                    <Button Name="QuitBtn" Height="30" Cursor="Hand" BorderThickness="0" HorizontalContentAlignment="Stretch" Background="Transparent">
                        <Button.Template>
                            <ControlTemplate TargetType="Button">
                                <Border Name="RowBg" CornerRadius="6" Padding="9,0" Background="Transparent">
                                    <Grid>
                                        <Grid.ColumnDefinitions>
                                            <ColumnDefinition Width="*"/>
                                            <ColumnDefinition Width="Auto"/>
                                        </Grid.ColumnDefinitions>
                                        <TextBlock Name="QuitLabel" Text="Quit AeroDrop" FontSize="12.5" Foreground="$textQuit" VerticalAlignment="Center" FontFamily="Segoe UI"/>
                                        <TextBlock Name="TopicFooterText" Grid.Column="1" Text="" FontSize="10.5" Foreground="$textSecondary" Opacity="0.72" VerticalAlignment="Center" FlowDirection="LeftToRight" FontFamily="Consolas, Segoe UI"/>
                                    </Grid>
                                </Border>
                                <ControlTemplate.Triggers>
                                    <Trigger Property="IsMouseOver" Value="True">
                                        <Setter TargetName="RowBg" Property="Background" Value="$dangerHover"/>
                                        <Setter TargetName="QuitLabel" Property="Foreground" Value="$dangerColor"/>
                                    </Trigger>
                                </ControlTemplate.Triggers>
                            </ControlTemplate>
                        </Button.Template>
                    </Button>
                </StackPanel>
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

    $script:trayCtx = @{
        Win                = $win
        AnchorPoint        = $AnchorPoint
        ListenerScriptPath = $ListenerScriptPath
        UseNativeAcrylic   = $useNativeWin11Acrylic
        IsLight            = $isLight
        TotalWinW          = $totalWinW
        EstH               = 295.0
        StartupEnabled     = (Test-AeroDropStartupEnabled)
        AccentBrush        = $bc.ConvertFromString($switchOnBg)
        SuccessBrush       = $bc.ConvertFromString($successColor)
        WarnBrush          = $bc.ConvertFromString($warnColor)
        ToggleOffBrush     = $bc.ConvertFromString($toggleOffBg)
        PillActiveBrush    = $bc.ConvertFromString($pillActiveBg)
        TextPrimaryBr      = $bc.ConvertFromString($textPrimary)
        TextSecondBr       = $bc.ConvertFromString($textSecondary)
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
        $c.Win.FindName("ContentStack").FlowDirection = if ($isHe) { [System.Windows.FlowDirection]::RightToLeft } else { [System.Windows.FlowDirection]::LeftToRight }

        $sendLbl  = $c.SendFilesBtn.Template.FindName("SendFilesLabel", $c.SendFilesBtn)
        $webLbl   = $c.ManageWebBtn.Template.FindName("ManageWebLabel", $c.ManageWebBtn)
        $openLbl  = $c.OpenFolderBtn.Template.FindName("OpenFolderLabel", $c.OpenFolderBtn)
        $leafTxt  = $c.OpenFolderBtn.Template.FindName("SaveFolderLeafText", $c.OpenFolderBtn)
        $chgLbl   = $c.ChangeFolderBtn.Template.FindName("ChangeFolderLabel", $c.ChangeFolderBtn)
        $rstLbl   = $c.ResetFolderBtn.Template.FindName("ResetFolderLabel", $c.ResetFolderBtn)
        $stLbl    = $c.StartupToggleBtn.Template.FindName("StartupLabel", $c.StartupToggleBtn)
        $askLbl   = $c.AskToggleBtn.Template.FindName("AskLabel", $c.AskToggleBtn)
        $quitLbl  = $c.QuitBtn.Template.FindName("QuitLabel", $c.QuitBtn)
        $topicTxt = $c.QuitBtn.Template.FindName("TopicFooterText", $c.QuitBtn)

        if ($sendLbl)         { $sendLbl.Text  = if ($isHe) { "שלח קבצים..." } else { "Send Files..." } }
        if ($webLbl)          { $webLbl.Text   = if ($isHe) { "נהל מכשירים (Web)" } else { "Manage Devices" } }
        if ($openLbl)         { $openLbl.Text  = if ($isHe) { "פתח תיקיית שמירה" } else { "Open Save Folder" } }
        if ($leafTxt)         { $leafTxt.Text  = Get-AeroDropDirShort $script:config.SaveDirectory }
        if ($chgLbl)          { $chgLbl.Text   = if ($isHe) { "שנה תיקיית שמירה..." } else { "Change Save Folder..." } }
        if ($rstLbl)          { $rstLbl.Text   = if ($isHe) { "אפס" } else { "Reset" } }
        if ($stLbl)           { $stLbl.Text    = if ($isHe) { "הפעל בעליית המחשב" } else { "Launch at Startup" } }
        if ($askLbl)          { $askLbl.Text   = if ($isHe) { "שאל היכן לשמור" } else { "Ask Where to Save" } }
        if ($c.LanguageLabel) { $c.LanguageLabel.Text = if ($isHe) { "שפה" } else { "Language" } }
        if ($quitLbl)         { $quitLbl.Text  = if ($isHe) { "יציאה מ-AeroDrop" } else { "Quit AeroDrop" } }
        if ($topicTxt)        { $topicTxt.Text = if ($script:config.Topic) { $script:config.Topic } else { "" } }

        $curSave = ([string]$script:config.SaveDirectory).TrimEnd('\', '/')
        $defSave = ([string]$defaultDownloads).TrimEnd('\', '/')
        $c.ResetFolderBtn.Visibility = if ($curSave -and $curSave -ne $defSave) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }

        if (-not $script:config.ServerUrl -or -not $script:config.Topic -or -not $script:config.ApiKey) {
            $c.StatusDot.Fill = $c.WarnBrush
            $c.StatusBadgeText.Text = if ($isHe) { "לא מוגדר" } else { "Setup Needed" }
        } elseif ($script:lastStatusRaw -eq "connected") {
            $c.StatusDot.Fill = $c.SuccessBrush
            $c.StatusBadgeText.Text = if ($isHe) { "מחובר" } else { "Connected" }
        } elseif ($script:lastStatusRaw -eq "connecting" -or $script:lastStatusRaw -eq "resuming") {
            $c.StatusDot.Fill = $c.WarnBrush
            $c.StatusBadgeText.Text = if ($isHe) { "מתחבר..." } else { "Connecting..." }
        } else {
            $c.StatusDot.Fill = $c.WarnBrush
            $c.StatusBadgeText.Text = if ($isHe) { "ממתין" } else { "Standby" }
        }

        $stTrack = $c.StartupToggleBtn.Template.FindName("StartupTrack", $c.StartupToggleBtn)
        $stKnob  = $c.StartupToggleBtn.Template.FindName("StartupKnob", $c.StartupToggleBtn)
        if ($stTrack -and $stKnob) {
            $stTrack.Background = if ($c.StartupEnabled) { $c.AccentBrush } else { $c.ToggleOffBrush }
            $stKnob.HorizontalAlignment = if ($c.StartupEnabled) { [System.Windows.HorizontalAlignment]::Right } else { [System.Windows.HorizontalAlignment]::Left }
        }

        $akTrack = $c.AskToggleBtn.Template.FindName("AskTrack", $c.AskToggleBtn)
        $akKnob  = $c.AskToggleBtn.Template.FindName("AskKnob", $c.AskToggleBtn)
        $isAsk   = [bool]$script:config.AskEveryTime
        if ($akTrack -and $akKnob) {
            $akTrack.Background = if ($isAsk) { $c.AccentBrush } else { $c.ToggleOffBrush }
            $akKnob.HorizontalAlignment = if ($isAsk) { [System.Windows.HorizontalAlignment]::Right } else { [System.Windows.HorizontalAlignment]::Left }
        }

        $enBg  = $c.LangEnBtn.Template.FindName("LangEnBg", $c.LangEnBtn)
        $enTxt = $c.LangEnBtn.Template.FindName("LangEnText", $c.LangEnBtn)
        $heBg  = $c.LangHeBtn.Template.FindName("LangHeBg", $c.LangHeBtn)
        $heTxt = $c.LangHeBtn.Template.FindName("LangHeText", $c.LangHeBtn)
        if ($enBg -and $heBg -and $enTxt -and $heTxt) {
            if ($isHe) {
                $enBg.Background = $c.TransparentBr
                $enTxt.Foreground = $c.TextSecondBr
                $heBg.Background = $c.PillActiveBrush
                $heTxt.Foreground = $c.TextPrimaryBr
            } else {
                $enBg.Background = $c.PillActiveBrush
                $enTxt.Foreground = $c.TextPrimaryBr
                $heBg.Background = $c.TransparentBr
                $heTxt.Foreground = $c.TextSecondBr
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

    # Compute exact height & taskbar anchor BEFORE calling Show() so it never flashes at random coordinates
    if ($useNativeWin11Acrylic) {
        $hwnd = (New-Object System.Windows.Interop.WindowInteropHelper $win).EnsureHandle()
        $darkVal = if ($isLight) { 0 } else { 1 }
        $cornerVal = 2     # DWMWCP_ROUND
        $backdropVal = 3   # DWMSBT_TRANSIENTWINDOW (Acrylic)
        [AeroDropTrayWin32]::DwmSetWindowAttribute($hwnd, 20, [ref]$darkVal, 4) | Out-Null
        [AeroDropTrayWin32]::DwmSetWindowAttribute($hwnd, 33, [ref]$cornerVal, 4) | Out-Null
        [AeroDropTrayWin32]::DwmSetWindowAttribute($hwnd, 38, [ref]$backdropVal, 4) | Out-Null
    }

    $measureBox = New-Object System.Windows.Size($totalWinW, [double]::PositiveInfinity)
    $win.Content.Measure($measureBox)
    $estH = if ($win.Content.DesiredSize.Height -gt 60) { $win.Content.DesiredSize.Height } else { 295.0 }
    $script:trayCtx.EstH = $estH
    $pos = Resolve-TrayMenuBounds -AnchorPoint $AnchorPoint -WinW $totalWinW -WinH $estH
    $win.Left = $pos.Left
    $win.Top  = $pos.Top

    $win.Add_Loaded({
        $c = $script:trayCtx
        if (-not $c) { return }
        $wObj = $c.Win
        & $c.Refresh

        $actualW = if ($wObj.ActualWidth -gt 0) { $wObj.ActualWidth } else { $c.TotalWinW }
        $actualH = if ($wObj.ActualHeight -gt 0) { $wObj.ActualHeight } else { $c.EstH }
        $pos2 = Resolve-TrayMenuBounds -AnchorPoint $c.AnchorPoint -WinW $actualW -WinH $actualH
        $wObj.Left = $pos2.Left
        $wObj.Top  = $pos2.Top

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
