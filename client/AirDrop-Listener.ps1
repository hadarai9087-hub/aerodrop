# AirDrop-Listener.ps1
# AeroDrop Windows Client:
# - Background zero-CPU WebSocket listener + Keep-Alive HttpClient async downloader
# - WM_POWERBROADCAST + SystemEvents sleep/resume recovery + 60s Keepalive Watchdog + last_message_id replay
# - Incoming filename sanitization, path traversal guard & non-destructive duplicate naming
# - Single-Instance IPC + 200ms debounce multi-file Quick Picker launcher via `--send "<file_path>"`

param(
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$CliArgs
)

$ErrorActionPreference = "SilentlyContinue"
Add-Type -AssemblyName System.Windows.Forms, System.Drawing, PresentationFramework, WindowsBase, System.Net.Http

$ScriptDir    = [System.IO.Path]::Combine($env:LOCALAPPDATA, "AirDrop-Relay")
if (-not (Test-Path $ScriptDir)) { New-Item -ItemType Directory -Path $ScriptDir -Force | Out-Null }

$ConfigFile   = Join-Path $ScriptDir "config.json"
$StateFile    = Join-Path $ScriptDir "state.json"
$LocalBase    = if ($PSScriptRoot) { $PSScriptRoot } else { $ScriptDir }
$BannerScript = if (Test-Path (Join-Path $LocalBase "Show-AirDropBanner.ps1")) { Join-Path $LocalBase "Show-AirDropBanner.ps1" } else { Join-Path $ScriptDir "Show-AirDropBanner.ps1" }
$PickerScript = if (Test-Path (Join-Path $LocalBase "Show-QuickPicker.ps1")) { Join-Path $LocalBase "Show-QuickPicker.ps1" } else { Join-Path $ScriptDir "Show-QuickPicker.ps1" }

# =========================================================================
# 1. CLI --send Mode (Single-Instance IPC + 200ms Debounce -> Quick Picker)
# =========================================================================
$sendMode = $false
$sendFiles = [System.Collections.Generic.List[string]]::new()
if ($CliArgs -and $CliArgs.Count -gt 0) {
    for ($i = 0; $i -lt $CliArgs.Count; $i++) {
        $arg = [string]$CliArgs[$i]
        if ($arg -eq "--send" -or $arg -eq "-Send") {
            $sendMode = $true
            continue
        }
        if ($sendMode -and -not [string]::IsNullOrWhiteSpace($arg)) {
            $sendFiles.Add($arg)
        }
    }
}

if ($sendMode) {
    if ($sendFiles.Count -eq 0) { exit 0 }

    if (-not ("AeroDropSendIpc" -as [type])) {
        Add-Type -ReferencedAssemblies @("System.Core") -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Pipes;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

public static class AeroDropSendIpc
{
    private static string SafeUserKey()
    {
        string raw = (Environment.UserDomainName + "_" + Environment.UserName);
        var sb = new StringBuilder();
        foreach (char c in raw) sb.Append(char.IsLetterOrDigit(c) ? c : '_');
        return sb.ToString();
    }

    public static string[] CollectOrForward(string[] initialPaths, int debounceMs)
    {
        string key = SafeUserKey();
        string mutexName = @"Local\AeroDrop_Picker_Intake_" + key;
        string pipeName  = "AeroDrop_Picker_Pipe_" + key;

        bool isPrimary;
        using (var mutex = new Mutex(true, mutexName, out isPrimary))
        {
            if (!isPrimary)
            {
                for (int attempt = 0; attempt < 25; attempt++)
                {
                    try
                    {
                        using (var client = new NamedPipeClientStream(".", pipeName, PipeDirection.Out))
                        {
                            client.Connect(250);
                            using (var writer = new StreamWriter(client, new UTF8Encoding(false)))
                            {
                                foreach (var p in initialPaths)
                                {
                                    if (!string.IsNullOrWhiteSpace(p)) writer.WriteLine(p);
                                }
                                writer.Flush();
                            }
                        }
                        return null;
                    }
                    catch
                    {
                        Thread.Sleep(40);
                    }
                }
                return null;
            }

            var collected = new List<string>();
            var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            object gate = new object();
            DateTime lastArrivalUtc = DateTime.UtcNow;
            DateTime firstStartUtc = DateTime.UtcNow;

            foreach (var p in initialPaths)
            {
                if (!string.IsNullOrWhiteSpace(p) && seen.Add(p))
                {
                    collected.Add(p);
                }
            }

            var acceptCts = new CancellationTokenSource();
            var serverTasks = new List<Task>();
            for (int w = 0; w < 4; w++)
            {
                serverTasks.Add(Task.Run(async () =>
                {
                    while (!acceptCts.IsCancellationRequested)
                    {
                        NamedPipeServerStream server = null;
                        try
                        {
                            server = new NamedPipeServerStream(
                                pipeName,
                                PipeDirection.In,
                                32,
                                PipeTransmissionMode.Byte,
                                PipeOptions.Asynchronous
                            );

                            using (acceptCts.Token.Register(() => { try { server.Dispose(); } catch {} }))
                            {
                                await server.WaitForConnectionAsync(acceptCts.Token).ConfigureAwait(false);
                            }

                            using (var reader = new StreamReader(server, Encoding.UTF8))
                            {
                                string line;
                                while ((line = await reader.ReadLineAsync().ConfigureAwait(false)) != null)
                                {
                                    if (!string.IsNullOrWhiteSpace(line))
                                    {
                                        lock (gate)
                                        {
                                            if (seen.Add(line)) collected.Add(line);
                                            lastArrivalUtc = DateTime.UtcNow;
                                        }
                                    }
                                }
                            }
                        }
                        catch
                        {
                            if (acceptCts.IsCancellationRequested) break;
                        }
                        finally
                        {
                            if (server != null) { try { server.Dispose(); } catch {} }
                        }
                    }
                }));
            }

            while (true)
            {
                Thread.Sleep(25);
                lock (gate)
                {
                    double sinceLast = (DateTime.UtcNow - lastArrivalUtc).TotalMilliseconds;
                    double totalWait = (DateTime.UtcNow - firstStartUtc).TotalMilliseconds;
                    if (sinceLast >= debounceMs || totalWait >= 1500) break;
                }
            }

            acceptCts.Cancel();
            try { Task.WaitAll(serverTasks.ToArray(), 250); } catch {}
            try { mutex.ReleaseMutex(); } catch {}
            return collected.ToArray();
        }
    }
}
'@
    }

    $batch = [AeroDropSendIpc]::CollectOrForward($sendFiles.ToArray(), 200)
    if ($null -eq $batch -or $batch.Length -eq 0) { exit 0 }

    if (Test-Path $PickerScript) {
        & $PickerScript -FilePaths $batch -ConfigPath $ConfigFile
    }
    exit 0
}

