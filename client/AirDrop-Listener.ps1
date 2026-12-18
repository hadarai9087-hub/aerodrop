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
$BannerScript   = if (Test-Path (Join-Path $LocalBase "Show-AirDropBanner.ps1")) { Join-Path $LocalBase "Show-AirDropBanner.ps1" } else { Join-Path $ScriptDir "Show-AirDropBanner.ps1" }
$PickerScript   = if (Test-Path (Join-Path $LocalBase "Show-QuickPicker.ps1")) { Join-Path $LocalBase "Show-QuickPicker.ps1" } else { Join-Path $ScriptDir "Show-QuickPicker.ps1" }
$TrayMenuScript = if (Test-Path (Join-Path $LocalBase "TrayMenu.ps1")) { Join-Path $LocalBase "TrayMenu.ps1" } else { Join-Path $ScriptDir "TrayMenu.ps1" }
if (Test-Path $TrayMenuScript) { . $TrayMenuScript }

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
    Add-Type -ReferencedAssemblies @("System.Net.Http", "System.Windows.Forms", "System.Core", "System.Drawing") -TypeDefinition @'
using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Net;
using System.Net.Http;
using System.Net.NetworkInformation;
using System.Net.WebSockets;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;
using Microsoft.Win32;

[ComImport, InterfaceType(ComInterfaceType.InterfaceIsIUnknown), Guid("bcc18b79-ba16-442f-80c4-8a59c30c463b")]
internal interface IShellItemImageFactory
{
    [PreserveSig]
    int GetImage([In, MarshalAs(UnmanagedType.Struct)] SIZE size, [In] int flags, [Out] out IntPtr phbm);
}

[StructLayout(LayoutKind.Sequential)]
internal struct SIZE
{
    public int cx;
    public int cy;
}

public static class ShellThumbExtractor
{
    [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
    private static extern void SHCreateItemFromParsingName(
        string pszPath,
        IntPtr pbc,
        ref Guid riid,
        [MarshalAs(UnmanagedType.Interface)] out IShellItemImageFactory ppv);

    [DllImport("gdi32.dll")]
    private static extern bool DeleteObject(IntPtr hObject);

    public static bool TrySaveThumbnail(string filePath, string outPng, int width, int height)
    {
        IntPtr hBmp = IntPtr.Zero;
        try
        {
            Guid iid = new Guid("bcc18b79-ba16-442f-80c4-8a59c30c463b");
            IShellItemImageFactory factory;
            SHCreateItemFromParsingName(filePath, IntPtr.Zero, ref iid, out factory);
            SIZE sz = new SIZE { cx = width, cy = height };
            int hr = factory.GetImage(sz, 0x08 | 0x01, out hBmp);
            if (hr != 0 || hBmp == IntPtr.Zero) return false;
            using (Bitmap raw = Image.FromHbitmap(hBmp))
            {
                raw.Save(outPng, ImageFormat.Png);
            }
            return true;
        }
        catch
        {
            return false;
        }
        finally
        {
            if (hBmp != IntPtr.Zero) DeleteObject(hBmp);
        }
    }
}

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
    $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality

    # Squircle background gradient matching AeroDrop app mark (#0A84FF -> #0055D4)
    $path = New-Object System.Drawing.Drawing2D.GraphicsPath
    $path.AddArc(2, 2, 14, 14, 180, 90)
    $path.AddArc(16, 2, 14, 14, 270, 90)
    $path.AddArc(16, 16, 14, 14, 0, 90)
    $path.AddArc(2, 16, 14, 14, 90, 90)
    $path.CloseFigure()

