# Show-QuickPicker.ps1
# Apple-style Windows Quick Picker for sending 1 or many files via AeroDrop

param(
    [string[]]$FilePaths = @(),
    [string]$ConfigPath = "",
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$ExtraPaths = @()
)

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, System.Net.Http

$scriptDir = [System.IO.Path]::Combine($env:LOCALAPPDATA, "AirDrop-Relay")
if (-not $ConfigPath) {
    $ConfigPath = Join-Path $scriptDir "config.json"
}

$allInputPaths = @()
if ($FilePaths) { $allInputPaths += $FilePaths }
if ($ExtraPaths) { $allInputPaths += $ExtraPaths }

$validFiles = @(
    $allInputPaths |
        Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Leaf) } |
        ForEach-Object { [System.IO.Path]::GetFullPath($_) } |
        Select-Object -Unique
)
if ($validFiles.Count -eq 0) {
    exit 0
}

if (-not (Test-Path $ConfigPath)) {
    [System.Windows.MessageBox]::Show("AeroDrop config.json not found at:`n$ConfigPath", "AeroDrop", [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Warning) | Out-Null
    exit 1
}

$cfg = Get-Content $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
$serverUrl    = ([string]$cfg.ServerUrl).Trim().TrimEnd('/')
$apiKey       = [string]$cfg.ApiKey
$currentTopic = ([string]$cfg.Topic).Trim()
$uiLang       = if ($cfg.Language -eq "he") { "he" } else { "en" }

$pickerStrings = @{
    en = @{
        FilesSelected   = "{0} files selected"
        Total           = "Total {0}"
        ChooseTarget    = "Choose a target device"
        LoadingDevices  = "Loading registered devices…"
        Preparing       = "Preparing…"
        Cancel          = "Cancel"
        SentDone        = "Sent ✓"
        DeliveredOne    = "Delivered to {0}"
        DeliveredMany   = "All {0} files delivered to {1}"
        SendingTo       = "Sending to {0}"
        LoadError       = "Could not load devices: {0}"
        NoOtherDevices  = "No other target devices registered. Add another device in the AeroDrop Web App."
        NoDevices       = "No devices registered yet. Add a device in the AeroDrop Web App."
    }
    he = @{
        FilesSelected   = "נבחרו {0} קבצים"
        Total           = "סה""כ {0}"
        ChooseTarget    = "בחר מכשיר יעד"
        LoadingDevices  = "טוען מכשירים רשומים…"
        Preparing       = "מכין שליחה…"
        Cancel          = "ביטול"
        SentDone        = "נשלח ✓"
        DeliveredOne    = "נמסר אל {0}"
        DeliveredMany   = "כל {0} הקבצים נמסרו אל {1}"
        SendingTo       = "שולח אל {0}"
        LoadError       = "טעינת המכשירים נכשלה: {0}"
        NoOtherDevices  = "אין מכשירי יעד נוספים רשומים. הוסף מכשיר נוסף בממשק ה-Web של AeroDrop."
        NoDevices       = "לא נרשמו מכשירים עדיין. הוסף מכשיר בממשק ה-Web של AeroDrop."
    }
}
$PL = $pickerStrings[$uiLang]
$safeChooseTarget   = [System.Security.SecurityElement]::Escape($PL.ChooseTarget)
$safeLoadingDevices = [System.Security.SecurityElement]::Escape($PL.LoadingDevices)
$safePreparing      = [System.Security.SecurityElement]::Escape($PL.Preparing)
$safeCancel         = [System.Security.SecurityElement]::Escape($PL.Cancel)

if (-not $serverUrl -or -not $apiKey) {
    [System.Windows.MessageBox]::Show("ServerUrl and ApiKey must be configured in:`n$ConfigPath", "AeroDrop", [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Warning) | Out-Null
    exit 1
}

if (-not ("AeroDropQuickUploader" -as [type])) {
    Add-Type -ReferencedAssemblies @("System.Net.Http", "System.Core", "WindowsBase") -TypeDefinition @'
using System;
using System.IO;
using System.Net;
using System.Net.Http;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Threading;

public sealed class ProgressStreamContent : HttpContent
{
    private readonly Stream _source;
    private readonly long _length;
    private readonly Dispatcher _dispatcher;
    private readonly Action<long, long> _onUiProgress;
    private readonly CancellationToken _ct;

    public ProgressStreamContent(Stream source, long length, Dispatcher dispatcher, Action<long, long> onUiProgress, CancellationToken ct)
    {
        _source = source;
        _length = length;
        _dispatcher = dispatcher;
        _onUiProgress = onUiProgress;
        _ct = ct;
    }

    private void Report(long sent, long total)
    {
        if (_dispatcher != null && _onUiProgress != null)
        {
            _dispatcher.BeginInvoke((Action)(() => _onUiProgress(sent, total)));
        }
    }

    protected override async Task SerializeToStreamAsync(Stream target, TransportContext context)
    {
        var buffer = new byte[65536];
        long sent = 0;
        int read;
        long lastReportTicks = 0;
        while ((read = await _source.ReadAsync(buffer, 0, buffer.Length, _ct).ConfigureAwait(false)) > 0)
        {
            await target.WriteAsync(buffer, 0, read, _ct).ConfigureAwait(false);
            sent += read;
            long now = Environment.TickCount;
            if (sent == _length || (now - lastReportTicks) >= 45)
            {
                lastReportTicks = now;
                Report(sent, _length);
            }
        }
        await target.FlushAsync(_ct).ConfigureAwait(false);
        Report(sent, _length);
    }

    protected override bool TryComputeLength(out long length)
    {
        length = _length;
        return true;
    }
}

public static class AeroDropQuickUploader
{
    private static readonly HttpClient Client;

    static AeroDropQuickUploader()
    {
        ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12 | (SecurityProtocolType)3072;
        ServicePointManager.DefaultConnectionLimit = 16;
        var handler = new HttpClientHandler { UseProxy = false };
        Client = new HttpClient(handler);
        Client.Timeout = TimeSpan.FromMinutes(30);
    }

    public static async Task<string> FetchDevicesJsonAsync(string serverUrl, string apiKey, CancellationToken ct)
    {
        using (var req = new HttpRequestMessage(HttpMethod.Get, serverUrl.TrimEnd('/') + "/api/devices"))
        {
            req.Headers.Add("X-API-Key", apiKey);
            using (var resp = await Client.SendAsync(req, ct).ConfigureAwait(false))
            {
                string body = await resp.Content.ReadAsStringAsync().ConfigureAwait(false);
                if (!resp.IsSuccessStatusCode)
                    throw new Exception("HTTP " + (int)resp.StatusCode + ": " + body);
                return body;
            }
        }
    }

    public static async Task UploadFileAsync(string serverUrl, string apiKey, string topic, string filePath, Dispatcher dispatcher, Action<long, long> onUiProgress, CancellationToken ct)
    {
        string fileName = Path.GetFileName(filePath);
        string url = serverUrl.TrimEnd('/') + "/" + Uri.EscapeDataString(topic) + "?filename=" + Uri.EscapeDataString(fileName);

        using (var fs = new FileStream(filePath, FileMode.Open, FileAccess.Read, FileShare.Read, 65536, true))
        using (var content = new ProgressStreamContent(fs, fs.Length, dispatcher, onUiProgress, ct))
        using (var req = new HttpRequestMessage(HttpMethod.Put, url))
        {
            req.Headers.Add("X-API-Key", apiKey);
            req.Headers.Add("Title", "AeroDrop Windows");
            req.Headers.Add("Tags", "aerodrop,windows");
            req.Content = content;

            using (var resp = await Client.SendAsync(req, HttpCompletionOption.ResponseHeadersRead, ct).ConfigureAwait(false))
            {
                if (!resp.IsSuccessStatusCode)
                {
                    string errBody = await resp.Content.ReadAsStringAsync().ConfigureAwait(false);
                    throw new Exception("Upload failed (" + (int)resp.StatusCode + "): " + errBody);
                }
            }
        }
    }
}
'@
}

function Format-HumanBytes([long]$bytes) {
    if ($bytes -lt 1024) { return "$bytes B" }
    if ($bytes -lt 1MB)  { return ("{0:N1} KB" -f ($bytes / 1KB)) }
    if ($bytes -lt 1GB)  { return ("{0:N1} MB" -f ($bytes / 1MB)) }
    return ("{0:N2} GB" -f ($bytes / 1GB))
}

$isLight = $false
try {
    $themeVal = Get-ItemPropertyValue -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize" -Name "AppsUseLightTheme" -ErrorAction SilentlyContinue
    if ($themeVal -eq 1) { $isLight = $true }
} catch {}

$bgSurface    = if ($isLight) { "#F9F9FB" } else { "#1C1C1E" }
$bgSecondary  = if ($isLight) { "#EBEBF0" } else { "#2C2C2E" }
$bgHover      = if ($isLight) { "#E3E8F2" } else { "#363639" }
$borderColor  = if ($isLight) { "#1A000000" } else { "#22FFFFFF" }
$textPrimary  = if ($isLight) { "#1D1D1F" } else { "#F5F5F7" }
$textSecond   = if ($isLight) { "#5E5E63" } else { "#A1A1A6" }
$accentColor  = if ($isLight) { "#0066DC" } else { "#0A84FF" }
$successColor = if ($isLight) { "#1F8438" } else { "#30D158" }
$dangerColor  = if ($isLight) { "#D70015" } else { "#FF453A" }

$totalSize = [long](($validFiles | ForEach-Object { (Get-Item -LiteralPath $_).Length } | Measure-Object -Sum).Sum)
$summaryTitle = if ($validFiles.Count -eq 1) {
    [System.IO.Path]::GetFileName($validFiles[0])
} else {
    $PL.FilesSelected -f $validFiles.Count
}
$summarySub = if ($validFiles.Count -eq 1) {
    Format-HumanBytes $totalSize
} else {
    $PL.Total -f (Format-HumanBytes $totalSize)
}

$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="AeroDrop Send" Width="400" SizeToContent="Height" MaxHeight="560"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        Topmost="True" ShowInTaskbar="True" WindowStartupLocation="CenterScreen"
        UseLayoutRounding="True" SnapsToDevicePixels="True"
        TextOptions.TextFormattingMode="Display" TextOptions.TextRenderingMode="ClearType">
    <Grid>
        <Border Background="$bgSurface" CornerRadius="16" Margin="14">
            <Border.Effect>
                <DropShadowEffect BlurRadius="26" ShadowDepth="6" Opacity="0.42" Color="#000000"/>
            </Border.Effect>
        </Border>
        <Border Background="$bgSurface" CornerRadius="16" BorderBrush="$borderColor" BorderThickness="1" Margin="14">
        <Grid Margin="18">
            <Grid.RowDefinitions>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="Auto"/>
            </Grid.RowDefinitions>

            <Grid Grid.Row="0">
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>
                <Border Width="38" Height="38" CornerRadius="11" Background="$accentColor" VerticalAlignment="Center">
                    <Viewbox Width="22" Height="22">
                        <Canvas Width="32" Height="32">
                            <Ellipse Canvas.Left="13.8" Canvas.Top="18.2" Width="4.4" Height="4.4" Fill="White"/>
                            <Path Stroke="White" StrokeThickness="2.4" StrokeStartLineCap="Round" StrokeEndLineCap="Round" Data="M11.4,17.2 A5.8,5.8 0 0 1 20.6,17.2"/>
                            <Path Stroke="White" StrokeThickness="2.4" StrokeStartLineCap="Round" StrokeEndLineCap="Round" Data="M7.9,13.9 A10.5,10.5 0 0 1 24.1,13.9"/>
                            <Path Stroke="White" StrokeThickness="2.4" Opacity="0.78" StrokeStartLineCap="Round" StrokeEndLineCap="Round" Data="M4.6,10.6 A15,15 0 0 1 27.4,10.6"/>
                        </Canvas>
                    </Viewbox>
                </Border>
                <StackPanel Grid.Column="1" Margin="12,0,8,0" VerticalAlignment="Center">
                    <TextBlock Name="FileTitleText" FontSize="15" FontWeight="SemiBold" Foreground="$textPrimary" FontFamily="Segoe UI Variable Display, Segoe UI" TextTrimming="CharacterEllipsis"/>
                    <TextBlock Name="FileSubText" FontSize="12.5" Foreground="$textSecond" FontFamily="Segoe UI" Margin="0,2,0,0"/>
                </StackPanel>
                <Button Name="CloseBtn" Grid.Column="2" Content="✕" Width="30" Height="30" Background="Transparent" Foreground="$textSecond"
                        FontSize="12" FontWeight="Bold" BorderThickness="0" Cursor="Hand">
                    <Button.Template>
                        <ControlTemplate TargetType="Button">
                            <Border Name="B" Background="{TemplateBinding Background}" CornerRadius="15">
                                <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                            </Border>
                            <ControlTemplate.Triggers>
                                <Trigger Property="IsMouseOver" Value="True">
                                    <Setter TargetName="B" Property="Background" Value="$bgSecondary"/>
                                </Trigger>
                            </ControlTemplate.Triggers>
                        </ControlTemplate>
                    </Button.Template>
                </Button>
            </Grid>

            <TextBlock Name="SectionLabel" Grid.Row="1" Text="$safeChooseTarget" FontSize="12.5" FontWeight="SemiBold"
                       Foreground="$textSecond" FontFamily="Segoe UI" Margin="0,16,0,8"/>

            <Grid Grid.Row="2">
                <TextBlock Name="LoadingText" Text="$safeLoadingDevices" FontSize="13.5" Foreground="$textSecond"
                           FontFamily="Segoe UI" Margin="0,10,0,14"/>
                <ScrollViewer Name="DeviceScroller" MaxHeight="280" VerticalScrollBarVisibility="Auto" Visibility="Collapsed">
                    <StackPanel Name="DeviceStack"/>
                </ScrollViewer>
                <StackPanel Name="ProgressPanel" Visibility="Collapsed" Margin="0,6,0,4">
                    <Grid>
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="Auto"/>
                        </Grid.ColumnDefinitions>
                        <TextBlock Name="ProgressLabel" Text="$safePreparing" FontSize="13.5" FontWeight="SemiBold"
                                   Foreground="$textPrimary" FontFamily="Segoe UI" TextTrimming="CharacterEllipsis"/>
                        <TextBlock Name="ProgressPct" Grid.Column="1" Text="0%" FontSize="13.5" FontWeight="SemiBold"
                                   Foreground="$accentColor" FontFamily="Segoe UI" Margin="10,0,0,0"/>
                    </Grid>
                    <ProgressBar Name="UploadBar" Height="7" Minimum="0" Maximum="100" Value="0" Margin="0,10,0,8"
                                 Foreground="$accentColor" Background="$bgSecondary" BorderThickness="0"/>
                    <TextBlock Name="ProgressStats" Text="" FontSize="12" Foreground="$textSecond" FontFamily="Segoe UI"/>
                </StackPanel>
            </Grid>

            <Grid Grid.Row="3" Margin="0,14,0,0">
                <TextBlock Name="ErrorText" Text="" FontSize="12.5" Foreground="$dangerColor" FontFamily="Segoe UI"
                           TextWrapping="Wrap" VerticalAlignment="Center" Visibility="Collapsed"/>
                <Button Name="CancelBtn" Content="$safeCancel" HorizontalAlignment="Right" MinWidth="82" Height="34"
                        Background="$bgSecondary" Foreground="$textPrimary" FontFamily="Segoe UI" FontSize="13" FontWeight="SemiBold"
                        BorderThickness="0" Cursor="Hand" Visibility="Collapsed">
                    <Button.Template>
                        <ControlTemplate TargetType="Button">
                            <Border Name="CB" Background="{TemplateBinding Background}" CornerRadius="10" Padding="14,0">
                                <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                            </Border>
                            <ControlTemplate.Triggers>
                                <Trigger Property="IsMouseOver" Value="True">
                                    <Setter TargetName="CB" Property="Background" Value="$bgHover"/>
                                </Trigger>
                            </ControlTemplate.Triggers>
                        </ControlTemplate>
                    </Button.Template>
                </Button>
            </Grid>
        </Grid>
    </Border>
    </Grid>
</Window>
"@

$xmlReader = [System.Xml.XmlReader]::Create([System.IO.StringReader]::new($xaml))
$window = [System.Windows.Markup.XamlReader]::Load($xmlReader)

$script:ui = @{
    Window         = $window
    SectionLabel   = $window.FindName("SectionLabel")
    LoadingText    = $window.FindName("LoadingText")
    DeviceScroller = $window.FindName("DeviceScroller")
    DeviceStack    = $window.FindName("DeviceStack")
    ProgressPanel  = $window.FindName("ProgressPanel")
    ProgressLabel  = $window.FindName("ProgressLabel")
    ProgressPct    = $window.FindName("ProgressPct")
    UploadBar      = $window.FindName("UploadBar")
    ProgressStats  = $window.FindName("ProgressStats")
    ErrorText      = $window.FindName("ErrorText")
    CancelBtn      = $window.FindName("CancelBtn")
    TotalSize      = $totalSize
    PrevBytes      = 0L
    StartSw        = $null
}

$window.FindName("FileTitleText").Text = $summaryTitle
$window.FindName("FileSubText").Text   = $summarySub
$closeBtn = $window.FindName("CloseBtn")

$script:cts = New-Object System.Threading.CancellationTokenSource
$script:devices = @()
$script:deviceButtons = @()
$script:selectedIndex = 0
$script:uploading = $false

$closeWindow = {
    try { $script:cts.Cancel() } catch {}
    $script:ui.Window.Close()
}

$closeBtn.Add_Click($closeWindow)
$script:ui.CancelBtn.Add_Click($closeWindow)

function New-DeviceVectorIcon([string]$type) {
    $svgData = switch ($type) {
        "iphone"  { "M8,3 H16 A2,2 0 0 1 18,5 V19 A2,2 0 0 1 16,21 H8 A2,2 0 0 1 6,19 V5 A2,2 0 0 1 8,3 Z M11,18 H13" }
        "android" { "M8,3 H16 A2,2 0 0 1 18,5 V19 A2,2 0 0 1 16,21 H8 A2,2 0 0 1 6,19 V5 A2,2 0 0 1 8,3 Z M11,18 H13" }
        "ipad"    { "M6,3 H18 A2,2 0 0 1 20,5 V19 A2,2 0 0 1 18,21 H6 A2,2 0 0 1 4,19 V5 A2,2 0 0 1 6,3 Z M11,18 H13" }
        "mac"     { "M4,6 H20 V16 H4 Z M2,18 H22" }
        "web"     { "M12,2 A10,10 0 1 0 12,22 A10,10 0 1 0 12,2 Z M2,12 H22 M12,2 A15,15 0 0 1 12,22 M12,2 A15,15 0 0 0 12,22" }
        default   { "M3,4 H21 V16 H3 Z M8,20 H16 M12,16 V20" }
    }
    $vb = New-Object System.Windows.Controls.Viewbox
    $vb.Width = 18; $vb.Height = 18
    $canvas = New-Object System.Windows.Controls.Canvas
    $canvas.Width = 24; $canvas.Height = 24
    $path = New-Object System.Windows.Shapes.Path
    $path.Data = [System.Windows.Media.Geometry]::Parse($svgData)
    $path.Stroke = [System.Windows.Media.BrushConverter]::new().ConvertFromString($textPrimary)
    $path.StrokeThickness = 1.8
    $path.StrokeStartLineCap = [System.Windows.Media.PenLineCap]::Round
    $path.StrokeEndLineCap = [System.Windows.Media.PenLineCap]::Round
    $canvas.Children.Add($path) | Out-Null
    $vb.Child = $canvas
    return $vb
}

function Start-NextUpload([int]$idx) {
    $device = $script:xferDevice
    $uploadCts = $script:cts
    if ($uploadCts.IsCancellationRequested) { return }

    if ($idx -ge $validFiles.Count) {
        $script:ui.ProgressLabel.Text = $PL.SentDone
        $script:ui.ProgressPct.Text = "100%"
        $script:ui.ProgressPct.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($successColor)
        $script:ui.UploadBar.Value = 100
        $script:ui.UploadBar.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($successColor)
        $script:ui.ProgressStats.Text = if ($validFiles.Count -eq 1) { $PL.DeliveredOne -f $device.name } else { $PL.DeliveredMany -f $validFiles.Count, $device.name }
        $script:ui.CancelBtn.Visibility = [System.Windows.Visibility]::Collapsed

        $closeTimer = New-Object System.Windows.Threading.DispatcherTimer
        $closeTimer.Interval = [TimeSpan]::FromMilliseconds(1050)
        $closeTimer.Add_Tick({
            param($s, $e)
            $s.Stop()
            $script:ui.Window.Close()
        })
        $closeTimer.Start()
        return
    }

    $curFile = $validFiles[$idx]
    $curName = [System.IO.Path]::GetFileName($curFile)
    $curItemLen = (Get-Item -LiteralPath $curFile).Length
    $script:ui.ProgressLabel.Text = if ($validFiles.Count -gt 1) { "($($idx + 1)/$($validFiles.Count)) $curName" } else { $curName }

    $onUiProgress = [System.Action[long, long]]{
        param($sent, $len)
        $overallSent = $script:ui.PrevBytes + $sent
        $tot = $script:ui.TotalSize
        $pct = if ($tot -gt 0) { [Math]::Min(100, [Math]::Round(($overallSent * 100.0) / $tot)) } else { 100 }
        $script:ui.UploadBar.Value = $pct
        $script:ui.ProgressPct.Text = "$pct%"
        $elapsed = [Math]::Max(0.1, $script:ui.StartSw.Elapsed.TotalSeconds)
        $bps = $overallSent / $elapsed
        $script:ui.ProgressStats.Text = "$(Format-HumanBytes $overallSent) / $(Format-HumanBytes $tot) · $(Format-HumanBytes ([long]$bps))/s"
    }

    $task = [AeroDropQuickUploader]::UploadFileAsync(
        $serverUrl, $apiKey, $device.topic, $curFile,
        $script:ui.Window.Dispatcher, $onUiProgress, $uploadCts.Token
    )

    $pollTimer = New-Object System.Windows.Threading.DispatcherTimer
    $pollTimer.Interval = [TimeSpan]::FromMilliseconds(40)
    $pollTimer.Tag = @{ Task = $task; NextIndex = ($idx + 1); ItemLen = $curItemLen }
    $pollTimer.Add_Tick({
        param($s, $e)
        $m = $s.Tag
        if (-not $m.Task.IsCompleted) { return }
        $s.Stop()
        if ($m.Task.IsCanceled -or $script:cts.IsCancellationRequested) {
            $script:ui.Window.Close()
            return
        }
        if ($m.Task.IsFaulted) {
            $msg = if ($m.Task.Exception.InnerException) { $m.Task.Exception.InnerException.Message } else { $m.Task.Exception.Message }
            $script:ui.ErrorText.Text = $msg
            $script:ui.ErrorText.Visibility = [System.Windows.Visibility]::Visible
            $script:ui.ProgressPanel.Visibility = [System.Windows.Visibility]::Collapsed
            $script:ui.DeviceScroller.Visibility = [System.Windows.Visibility]::Visible
            $script:ui.CancelBtn.Visibility = [System.Windows.Visibility]::Collapsed
            $script:ui.SectionLabel.Text = $PL.ChooseTarget
            $script:uploading = $false
            return
        }
        $script:ui.PrevBytes += $m.ItemLen
        Start-NextUpload $m.NextIndex
    })
    $pollTimer.Start()
}

function Start-TransferToDevice($device) {
    if ($script:uploading) { return }
    $script:uploading = $true
    $script:xferDevice = $device

    $script:ui.DeviceScroller.Visibility = [System.Windows.Visibility]::Collapsed
    $script:ui.LoadingText.Visibility = [System.Windows.Visibility]::Collapsed
    $script:ui.ErrorText.Visibility = [System.Windows.Visibility]::Collapsed
    $script:ui.ProgressPanel.Visibility = [System.Windows.Visibility]::Visible
    $script:ui.CancelBtn.Visibility = [System.Windows.Visibility]::Visible
    $script:ui.SectionLabel.Text = $PL.SendingTo -f $device.name
    $script:ui.ProgressLabel.Text = $PL.Preparing
    $script:ui.ProgressPct.Text = "0%"
    $script:ui.ProgressPct.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($accentColor)
    $script:ui.UploadBar.Value = 0
    $script:ui.UploadBar.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($accentColor)
    $script:ui.ProgressStats.Text = ""

    $script:cts = New-Object System.Threading.CancellationTokenSource
    $script:ui.PrevBytes = 0L
    $script:ui.StartSw = [System.Diagnostics.Stopwatch]::StartNew()
    Start-NextUpload 0
}

function Update-Highlight {
    for ($i = 0; $i -lt $script:deviceButtons.Count; $i++) {
        $btn = $script:deviceButtons[$i]
        $border = $btn.Template.FindName("RowBorder", $btn)
        if ($border) {
            if ($i -eq $script:selectedIndex) {
                $border.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($accentColor)
                $border.Background  = [System.Windows.Media.BrushConverter]::new().ConvertFromString($bgHover)
            } else {
                $border.BorderBrush = [System.Windows.Media.Brushes]::Transparent
                $border.Background  = [System.Windows.Media.BrushConverter]::new().ConvertFromString($bgSecondary)
            }
        }
    }
}

$window.Add_KeyDown({
    param($s, $e)
    if ($e.Key -eq [System.Windows.Input.Key]::Escape) {
        & $closeWindow
    } elseif (-not $script:uploading -and $script:devices.Count -gt 0) {
        if ($e.Key -eq [System.Windows.Input.Key]::Down) {
            $script:selectedIndex = ($script:selectedIndex + 1) % $script:devices.Count
            Update-Highlight
            $e.Handled = $true
        } elseif ($e.Key -eq [System.Windows.Input.Key]::Up) {
            $script:selectedIndex = ($script:selectedIndex - 1 + $script:devices.Count) % $script:devices.Count
            Update-Highlight
            $e.Handled = $true
        } elseif ($e.Key -eq [System.Windows.Input.Key]::Enter) {
            Start-TransferToDevice $script:devices[$script:selectedIndex]
            $e.Handled = $true
        }
    }
})

$window.Add_Loaded({
    $fetchTask = [AeroDropQuickUploader]::FetchDevicesJsonAsync($serverUrl, $apiKey, $script:cts.Token)
    $t = New-Object System.Windows.Threading.DispatcherTimer
    $t.Interval = [TimeSpan]::FromMilliseconds(40)
    $t.Tag = $fetchTask
    $t.Add_Tick({
        param($s, $e)
        $ft = $s.Tag
        if (-not $ft.IsCompleted) { return }
        $s.Stop()
        $script:ui.LoadingText.Visibility = [System.Windows.Visibility]::Collapsed
        if ($ft.IsFaulted) {
            $msg = if ($ft.Exception.InnerException) { $ft.Exception.InnerException.Message } else { $ft.Exception.Message }
            $script:ui.ErrorText.Text = $PL.LoadError -f $msg
            $script:ui.ErrorText.Visibility = [System.Windows.Visibility]::Visible
            return
        }

        try {
            $parsed = $ft.Result | ConvertFrom-Json
            $rawList = @()
            if ($null -ne $parsed -and $parsed.PSObject.Properties['devices']) {
                if ($null -ne $parsed.devices) { $rawList = @($parsed.devices) }
            } elseif ($null -ne $parsed) {
                $rawList = @($parsed)
            }
            $list = @(
                $rawList | Where-Object {
                    $topicVal = ([string]$_.topic).Trim()
                    $topicVal -and (-not $currentTopic -or $topicVal -ne $currentTopic)
                }
            )
            $script:devices = $list
            if ($list.Count -eq 0) {
                $script:ui.ErrorText.Text = if ($rawList.Count -gt 0) {
                    $PL.NoOtherDevices
                } else {
                    $PL.NoDevices
                }
                $script:ui.ErrorText.Visibility = [System.Windows.Visibility]::Visible
                return
            }

            $script:ui.DeviceScroller.Visibility = [System.Windows.Visibility]::Visible
            $rowTemplateXaml = @"
<ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" TargetType="Button">
    <Border Name="RowBorder" Background="$bgSecondary" BorderBrush="Transparent" BorderThickness="1.5" CornerRadius="12" Padding="12,10" Margin="0,0,0,8">
        <ContentPresenter/>
    </Border>
    <ControlTemplate.Triggers>
        <Trigger Property="IsMouseOver" Value="True">
            <Setter TargetName="RowBorder" Property="Background" Value="$bgHover"/>
        </Trigger>
    </ControlTemplate.Triggers>
</ControlTemplate>
"@
            $tpl = [System.Windows.Markup.XamlReader]::Parse($rowTemplateXaml)

            for ($idx = 0; $idx -lt $list.Count; $idx++) {
                $dev = $list[$idx]
                $btn = New-Object System.Windows.Controls.Button
                $btn.MinHeight = 52
                $btn.Cursor = [System.Windows.Input.Cursors]::Hand
                $btn.BorderThickness = 0
                $btn.HorizontalContentAlignment = [System.Windows.HorizontalAlignment]::Stretch
                $btn.Template = $tpl
                $btn.Tag = $dev

                $grid = New-Object System.Windows.Controls.Grid
                $c1 = New-Object System.Windows.Controls.ColumnDefinition; $c1.Width = "Auto"
                $c2 = New-Object System.Windows.Controls.ColumnDefinition; $c2.Width = "*"
                $c3 = New-Object System.Windows.Controls.ColumnDefinition; $c3.Width = "Auto"
                $grid.ColumnDefinitions.Add($c1); $grid.ColumnDefinitions.Add($c2); $grid.ColumnDefinitions.Add($c3)

                $iconBadge = New-Object System.Windows.Controls.Border
                $iconBadge.Width = 34; $iconBadge.Height = 34; $iconBadge.CornerRadius = 9
                $iconBadge.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString($bgSurface)
                $iconBadge.Child = New-DeviceVectorIcon $dev.type
                [System.Windows.Controls.Grid]::SetColumn($iconBadge, 0)

                $txtStack = New-Object System.Windows.Controls.StackPanel
                $txtStack.Margin = "12,0,8,0"; $txtStack.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
                $nameBlock = New-Object System.Windows.Controls.TextBlock
                $nameBlock.Text = $dev.name; $nameBlock.FontSize = 14; $nameBlock.FontWeight = [System.Windows.FontWeights]::SemiBold
                $nameBlock.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis
                $nameBlock.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($textPrimary)
                $deviceTypeMap = @{
                    iphone  = "iPhone"
                    ipad    = "iPad"
                    android = "Android"
                    mac     = "Mac"
                    windows = "Windows"
                    web     = "Web"
                }
                $typeKey = ([string]$dev.type).Trim().ToLowerInvariant()
                $typeBlock = New-Object System.Windows.Controls.TextBlock
                $typeBlock.Text = if ($deviceTypeMap.ContainsKey($typeKey)) {
                    $deviceTypeMap[$typeKey]
                } elseif ($typeKey.Length -gt 1) {
                    $typeKey.Substring(0,1).ToUpper() + $typeKey.Substring(1)
                } elseif ($typeKey.Length -eq 1) {
                    $typeKey.ToUpper()
                } else {
                    "Device"
                }
                $typeBlock.FontSize = 11.5
                $typeBlock.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($textSecond)
                $txtStack.Children.Add($nameBlock) | Out-Null
                $txtStack.Children.Add($typeBlock) | Out-Null
                [System.Windows.Controls.Grid]::SetColumn($txtStack, 1)

                $arrow = New-Object System.Windows.Controls.TextBlock
                $arrow.Text = "→"; $arrow.FontSize = 14; $arrow.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
                $arrow.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString($textSecond)
                [System.Windows.Controls.Grid]::SetColumn($arrow, 2)

                $grid.Children.Add($iconBadge) | Out-Null
                $grid.Children.Add($txtStack) | Out-Null
                $grid.Children.Add($arrow) | Out-Null

                $btn.Content = $grid
                $btn.Add_Click({
                    param($senderBtn, $args)
                    Start-TransferToDevice $senderBtn.Tag
                })

                $script:ui.DeviceStack.Children.Add($btn) | Out-Null
                $script:deviceButtons += $btn
            }

            $script:ui.Window.UpdateLayout()
            Update-Highlight
        } catch {
            $script:ui.ErrorText.Text = "Invalid response from server: $_"
            $script:ui.ErrorText.Visibility = [System.Windows.Visibility]::Visible
        }
    })
    $t.Start()
})

$window.ShowDialog() | Out-Null