# =========================================================================
# 2. Single-Instance Guard for Background Listener
# =========================================================================
$listenerMutexCreated = $false
$listenerMutex = New-Object System.Threading.Mutex($true, "Local\AeroDrop_Listener_$($env:USERNAME)", [ref]$listenerMutexCreated)
if (-not $listenerMutexCreated) {
    exit 0
}

$defaultDownloads = [System.IO.Path]::Combine($env:USERPROFILE, "Downloads")
if (-not (Test-Path $defaultDownloads)) { New-Item -ItemType Directory -Path $defaultDownloads -Force | Out-Null }

$script:config = [ordered]@{
    ServerUrl     = ""
    WebAppUrl     = ""
    ApiKey        = ""
    Topic         = ""
    DeviceName    = $env:COMPUTERNAME
    SaveDirectory = $defaultDownloads
    AskEveryTime  = $false
    AutoCopyText  = $false
    Language      = "en"
}

function Load-Config {
    if (Test-Path $ConfigFile) {
        try {
            $raw = Get-Content $ConfigFile -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
            if ($raw) {
                $loaded = $raw | ConvertFrom-Json
                if ($loaded.ServerUrl)     { $script:config.ServerUrl = ([string]$loaded.ServerUrl).Trim().TrimEnd('/') }
                if ($loaded.WebAppUrl)     { $script:config.WebAppUrl = ([string]$loaded.WebAppUrl).Trim().TrimEnd('/') }
                if ($loaded.ApiKey)        { $script:config.ApiKey = ([string]$loaded.ApiKey).Trim() }
                if ($loaded.Topic)         { $script:config.Topic = ([string]$loaded.Topic).Trim() }
                if ($loaded.DeviceName)    { $script:config.DeviceName = ([string]$loaded.DeviceName).Trim() }
                if ($loaded.SaveDirectory -and (Test-Path $loaded.SaveDirectory)) {
                    $script:config.SaveDirectory = $loaded.SaveDirectory
                }
                if ($null -ne $loaded.AskEveryTime) {
                    $script:config.AskEveryTime = [bool]$loaded.AskEveryTime
                }
                if ($null -ne $loaded.AutoCopyText) {
                    $script:config.AutoCopyText = [bool]$loaded.AutoCopyText
                }
                if ($loaded.Language -eq "he" -or $loaded.Language -eq "en") {
                    $script:config.Language = [string]$loaded.Language
                }
            }
        } catch {}
    }
}

function Save-Config {
    try {
        $json = $script:config | ConvertTo-Json -Depth 4
        [System.IO.File]::WriteAllText($ConfigFile, $json, [System.Text.UTF8Encoding]::new($false))
    } catch {}
}

$script:lastMessageId = ""
function Load-State {
    if (Test-Path $StateFile) {
        try {
            $raw = Get-Content $StateFile -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
            if ($raw) {
                $st = $raw | ConvertFrom-Json
                if ($st.last_message_id) {
                    $script:lastMessageId = ([string]$st.last_message_id).Trim()
                }
            }
        } catch {}
    }
}

function Save-State([string]$msgId) {
    $script:lastMessageId = $msgId
    try {
        $tmp = "$StateFile.tmp"
        $json = @{
            last_message_id = $msgId
            updated_at      = [DateTimeOffset]::UtcNow.ToString("o")
        } | ConvertTo-Json
        [System.IO.File]::WriteAllText($tmp, $json, [System.Text.UTF8Encoding]::new($false))
        if (Test-Path $StateFile) { Remove-Item $StateFile -Force -ErrorAction SilentlyContinue }
        Move-Item $tmp $StateFile -Force
    } catch {}
}

Load-Config
Load-State

# =========================================================================
# 3. Incoming File Security & Hygiene Helpers
# =========================================================================
function Get-ExtensionFromMime([string]$mimeType) {
    switch -regex ([string]$mimeType) {
        "image/jpeg"       { ".jpg" }
        "image/png"        { ".png" }
        "image/heic"       { ".heic" }
        "image/webp"       { ".webp" }
        "image/gif"        { ".gif" }
        "video/mp4"        { ".mp4" }
        "video/quicktime"  { ".mov" }
        "application/pdf"  { ".pdf" }
        "application/zip"  { ".zip" }
        "text/plain"       { ".txt" }
        default            { ".bin" }
    }
}