    $rect = New-Object System.Drawing.RectangleF(2, 2, 28, 28)
    $grad = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
        $rect,
        [System.Drawing.Color]::FromArgb(10, 132, 255),
        [System.Drawing.Color]::FromArgb(0, 85, 212),
        45.0
    )
    $g.FillPath($grad, $path)

    $penOuter = New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(212, 255, 255, 255), 1.9)
    $penOuter.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
    $penOuter.EndCap   = [System.Drawing.Drawing2D.LineCap]::Round

    $penInner = New-Object System.Drawing.Pen ([System.Drawing.Color]::White, 1.9)
    $penInner.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
    $penInner.EndCap   = [System.Drawing.Drawing2D.LineCap]::Round

    $g.DrawArc($penOuter, 4.1, 9.1, 23.8, 23.8, 225, 90)
    $g.DrawArc($penInner, 7.8, 12.8, 16.4, 16.4, 225, 90)
    $g.DrawArc($penInner, 11.5, 16.5, 9.0, 9.0, 225, 90)
    $g.FillEllipse([System.Drawing.Brushes]::White, 14.3, 19.3, 3.4, 3.4)

    $penOuter.Dispose()
    $penInner.Dispose()
    $grad.Dispose()
    $path.Dispose()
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
        [string]$BatchPaths = "",
        [object[]]$Items = @()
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
        Items       = @($Items)
    } | ConvertTo-Json -Depth 6 -Compress

    $payloadFile = Join-Path $env:TEMP ("aerodrop_banner_" + [Guid]::NewGuid().ToString("N").Substring(0, 10) + ".json")
    [System.IO.File]::WriteAllText($payloadFile, $payloadObj, [System.Text.UTF8Encoding]::new($false))

    $argList = @(
        "-NoProfile",
        "-ExecutionPolicy", "Bypass",
        "-WindowStyle", "Hidden",
        "-STA",
        "-File", "`"$BannerScript`"",
        "-ActionType", "`"$ActionType`"",
        "-ItemCount", "$ItemCount",
        "-Language", "`"$($script:config.Language)`"",
        "-PayloadFile", "`"$payloadFile`""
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

# Hidden WinForms marshal control + WPF Dispatcher for zero-CPU event loop
$syncControl = New-Object System.Windows.Forms.Control
$syncControl.CreateControl()
$script:uiDispatcher = [System.Windows.Threading.Dispatcher]::CurrentDispatcher

$notifyIcon = New-Object System.Windows.Forms.NotifyIcon
$notifyIcon.Icon = Create-AirDropIcon
$notifyIcon.Text = Format-TrayStatus "Starting"
$notifyIcon.Visible = $true

function Update-TrayTooltip {
    if (-not $script:config.ServerUrl -or -not $script:config.Topic -or -not $script:config.ApiKey) {
        $notifyIcon.Text = Get-UiText "MissingCfgTip"
    } else {
        $notifyIcon.Text = Format-TrayStatus $script:lastStatusRaw
    }
}

$script:engine = $null

$actionSendFiles = {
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
}

$actionManageWeb = {
    $url = if ($script:config.WebAppUrl) { $script:config.WebAppUrl } else { $script:config.ServerUrl }
    if ($url) { Start-Process $url }
}

$actionOpenFolder = {
    $dir = if (Test-Path $script:config.SaveDirectory) { $script:config.SaveDirectory } else { $defaultDownloads }
    Start-Process explorer.exe $dir
}

$actionChangeFolder = {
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
        $notifyIcon.ShowBalloonTip(3000, "AeroDrop", "$(Get-UiText 'FolderUpdated')`n$($fbd.SelectedPath)", [System.Windows.Forms.ToolTipIcon]::Info)
    }
    $topForm.Dispose()
}

$actionResetFolder = {
    $script:config.SaveDirectory = $defaultDownloads
    Save-Config
}

$actionQuitApp = {
    if ($script:engine) { try { $script:engine.Dispose() } catch {} }
    $notifyIcon.Visible = $false
    $notifyIcon.Dispose()
    $script:uiDispatcher.BeginInvokeShutdown([System.Windows.Threading.DispatcherPriority]::Background)
}

$listenerPath = if ($PSCommandPath) { $PSCommandPath } else { Join-Path $ScriptDir "AirDrop-Listener.ps1" }

$notifyIcon.Add_MouseUp({
    param($sender, $e)
    if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Left -or $e.Button -eq [System.Windows.Forms.MouseButtons]::Right) {
        if (Get-Command Show-AeroDropTrayMenu -ErrorAction SilentlyContinue) {
            Show-AeroDropTrayMenu `
                -AnchorPoint ([System.Windows.Forms.Cursor]::Position) `
                -ListenerScriptPath $listenerPath `
                -OnSendFiles $actionSendFiles `
                -OnManageWeb $actionManageWeb `
                -OnChangeFolder $actionChangeFolder `
                -OnResetFolder $actionResetFolder `
                -OnOpenFolder $actionOpenFolder `
                -OnLanguageChanged { Update-TrayTooltip } `
                -OnQuit $actionQuitApp
        } else {
            & $actionOpenFolder
        }
    }
})

# Batching queue for single & multi-item bursts (photos, videos, files, text, links)
$script:batchQueue = [System.Collections.ArrayList]::new()
$script:activeDownloads = 0
$script:batchWaitTicks = 0
$script:batchTimer = New-Object System.Windows.Forms.Timer
$script:batchTimer.Interval = 700
$script:batchTimer.Add_Tick({
    $script:batchTimer.Stop()
    if ($script:batchQueue.Count -eq 0) { return }

    if ($script:activeDownloads -gt 0 -and $script:batchWaitTicks -lt 10) {
        $script:batchWaitTicks++
        $script:batchTimer.Interval = 450
        $script:batchTimer.Start()
        return
    }
    $script:batchWaitTicks = 0

    $items = @($script:batchQueue)
    $script:batchQueue.Clear()

    if ($items.Count -eq 1) {
        $it = $items[0]
        Trigger-Banner -Title "AirDrop" -Subtitle $it.Subtitle -FileName $it.FileName `
            -FilePath $it.FilePath -ThumbnailPath $it.ThumbnailPath `
            -LinkUrl $it.LinkUrl -TextContent $it.TextContent `
            -ActionType $it.Kind -ItemCount 1 -Items $items
    } else {
        $count = $items.Count
        $firstItem = $items[0]
        $fileItems = @($items | Where-Object { $_.FilePath })
        $mediaItem = @($items | Where-Object { $_.ThumbnailPath })[-1]
        $firstPath = if ($fileItems.Count -gt 0) { $fileItems[0].FilePath } else { "" }
        $thumb = if ($mediaItem) { $mediaItem.ThumbnailPath } else { "" }
        $allPaths = ($fileItems | ForEach-Object { $_.FilePath }) -join "|"

        Trigger-Banner -Title "AirDrop" -Subtitle $firstItem.Subtitle -FileName "" `
            -FilePath $firstPath -ThumbnailPath $thumb `
            -ActionType "Collection" -ItemCount $count -BatchPaths $allPaths -Items $items
    }
})

$script:processedIds = New-Object 'System.Collections.Generic.HashSet[string]'

function Queue-BurstItem([hashtable]$item) {
    $script:batchQueue.Add($item) | Out-Null
    $script:batchWaitTicks = 0
    $script:batchTimer.Stop()
    $script:batchTimer.Interval = 700
    $script:batchTimer.Start()
}

function Read-SafeTextFileContent([string]$path) {
    if (-not $path -or -not (Test-Path -LiteralPath $path)) { return $null }
    try {
        $fi = Get-Item -LiteralPath $path
        if ($fi.Length -le 0) { return "" }
        if ($fi.Length -gt 2097152) { return $null }
        $bytes = [System.IO.File]::ReadAllBytes($path)
        $hasBom16 = ($bytes.Length -ge 2 -and (($bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) -or ($bytes[0] -eq 0xFE -and $bytes[1] -eq 0xFF)))
        if (-not $hasBom16) {
            for ($i = 0; $i -lt $bytes.Length; $i++) {
                if ($bytes[$i] -eq 0) { return $null }
            }
        }
        $sr = New-Object System.IO.StreamReader($path, [System.Text.Encoding]::UTF8, $true)
        $txt = $sr.ReadToEnd()
        $sr.Close()
        if ($txt.Contains([char]0xFFFD)) {
            $txt1255 = [System.Text.Encoding]::GetEncoding(1255).GetString($bytes)
            if (-not $txt1255.Contains([char]0xFFFD)) { return $txt1255 }
        }
        return $txt
    } catch {
        return $null
    }
}

function New-ItemThumbnail([string]$savePath, [string]$kind) {
    $thumbPath = ""
    if ($kind -eq "Photo" -or $kind -eq "Video" -or ([System.IO.Path]::GetExtension($savePath) -match "^\.pdf$")) {
        $thumbPath = [System.IO.Path]::Combine($env:TEMP, "aerodrop_thumb_" + [Guid]::NewGuid().ToString("N").Substring(0, 10) + ".png")
        $okShell = $false
        try { $okShell = [ShellThumbExtractor]::TrySaveThumbnail($savePath, $thumbPath, 360, 420) } catch {}
        if (-not $okShell -and $kind -eq "Photo") {
            try {
                $img = [System.Drawing.Image]::FromFile($savePath)
                $thumb = $img.GetThumbnailImage(360, 420, $null, [IntPtr]::Zero)
                $thumb.Save($thumbPath, [System.Drawing.Imaging.ImageFormat]::Png)
                $img.Dispose()
                $thumb.Dispose()
                $okShell = $true
            } catch {}
        }
        if (-not $okShell -and (Test-Path -LiteralPath $thumbPath)) {
            Remove-Item -LiteralPath $thumbPath -Force -ErrorAction SilentlyContinue
            $thumbPath = ""
        } elseif (-not $okShell) {
            $thumbPath = ""
        }
    }
    return $thumbPath
}