function Resolve-SafeDestinationPath([string]$rawName, [string]$mimeType, [string]$destFolder) {
    $resolvedDir = [System.IO.Path]::GetFullPath($destFolder).TrimEnd('\', '/')
    if (-not (Test-Path $resolvedDir)) { New-Item -ItemType Directory -Path $resolvedDir -Force | Out-Null }

    $normalized = ([string]$rawName) -replace '/', '\'
    $parts = @($normalized -split '\\' | Where-Object { $_ -and $_ -ne '.' -and $_ -ne '..' })
    $leaf = if ($parts.Count -gt 0) { $parts[-1] } else { "" }

    # Strip illegal Windows chars & ASCII control chars
    $clean = ($leaf -replace '[<>:"/\\|?*\x00-\x1F]', '_').Trim().TrimEnd('.', ' ')
    $clean = $clean -replace '\.\.+', '_'

    $ext = [System.IO.Path]::GetExtension($clean)
    $stem = [System.IO.Path]::GetFileNameWithoutExtension($clean)

    if (-not $ext) {
        $ext = Get-ExtensionFromMime $mimeType
    } else {
        $ext = ($ext -replace '[<>:"/\\|?*\x00-\x1F]', '').Trim()
    }

    if ([string]::IsNullOrWhiteSpace($stem) -or $stem -eq "attachment" -or $stem -eq "file") {
        $stem = "AeroDrop_$(Get-Date -Format 'yyyyMMdd_HHmmss')"
    }

    # Guard against reserved DOS device names
    if ($stem -match '^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])$') {
        $stem = "_$stem"
    }

    $candidate = Join-Path $resolvedDir "$stem$ext"
    $counter = 1
    while (Test-Path -LiteralPath $candidate) {
        $candidate = Join-Path $resolvedDir "$stem ($counter)$ext"
        $counter++
    }

    $fullCandidate = [System.IO.Path]::GetFullPath($candidate)
    $prefix = $resolvedDir + [System.IO.Path]::DirectorySeparatorChar
    if (-not $fullCandidate.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Blocked unsafe file path outside destination folder."
    }

    return $fullCandidate
}

# =========================================================================
# 4. Compiled C# Zero-CPU Engine (Keep-Alive HttpClient + Async WS + Power Hook)
# =========================================================================
if (-not ("AeroDropEngine" -as [type])) {
    Add-Type -ReferencedAssemblies @("System.Net.Http", "System.Windows.Forms", "System.Core") -TypeDefinition @'
using System;
using System.IO;
using System.Net;
using System.Net.Http;
using System.Net.NetworkInformation;
using System.Net.WebSockets;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;
using Microsoft.Win32;

public sealed class PowerBroadcastWindow : NativeWindow
{
    private const int WM_POWERBROADCAST = 0x0218;
    private const int PBT_APMSUSPEND = 0x0004;
    private const int PBT_APMRESUMESUSPEND = 0x0007;
    private const int PBT_APMRESUMEAUTOMATIC = 0x0012;

    private readonly Action _onResume;

    public PowerBroadcastWindow(Action onResume)
    {
        _onResume = onResume;
        CreateHandle(new CreateParams());
    }

    protected override void WndProc(ref Message m)
    {
        if (m.Msg == WM_POWERBROADCAST)
        {
            int w = m.WParam.ToInt32();
            if (w == PBT_APMRESUMEAUTOMATIC || w == PBT_APMRESUMESUSPEND)
            {
                if (_onResume != null) _onResume();
            }
        }
        base.WndProc(ref m);
    }
}

public sealed class AeroDropEngine : IDisposable
{
    private readonly HttpClient _http;
    private readonly Control _uiMarshal;
    private readonly Action<string> _onMessageJson;
    private readonly Action<string> _onStatus;
    private readonly Action _onClearSince;

    public volatile string LastMessageId = "";

    private readonly string _wsBaseUrl;
    private readonly Uri _serverOrigin;
    private readonly string _apiKey;
    private readonly int[] _backoffSec = new[] { 1, 2, 5, 15, 30 };

    private CancellationTokenSource _loopCts = new CancellationTokenSource();
    private CancellationTokenSource _connCts;
    private volatile bool _resumePending = false;
    private volatile bool _connected = false;
    private DateTime _lastFrameUtc = DateTime.UtcNow;
    private DateTime _lastWatchdogTickUtc = DateTime.UtcNow;

    private PowerBroadcastWindow _powerWin;
    private PowerModeChangedEventHandler _powerHandler;
    private SessionSwitchEventHandler _sessionHandler;
    private NetworkAddressChangedEventHandler _netHandler;
    private System.Threading.Timer _watchdogTimer;

    public AeroDropEngine(
        string serverUrl,
        string topic,
        string apiKey,
        string initialLastMessageId,
        Control uiMarshal,
        Action<string> onMessageJson,
        Action<string> onStatus,
        Action onClearSince)
    {
        ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12 | (SecurityProtocolType)3072;
        ServicePointManager.DefaultConnectionLimit = 16;

        var handler = new HttpClientHandler { UseProxy = false };
        _http = new HttpClient(handler);
        _http.Timeout = TimeSpan.FromMinutes(30);

        _apiKey = apiKey ?? "";
        LastMessageId = initialLastMessageId ?? "";
        string trimmedUrl = (serverUrl ?? "").Trim().TrimEnd('/');
        Uri parsedOrigin;
        if (Uri.TryCreate(trimmedUrl, UriKind.Absolute, out parsedOrigin))
        {
            _serverOrigin = parsedOrigin;
        }
        string cleanHost = trimmedUrl.Replace("https://", "").Replace("http://", "");
        string scheme = trimmedUrl.StartsWith("http://", StringComparison.OrdinalIgnoreCase) ? "ws://" : "wss://";
        _wsBaseUrl = scheme + cleanHost + "/" + Uri.EscapeDataString(topic) + "/ws";

        _uiMarshal = uiMarshal;
        _onMessageJson = onMessageJson;
        _onStatus = onStatus;
        _onClearSince = onClearSince;

        HookEvents();
    }

    private void HookEvents()
    {
        _powerWin = new PowerBroadcastWindow(TriggerResumeReconnect);

        _powerHandler = (s, e) =>
        {
            if (e.Mode == PowerModes.Resume) TriggerResumeReconnect();
        };
        try { SystemEvents.PowerModeChanged += _powerHandler; } catch {}

        _sessionHandler = (s, e) =>
        {
            if (e.Reason == SessionSwitchReason.SessionUnlock ||
                e.Reason == SessionSwitchReason.SessionLogon ||
                e.Reason == SessionSwitchReason.ConsoleConnect)
            {
                TriggerResumeReconnect();
            }
        };
        try { SystemEvents.SessionSwitch += _sessionHandler; } catch {}

        _netHandler = (s, e) => TriggerResumeReconnect();
        try { NetworkChange.NetworkAddressChanged += _netHandler; } catch {}

        // 60s Keepalive Watchdog + Modern Standby clock-jump check
        _watchdogTimer = new System.Threading.Timer(_ =>
        {
            var now = DateTime.UtcNow;
            double tickGap = (now - _lastWatchdogTickUtc).TotalSeconds;
            _lastWatchdogTickUtc = now;

            if (tickGap > 30)
            {
                TriggerResumeReconnect();
                return;
            }
            if (_connected && (now - _lastFrameUtc).TotalSeconds > 65)
            {
                CancelActiveConnection();
            }
        }, null, TimeSpan.FromSeconds(15), TimeSpan.FromSeconds(15));
    }

    private void TriggerResumeReconnect()
    {
        _resumePending = true;
        CancelActiveConnection();
    }

    private void CancelActiveConnection()
    {
        var c = _connCts;
        if (c != null)
        {
            try { c.Cancel(); } catch {}
        }
    }

    private void PostStatus(string statusText)
    {
        if (_uiMarshal != null && !_uiMarshal.IsDisposed)
        {
            try { _uiMarshal.BeginInvoke((Action)(() => _onStatus(statusText))); } catch {}
        }
    }

    private void PostMessage(string json)
    {
        if (_uiMarshal != null && !_uiMarshal.IsDisposed)
        {
            try { _uiMarshal.BeginInvoke((Action)(() => _onMessageJson(json))); } catch {}
        }
    }

    public void Start()
    {
        Task.Run(() => RunLoopAsync(_loopCts.Token));
    }

    private async Task RunLoopAsync(CancellationToken rootCt)
    {
        int backoffIdx = 0;

        while (!rootCt.IsCancellationRequested)
        {
            if (_resumePending)
            {
                _resumePending = false;
                backoffIdx = 0;
                PostStatus("resuming");
                try { await Task.Delay(2000, rootCt).ConfigureAwait(false); } catch { break; }
            }

            ClientWebSocket ws = null;
            _connCts = CancellationTokenSource.CreateLinkedTokenSource(rootCt);

            try
            {
                ws = new ClientWebSocket();
                ws.Options.KeepAliveInterval = TimeSpan.FromSeconds(20);
                if (!string.IsNullOrEmpty(_apiKey))
                {
                    ws.Options.SetRequestHeader("X-API-Key", _apiKey);
                }

                string since = LastMessageId;
                string query = string.IsNullOrEmpty(since) ? "2m" : Uri.EscapeDataString(since);
                var uri = new Uri(_wsBaseUrl + "?since=" + query);

                PostStatus("connecting");
                await ws.ConnectAsync(uri, _connCts.Token).ConfigureAwait(false);

                _connected = true;
                _lastFrameUtc = DateTime.UtcNow;
                backoffIdx = 0;
                PostStatus("connected");

                var buffer = new byte[65536];
                var seg = new ArraySegment<byte>(buffer);

                while (ws.State == WebSocketState.Open && !_connCts.IsCancellationRequested)
                {
                    using (var ms = new MemoryStream())
                    {
                        WebSocketReceiveResult result;
                        do
                        {
                            result = await ws.ReceiveAsync(seg, _connCts.Token).ConfigureAwait(false);
                            _lastFrameUtc = DateTime.UtcNow;
                            if (result.MessageType == WebSocketMessageType.Close)
                            {
                                break;
                            }
                            if (result.Count > 0)
                            {
                                ms.Write(buffer, 0, result.Count);
                            }
                        } while (!result.EndOfMessage);

                        if (result.MessageType == WebSocketMessageType.Close) break;

                        string msg = Encoding.UTF8.GetString(ms.ToArray());
                        if (!string.IsNullOrWhiteSpace(msg))
                        {
                            PostMessage(msg);
                        }
                    }
                }
            }
            catch (Exception ex)
            {
                string fullMsg = ex.ToString();
                if (fullMsg.Contains("400"))
                {
                    // Stale/expired message ID (>24h cache); reset since token safely
                    LastMessageId = "";
                    if (_onClearSince != null && _uiMarshal != null && !_uiMarshal.IsDisposed)
                    {
                        try { _uiMarshal.BeginInvoke((Action)(() => _onClearSince())); } catch {}
                    }
                    backoffIdx = 0;
                }
            }
            finally
            {
                _connected = false;
                if (ws != null) { try { ws.Dispose(); } catch {} }
                if (_connCts != null) { try { _connCts.Dispose(); } catch {} _connCts = null; }
            }

            if (rootCt.IsCancellationRequested) break;

            if (_resumePending) continue;

            int delaySec = _backoffSec[Math.Min(backoffIdx, _backoffSec.Length - 1)];
            backoffIdx = Math.Min(backoffIdx + 1, _backoffSec.Length - 1);
            PostStatus("reconnecting:" + delaySec);
            try { await Task.Delay(delaySec * 1000, rootCt).ConfigureAwait(false); } catch { break; }
        }
    }

    public async Task DownloadFileAsync(string url, string destinationPath)
    {
        Uri targetUri;
        if (!Uri.TryCreate(url, UriKind.Absolute, out targetUri) ||
            (targetUri.Scheme != Uri.UriSchemeHttps && targetUri.Scheme != Uri.UriSchemeHttp))
        {
            throw new InvalidOperationException("Unsupported download URL scheme.");
        }

        bool isSameOrigin = _serverOrigin != null &&
            string.Equals(targetUri.Scheme, _serverOrigin.Scheme, StringComparison.OrdinalIgnoreCase) &&
            string.Equals(targetUri.Host, _serverOrigin.Host, StringComparison.OrdinalIgnoreCase) &&
            targetUri.Port == _serverOrigin.Port;

        using (var req = new HttpRequestMessage(HttpMethod.Get, targetUri))
        {
            if (isSameOrigin && !string.IsNullOrEmpty(_apiKey))
            {
                req.Headers.Add("X-API-Key", _apiKey);
            }
            using (var resp = await _http.SendAsync(req, HttpCompletionOption.ResponseHeadersRead).ConfigureAwait(false))
            {
                resp.EnsureSuccessStatusCode();
                using (var src = await resp.Content.ReadAsStreamAsync().ConfigureAwait(false))
                using (var dst = new FileStream(destinationPath, FileMode.CreateNew, FileAccess.Write, FileShare.None, 65536, true))
                {
                    await src.CopyToAsync(dst, 65536).ConfigureAwait(false);
                    await dst.FlushAsync().ConfigureAwait(false);
                }
            }
        }
    }

    public void Dispose()
    {
        try { _loopCts.Cancel(); } catch {}
        try { if (_watchdogTimer != null) _watchdogTimer.Dispose(); } catch {}
        try { if (_powerWin != null) _powerWin.DestroyHandle(); } catch {}
        try { if (_powerHandler != null) SystemEvents.PowerModeChanged -= _powerHandler; } catch {}
        try { if (_sessionHandler != null) SystemEvents.SessionSwitch -= _sessionHandler; } catch {}
        try { if (_netHandler != null) NetworkChange.NetworkAddressChanged -= _netHandler; } catch {}
        try { _http.Dispose(); } catch {}
    }
}
'@
}

# =========================================================================
# 5. Tray UI, Banner Trigger & Message Handling
# =========================================================================
function Get-DirDisplay([string]$path) {
    if (-not $path) { return "Downloads" }
    if ($path.Length -gt 35) { return "..." + $path.Substring($path.Length - 30) }
    return $path
}

function Create-AirDropIcon {
    $bmp = New-Object System.Drawing.Bitmap 32, 32
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias

    $brush = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(10, 132, 255))
    $g.FillEllipse($brush, 2, 2, 28, 28)

    $pen = New-Object System.Drawing.Pen ([System.Drawing.Color]::White, 2.2)
    $pen.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
    $pen.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
    $g.DrawArc($pen, 6, 6, 20, 20, 205, 130)
    $g.DrawArc($pen, 9, 9, 14, 14, 205, 130)

    $g.FillEllipse([System.Drawing.Brushes]::White, 14, 19, 4, 4)
    $g.Dispose()

    return [System.Drawing.Icon]::FromHandle($bmp.GetHicon())
}

$script:bannerProc = $null

function Trigger-Banner {
    param(
        [string]$Title = "AirDrop",
        [string]$Subtitle = "AeroDrop",
        [string]$FileName = "",
        [string]$FilePath = "",
        [string]$ThumbnailPath = "",
        [string]$LinkUrl = "",
        [string]$TextContent = "",
        [string]$ActionType = "File",
        [int]$ItemCount = 1,
        [string]$BatchPaths = ""
    )

    if (-not (Test-Path $BannerScript)) { return }

    if ($script:bannerProc -and -not $script:bannerProc.HasExited) {
        try { $script:bannerProc.Kill() } catch {}
    }

    $payloadObj = @{
        Title       = $Title
        Subtitle    = $Subtitle
        FileName    = $FileName
        TextContent = $TextContent
        LinkUrl     = $LinkUrl
        Language    = $script:config.Language
    } | ConvertTo-Json -Compress
    $payloadB64 = [System.Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($payloadObj))

    $argList = @(
        "-NoProfile",
        "-ExecutionPolicy", "Bypass",
        "-WindowStyle", "Hidden",
        "-STA",
        "-File", "`"$BannerScript`"",
        "-ActionType", "`"$ActionType`"",
        "-ItemCount", "$ItemCount",
        "-Language", "`"$($script:config.Language)`"",
        "-PayloadB64", "`"$payloadB64`""
    )
    if ($FilePath)      { $argList += "-FilePath", "`"$FilePath`"" }
    if ($ThumbnailPath) { $argList += "-ThumbnailPath", "`"$ThumbnailPath`"" }
    if ($BatchPaths)    { $argList += "-BatchPaths", "`"$BatchPaths`"" }

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = "powershell.exe"
    $psi.Arguments = $argList -join " "
    $psi.WindowStyle = [System.Diagnostics.ProcessWindowStyle]::Hidden
    $psi.CreateNoWindow = $true
    $psi.UseShellExecute = $false
    $script:bannerProc = [System.Diagnostics.Process]::Start($psi)
}

$script:UiStrings = @{
    en = @{
        Starting       = "Starting..."
        Active         = "Active"
        Connecting     = "Connecting..."
        Connected      = "Active - Connected"
        Resuming       = "Reconnecting after wake..."
        Reconnecting   = "Reconnecting ({0})..."
        MissingCfgTip  = "AeroDrop (Missing config.json)"
        MissingCfgHdr  = "AeroDrop (Not configured)"
        MissingCfgBody = "Please configure ServerUrl, ApiKey and Topic in:"
        SendFiles      = "Send Files..."
        ChooseFiles    = "Select files to send via AeroDrop"
        ManageWeb      = "Manage Devices (Web)"
        SavePath       = "Save Path: {0}"
        ChangeFolder   = "Change Save Folder..."
        FolderPrompt   = "Choose where incoming AeroDrop files should be saved"
        FolderUpdated  = "Save folder updated to:"
        ResetDir       = "Reset to Downloads"
        AskEveryTime   = "Ask where to save every file"
        OpenFolder     = "Open Folder in Explorer"
        LanguageMenu   = "Language"
        Exit           = "Exit"
        AllFilesFilter = "All Files (*.*)|*.*"
        BatchPhotos    = "{0} new photos"
        BatchMixed     = "{0} items ({1} photos)"
        BatchFiles     = "{0} new files"
        BatchItemsSub  = "{0} items"
    }
    he = @{
        Starting       = "מאתחל..."
        Active         = "פעיל"
        Connecting     = "מתחבר..."
        Connected      = "פעיל - מחובר"
        Resuming       = "מתחבר מחדש לאחר שינה..."
        Reconnecting   = "ממתין לחיבור מחדש ({0})..."
        MissingCfgTip  = "AeroDrop (חסרה הגדרת config.json)"
        MissingCfgHdr  = "AeroDrop (לא מוגדר)"
        MissingCfgBody = "נא להגדיר ServerUrl, ApiKey ו-Topic בתוך:"
        SendFiles      = "שלח קבצים..."
        ChooseFiles    = "בחר קבצים לשליחה דרך AeroDrop"
        ManageWeb      = "נהל מכשירים (Web)"
        SavePath       = "נתיב שמירה: {0}"
        ChangeFolder   = "שנה תיקיית שמירה..."
        FolderPrompt   = "בחר היכן יישמרו קבצים שמתקבלים מ-AeroDrop"
        FolderUpdated  = "תיקיית השמירה נשמרה ל:"
        ResetDir       = "החזר לתיקיית הורדות (Downloads)"
        AskEveryTime   = "שאל איפה לשמור בכל קובץ"
        OpenFolder     = "פתח תיקייה בסייר הקבצים"
        LanguageMenu   = "שפה / Language"
        Exit           = "יציאה"
        AllFilesFilter = "כל הקבצים (*.*)|*.*"
        BatchPhotos    = "{0} תמונות חדשות"
        BatchMixed     = "{0} פריטים ({1} תמונות)"
        BatchFiles     = "{0} קבצים חדשים"
        BatchItemsSub  = "{0} פריטים"
    }
}

function Get-UiText([string]$key) {
    $lang = if ($script:config.Language -eq "he") { "he" } else { "en" }
    $val = $script:UiStrings[$lang][$key]
    if ($null -eq $val) { $val = $script:UiStrings["en"][$key] }
    return [string]$val
}

$script:lastStatusRaw = "Starting"

function Format-TrayStatus([string]$rawCode) {
    $label = switch -regex ($rawCode) {
        "^Starting$"          { Get-UiText "Starting"; break }
        "^Active$"            { Get-UiText "Active"; break }
        "^connecting$"        { Get-UiText "Connecting"; break }
        "^connected$"         { Get-UiText "Connected"; break }
        "^resuming$"          { Get-UiText "Resuming"; break }
        "^reconnecting:(.+)$" { (Get-UiText "Reconnecting") -f $Matches[1]; break }
        default               { $rawCode }
    }
    $full = "AeroDrop ($label)"
    if ($full.Length -gt 63) { $full = $full.Substring(0, 63) }
    return $full
}

# Hidden WinForms marshal control for zero-CPU event loop
$syncControl = New-Object System.Windows.Forms.Control
$syncControl.CreateControl()

$notifyIcon = New-Object System.Windows.Forms.NotifyIcon
$notifyIcon.Icon = Create-AirDropIcon
$notifyIcon.Text = Format-TrayStatus "Starting"
$notifyIcon.Visible = $true

$contextMenu = New-Object System.Windows.Forms.ContextMenu
$headerItem = New-Object System.Windows.Forms.MenuItem(Format-TrayStatus "Active")
$headerItem.Enabled = $false
$contextMenu.MenuItems.Add($headerItem) | Out-Null
$contextMenu.MenuItems.Add("-") | Out-Null

$sendFilesItem = New-Object System.Windows.Forms.MenuItem((Get-UiText "SendFiles"))
$sendFilesItem.Add_Click({
    $ofd = New-Object System.Windows.Forms.OpenFileDialog
    $ofd.Title = Get-UiText "ChooseFiles"
    $ofd.Multiselect = $true
    if ($ofd.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK -and $ofd.FileNames.Count -gt 0) {
        $argsList = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-WindowStyle", "Hidden", "-STA", "-File", "`"$PickerScript`"", "-ConfigPath", "`"$ConfigFile`"", "-FilePaths") + ($ofd.FileNames | ForEach-Object { "`"$_`"" })
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = "powershell.exe"
        $psi.Arguments = $argsList -join " "
        $psi.WindowStyle = [System.Diagnostics.ProcessWindowStyle]::Hidden
        $psi.CreateNoWindow = $true
        $psi.UseShellExecute = $false
        [System.Diagnostics.Process]::Start($psi) | Out-Null
    }
})
$contextMenu.MenuItems.Add($sendFilesItem) | Out-Null

$manageWebItem = New-Object System.Windows.Forms.MenuItem((Get-UiText "ManageWeb"))
$manageWebItem.Add_Click({
    $url = if ($script:config.WebAppUrl) { $script:config.WebAppUrl } else { $script:config.ServerUrl }
    if ($url) { Start-Process $url }
})
$contextMenu.MenuItems.Add($manageWebItem) | Out-Null

$contextMenu.MenuItems.Add("-") | Out-Null

$currentDirItem = New-Object System.Windows.Forms.MenuItem(((Get-UiText "SavePath") -f (Get-DirDisplay $script:config.SaveDirectory)))
$currentDirItem.Add_Click({
    $dir = if (Test-Path $script:config.SaveDirectory) { $script:config.SaveDirectory } else { $defaultDownloads }
    Start-Process explorer.exe $dir
})
$contextMenu.MenuItems.Add($currentDirItem) | Out-Null

$changeFolderItem = New-Object System.Windows.Forms.MenuItem((Get-UiText "ChangeFolder"))
$changeFolderItem.Add_Click({
    $fbd = New-Object System.Windows.Forms.FolderBrowserDialog
    $fbd.Description = Get-UiText "FolderPrompt"
    $fbd.SelectedPath = $script:config.SaveDirectory
    $fbd.ShowNewFolderButton = $true

    $topForm = New-Object System.Windows.Forms.Form
    $topForm.TopMost = $true
    $topForm.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen

    if ($fbd.ShowDialog($topForm) -eq [System.Windows.Forms.DialogResult]::OK) {
        $script:config.SaveDirectory = $fbd.SelectedPath
        Save-Config
        $currentDirItem.Text = (Get-UiText "SavePath") -f (Get-DirDisplay $fbd.SelectedPath)
        $notifyIcon.ShowBalloonTip(3000, "AeroDrop", "$(Get-UiText 'FolderUpdated')`n$($fbd.SelectedPath)", [System.Windows.Forms.ToolTipIcon]::Info)
    }
    $topForm.Dispose()
})
$contextMenu.MenuItems.Add($changeFolderItem) | Out-Null

$resetDirItem = New-Object System.Windows.Forms.MenuItem((Get-UiText "ResetDir"))
$resetDirItem.Add_Click({
    $script:config.SaveDirectory = $defaultDownloads
    Save-Config
    $currentDirItem.Text = (Get-UiText "SavePath") -f (Get-DirDisplay $defaultDownloads)
})
$contextMenu.MenuItems.Add($resetDirItem) | Out-Null

$contextMenu.MenuItems.Add("-") | Out-Null

$askItem = New-Object System.Windows.Forms.MenuItem((Get-UiText "AskEveryTime"))
$askItem.Checked = [bool]$script:config.AskEveryTime
$askItem.Add_Click({
    $script:config.AskEveryTime = -not $script:config.AskEveryTime
    $askItem.Checked = $script:config.AskEveryTime
    Save-Config
})
$contextMenu.MenuItems.Add($askItem) | Out-Null

$openFolderItem = New-Object System.Windows.Forms.MenuItem((Get-UiText "OpenFolder"))
$openFolderItem.Add_Click({
    $dir = if (Test-Path $script:config.SaveDirectory) { $script:config.SaveDirectory } else { $defaultDownloads }
    Start-Process explorer.exe $dir
})
$contextMenu.MenuItems.Add($openFolderItem) | Out-Null

$langMenuItem = New-Object System.Windows.Forms.MenuItem((Get-UiText "LanguageMenu"))
$langEnItem = New-Object System.Windows.Forms.MenuItem("English")
$langEnItem.RadioCheck = $true
$langEnItem.Checked = ($script:config.Language -ne "he")
$langHeItem = New-Object System.Windows.Forms.MenuItem("עברית (Hebrew)")
$langHeItem.RadioCheck = $true
$langHeItem.Checked = ($script:config.Language -eq "he")

function Update-TrayLanguage {
    $langEnItem.Checked   = ($script:config.Language -ne "he")
    $langHeItem.Checked   = ($script:config.Language -eq "he")
    $sendFilesItem.Text   = Get-UiText "SendFiles"
    $manageWebItem.Text   = Get-UiText "ManageWeb"
    $currentDirItem.Text  = (Get-UiText "SavePath") -f (Get-DirDisplay $script:config.SaveDirectory)
    $changeFolderItem.Text = Get-UiText "ChangeFolder"
    $resetDirItem.Text    = Get-UiText "ResetDir"
    $askItem.Text         = Get-UiText "AskEveryTime"
    $openFolderItem.Text  = Get-UiText "OpenFolder"
    $langMenuItem.Text    = Get-UiText "LanguageMenu"
    $exitItem.Text        = Get-UiText "Exit"
    if (-not $script:config.ServerUrl -or -not $script:config.Topic -or -not $script:config.ApiKey) {
        $notifyIcon.Text = Get-UiText "MissingCfgTip"
        $headerItem.Text = Get-UiText "MissingCfgHdr"
    } else {
        $formatted = Format-TrayStatus $script:lastStatusRaw
        $notifyIcon.Text = $formatted
        $headerItem.Text = $formatted
    }
}

$langEnItem.Add_Click({
    $script:config.Language = "en"
    Save-Config
    Update-TrayLanguage
})
$langHeItem.Add_Click({
    $script:config.Language = "he"
    Save-Config
    Update-TrayLanguage
})
$langMenuItem.MenuItems.Add($langEnItem) | Out-Null
$langMenuItem.MenuItems.Add($langHeItem) | Out-Null
$contextMenu.MenuItems.Add($langMenuItem) | Out-Null

$contextMenu.MenuItems.Add("-") | Out-Null

$script:engine = $null
$appContext = New-Object System.Windows.Forms.ApplicationContext

$exitItem = New-Object System.Windows.Forms.MenuItem((Get-UiText "Exit"))
$exitItem.Add_Click({
    if ($script:engine) { try { $script:engine.Dispose() } catch {} }
    $notifyIcon.Visible = $false
    $notifyIcon.Dispose()
    $appContext.ExitThread()
})
$contextMenu.MenuItems.Add($exitItem) | Out-Null

$contextMenu.Add_Popup({
    Update-TrayLanguage
    $askItem.Checked = [bool]$script:config.AskEveryTime
    $manageWebItem.Enabled = [bool]($script:config.WebAppUrl -or $script:config.ServerUrl)
})

$notifyIcon.ContextMenu = $contextMenu
$notifyIcon.Add_DoubleClick({
    $dir = if (Test-Path $script:config.SaveDirectory) { $script:config.SaveDirectory } else { $defaultDownloads }
    Start-Process explorer.exe $dir
})

# Batching queue for multi-item bursts
$script:batchQueue = [System.Collections.ArrayList]::new()
$script:batchTimer = New-Object System.Windows.Forms.Timer
$script:batchTimer.Interval = 950
$script:batchTimer.Add_Tick({
    $script:batchTimer.Stop()
    if ($script:batchQueue.Count -eq 0) { return }

    $items = @($script:batchQueue)
    $script:batchQueue.Clear()

    if ($items.Count -eq 1) {
        $it = $items[0]
        Trigger-Banner -Title "AirDrop" -Subtitle $it.Subtitle -FileName $it.FileName -FilePath $it.FilePath -ThumbnailPath $it.ThumbnailPath -ActionType "File" -ItemCount 1
    } else {
        $count = $items.Count
        $imageCount = @($items | Where-Object { $_.IsImage }).Count
        $batchLabel = if ($imageCount -eq $count) {
            (Get-UiText "BatchPhotos") -f $count
        } elseif ($imageCount -gt 0) {
            (Get-UiText "BatchMixed") -f $count, $imageCount
        } else {
            (Get-UiText "BatchFiles") -f $count
        }
        $lastItem = $items[-1]
        $firstItem = $items[0]
        $thumb = if ($lastItem.ThumbnailPath) { $lastItem.ThumbnailPath } else { $firstItem.ThumbnailPath }
        $subtitle = "$($firstItem.Subtitle) • $((Get-UiText 'BatchItemsSub') -f $count)"
        $allPaths = ($items | ForEach-Object { $_.FilePath }) -join "|"

        Trigger-Banner -Title "AirDrop" -Subtitle $subtitle -FileName $batchLabel -FilePath $firstItem.FilePath -ThumbnailPath $thumb -ActionType "File" -ItemCount $count -BatchPaths $allPaths
    }
})

$script:processedIds = New-Object 'System.Collections.Generic.HashSet[string]'
$script:activeDownloads = [System.Collections.ArrayList]::new()

function Complete-FileArrival([string]$savePath, [string]$subtitle) {
    $fileName = [System.IO.Path]::GetFileName($savePath)
    $ext = [System.IO.Path]::GetExtension($savePath)
    $thumbPath = ""
    $isImage = ($ext -match "\.(jpg|jpeg|png|bmp|gif|webp)$")
    if ($isImage) {
        try {
            $img = [System.Drawing.Image]::FromFile($savePath)
            $thumb = $img.GetThumbnailImage(96, 96, $null, [IntPtr]::Zero)
            $thumbPath = [System.IO.Path]::Combine($env:TEMP, "thumb_$([System.IO.Path]::GetFileNameWithoutExtension($fileName)).png")
            $thumb.Save($thumbPath, [System.Drawing.Imaging.ImageFormat]::Png)
            $img.Dispose()
            $thumb.Dispose()
        } catch {}
    }

    $script:batchQueue.Add(@{
        FileName      = $fileName
        FilePath      = $savePath
        ThumbnailPath = $thumbPath
        Subtitle      = $subtitle
        IsImage       = $isImage
    }) | Out-Null

    $script:batchTimer.Stop()
    $script:batchTimer.Start()
}

$onStatusCb = [System.Action[string]]{
    param($statusCode)
    $script:lastStatusRaw = $statusCode
    $full = Format-TrayStatus $statusCode
    $notifyIcon.Text = $full
    $headerItem.Text = $full
}

$onMessageCb = [System.Action[string]]{
    param($jsonStr)
    $data = $null
    try { $data = $jsonStr | ConvertFrom-Json } catch { return }
    if (-not $data) { return }

    if ($data.id -and $data.event -eq "message") {
        if ($script:engine) { $script:engine.LastMessageId = $data.id }
        Save-State $data.id
    }

    if ($data.event -ne "message") { return }

    if ($data.id) {
        if ($script:processedIds.Contains($data.id)) { return }
        $script:processedIds.Add($data.id) | Out-Null
        if ($script:processedIds.Count -gt 500) { $script:processedIds.Clear() }
    }

    $subtitle = if ($data.title) { [string]$data.title } else { "AeroDrop" }

    # 1. File / Photo attachment -> Async Keep-Alive Download
    if ($data.attachment -and $data.attachment.url) {
        $destFolder = if (Test-Path $script:config.SaveDirectory) { $script:config.SaveDirectory } else { $defaultDownloads }
        try {
            $savePath = Resolve-SafeDestinationPath -rawName ([string]$data.attachment.name) -mimeType ([string]$data.attachment.type) -destFolder $destFolder
        } catch {
            return
        }

        if ($script:config.AskEveryTime) {
            $sfd = New-Object System.Windows.Forms.SaveFileDialog
            $sfd.FileName = [System.IO.Path]::GetFileName($savePath)
            $sfd.InitialDirectory = $destFolder
            $sfd.Filter = Get-UiText "AllFilesFilter"
            if ($sfd.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
                $savePath = $sfd.FileName
            } else {
                return
            }
        }

        $dlTask = $script:engine.DownloadFileAsync([string]$data.attachment.url, $savePath)
        $dlTimer = New-Object System.Windows.Forms.Timer
        $dlTimer.Interval = 50
        $dlTimer.Tag = @{ Task = $dlTask; SavePath = $savePath; Subtitle = $subtitle }
        $dlTimer.Add_Tick({
            param($s, $e)
            $meta = $s.Tag
            if (-not $meta.Task.IsCompleted) { return }
            $s.Stop()
            $s.Dispose()
            if (-not $meta.Task.IsFaulted -and (Test-Path -LiteralPath $meta.SavePath)) {
                Complete-FileArrival -savePath $meta.SavePath -subtitle $meta.Subtitle
            }
        })
        $dlTimer.Start()

    # 2. URL Link
    } elseif ($data.message -and (([string]$data.message).Trim() -match "^https?://")) {
        $link = ([string]$data.message).Trim()
        if ($script:batchQueue.Count -gt 0) {
            $destFolder = if (Test-Path $script:config.SaveDirectory) { $script:config.SaveDirectory } else { $defaultDownloads }
            $linkFile = Resolve-SafeDestinationPath -rawName "AeroDrop_Link_$(Get-Date -Format 'yyyyMMdd_HHmmss').url" -mimeType "text/plain" -destFolder $destFolder
            "[InternetShortcut]`nURL=$link" | Out-File -FilePath $linkFile -Encoding ASCII
            $script:batchQueue.Add(@{
                FileName      = [System.IO.Path]::GetFileName($linkFile)
                FilePath      = $linkFile
                ThumbnailPath = ""
                Subtitle      = $subtitle
                IsImage       = $false
            }) | Out-Null
            $script:batchTimer.Stop()
            $script:batchTimer.Start()
        } else {
            Trigger-Banner -Title "AirDrop" -Subtitle $subtitle -FileName $link -LinkUrl $link -ActionType "Link"
        }

    # 3. Plain Text
    } elseif ($data.message) {
        $txt = [string]$data.message
        if ($script:config.AutoCopyText) {
            try { [System.Windows.Forms.Clipboard]::SetText($txt) } catch {}
        }
        if ($script:batchQueue.Count -gt 0) {
            $destFolder = if (Test-Path $script:config.SaveDirectory) { $script:config.SaveDirectory } else { $defaultDownloads }
            $txtFile = Resolve-SafeDestinationPath -rawName "AeroDrop_Note_$(Get-Date -Format 'yyyyMMdd_HHmmss').txt" -mimeType "text/plain" -destFolder $destFolder
            [System.IO.File]::WriteAllText($txtFile, $txt, [System.Text.UTF8Encoding]::new($false))
            $script:batchQueue.Add(@{
                FileName      = [System.IO.Path]::GetFileName($txtFile)
                FilePath      = $txtFile
                ThumbnailPath = ""
                Subtitle      = $subtitle
                IsImage       = $false
            }) | Out-Null
            $script:batchTimer.Stop()
            $script:batchTimer.Start()
        } else {
            Trigger-Banner -Title "AirDrop" -Subtitle $subtitle -FileName $txt -TextContent $txt -ActionType "Text"
        }
    }
}

$clearSinceCb = [System.Action]{ Save-State "" }

if (-not $script:config.ServerUrl -or -not $script:config.Topic -or -not $script:config.ApiKey) {
    $notifyIcon.Text = Get-UiText "MissingCfgTip"
    $headerItem.Text = Get-UiText "MissingCfgHdr"
    $notifyIcon.ShowBalloonTip(5000, "AeroDrop", "$(Get-UiText 'MissingCfgBody')`n$ConfigFile", [System.Windows.Forms.ToolTipIcon]::Warning)
} else {
    $script:engine = [AeroDropEngine]::new(
        $script:config.ServerUrl,
        $script:config.Topic,
        $script:config.ApiKey,
        $script:lastMessageId,
        $syncControl,
        $onMessageCb,
        $onStatusCb,
        $clearSinceCb
    )
    $script:engine.Start()
}

[System.Windows.Forms.Application]::Run($appContext)

if ($script:engine) { try { $script:engine.Dispose() } catch {} }
try { $listenerMutex.ReleaseMutex() } catch {}
$listenerMutex.Dispose()