function Complete-FileArrival([string]$savePath, [string]$subtitle, [string]$mimeType = "") {
    $fileName = [System.IO.Path]::GetFileName($savePath)
    $ext = ([System.IO.Path]::GetExtension($savePath)).ToLowerInvariant()
    $textContent = ""
    $kind = if ($ext -match "^\.(jpg|jpeg|png|bmp|gif|webp|heic|tif|tiff)$") {
        "Photo"
    } elseif ($ext -match "^\.(mp4|mov|m4v|mkv|webm|avi|wmv)$") {
        "Video"
    } elseif (($ext -match "^\.(txt|text)$") -or ($mimeType -match "^text/plain" -and $ext -match "^(\.(txt|text))?$")) {
        $extracted = Read-SafeTextFileContent $savePath
        if ($null -ne $extracted -and $extracted.Length -gt 0) {
            $textContent = $extracted
            "Text"
        } else {
            "File"
        }
    } else {
        "File"
    }
    $thumbPath = New-ItemThumbnail -savePath $savePath -kind $kind
    $sizeBytes = 0L
    try { $sizeBytes = (Get-Item -LiteralPath $savePath).Length } catch {}

    Queue-BurstItem @{
        Kind          = $kind
        FileName      = $fileName
        FilePath      = $savePath
        ThumbnailPath = $thumbPath
        LinkUrl       = ""
        TextContent   = $textContent
        Subtitle      = $subtitle
        SizeBytes     = $sizeBytes
    }
}

$onStatusCb = [System.Action[string]]{
    param($statusCode)
    $script:lastStatusRaw = $statusCode
    Update-TrayTooltip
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

        $script:activeDownloads++
        $dlTask = $script:engine.DownloadFileAsync([string]$data.attachment.url, $savePath)
        $dlTimer = New-Object System.Windows.Forms.Timer
        $dlTimer.Interval = 50
        $dlTimer.Tag = @{ Task = $dlTask; SavePath = $savePath; Subtitle = $subtitle; MimeType = [string]$data.attachment.type }
        $dlTimer.Add_Tick({
            param($s, $e)
            $meta = $s.Tag
            if (-not $meta.Task.IsCompleted) { return }
            $s.Stop()
            $s.Dispose()
            $script:activeDownloads = [Math]::Max(0, $script:activeDownloads - 1)
            if (-not $meta.Task.IsFaulted -and (Test-Path -LiteralPath $meta.SavePath)) {
                Complete-FileArrival -savePath $meta.SavePath -subtitle $meta.Subtitle -mimeType $meta.MimeType
            }
        })
        $dlTimer.Start()

    # 2. URL Link
    } elseif ($data.message -and (([string]$data.message).Trim() -match "^https?://")) {
        $link = ([string]$data.message).Trim()
        Queue-BurstItem @{
            Kind          = "Link"
            FileName      = $link
            FilePath      = ""
            ThumbnailPath = ""
            LinkUrl       = $link
            TextContent   = ""
            Subtitle      = $subtitle
            SizeBytes     = 0L
        }

    # 3. Plain Text
    } elseif ($data.message) {
        $txt = [string]$data.message
        if ($script:config.AutoCopyText) {
            try { [System.Windows.Forms.Clipboard]::SetText($txt) } catch {}
        }
        Queue-BurstItem @{
            Kind          = "Text"
            FileName      = $txt
            FilePath      = ""
            ThumbnailPath = ""
            LinkUrl       = ""
            TextContent   = $txt
            Subtitle      = $subtitle
            SizeBytes     = 0L
        }
    }
}

$clearSinceCb = [System.Action]{ Save-State "" }

if (-not $script:config.ServerUrl -or -not $script:config.Topic -or -not $script:config.ApiKey) {
    $notifyIcon.Text = Get-UiText "MissingCfgTip"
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

[System.Windows.Threading.Dispatcher]::Run()

if ($script:engine) { try { $script:engine.Dispose() } catch {} }
try { $listenerMutex.ReleaseMutex() } catch {}
$listenerMutex.Dispose()
