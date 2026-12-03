<#
.SYNOPSIS
    Zero-dependency AeroDrop Windows Client installer and device switcher.
#>
param(
    [Parameter(Mandatory = $true)]
    [string]$ServerUrl,

    [string]$WebAppUrl = '',

    [Parameter(Mandatory = $true)]
    [string]$ApiKey,

    [Parameter(Mandatory = $true)]
    [string]$Topic,

    [string]$DeviceName = 'Windows PC',

    [string]$SaveDirectory = '',

    [string]$RepoArchiveUrl = 'https://github.com/hadarai9087-hub/aerodrop/archive/refs/heads/main.zip',

    [switch]$DirectMenu
)

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$cleanServerUrl = $ServerUrl.Trim().TrimEnd('/')
$cleanWebAppUrl = if ([string]::IsNullOrWhiteSpace($WebAppUrl)) { $cleanServerUrl } else { $WebAppUrl.Trim().TrimEnd('/') }
$cleanDeviceName = if ([string]::IsNullOrWhiteSpace($DeviceName)) { 'Windows PC' } else { $DeviceName.Trim() }
$cleanTopic = $Topic.Trim()
$cleanApiKey = $ApiKey.Trim()

$dest = Join-Path $env:LOCALAPPDATA 'AirDrop-Relay'
$id = [Guid]::NewGuid().ToString('N').Substring(0, 8)
$zip = Join-Path $env:TEMP ("aerodrop-client-$id.zip")
$tmp = Join-Path $env:TEMP ("aerodrop-extract-$id")
$cfgPath = Join-Path $dest 'config.json'

Write-Host '[1/5] Stopping any running AeroDrop listener...' -ForegroundColor Cyan
Get-CimInstance Win32_Process -Filter "Name='powershell.exe' AND CommandLine LIKE '%AirDrop-Listener.ps1%'" -ErrorAction SilentlyContinue |
    Where-Object { $_.ProcessId -ne $PID } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
Start-Sleep -Milliseconds 300

Write-Host '[2/5] Downloading AeroDrop Windows client...' -ForegroundColor Cyan
New-Item -ItemType Directory -Force -Path $dest | Out-Null
try {
    Invoke-WebRequest -UseBasicParsing -Uri $RepoArchiveUrl -OutFile $zip
    Expand-Archive -Path $zip -DestinationPath $tmp -Force

    $clientDir = Get-ChildItem -Path $tmp -Directory |
        ForEach-Object { Join-Path $_.FullName 'client' } |
        Where-Object { Test-Path $_ } |
        Select-Object -First 1

    if (-not $clientDir) {
        throw "Could not find 'client' directory inside downloaded archive."
    }

    $winFiles = @(
        'AirDrop-Listener.ps1',
        'TrayMenu.ps1',
        'Show-AirDropBanner.ps1',
        'Show-QuickPicker.ps1',
        'Install-ContextMenu.ps1',
        'Uninstall-ContextMenu.ps1',
        'Install-AeroDrop.bat'
    )
    foreach ($f in $winFiles) {
        $src = Join-Path $clientDir $f
        if (Test-Path $src) {
            Copy-Item -Path $src -Destination (Join-Path $dest $f) -Force
        }
    }
    Get-ChildItem -Path $dest -File | Unblock-File -ErrorAction SilentlyContinue
} finally {
    Remove-Item $zip, $tmp -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host '[3/5] Writing device configuration...' -ForegroundColor Cyan
$resolvedSaveDir = if (-not [string]::IsNullOrWhiteSpace($SaveDirectory)) {
    $SaveDirectory.Trim()
} else {
    Join-Path $env:USERPROFILE 'Downloads'
}
$askEveryTime = $false
$autoCopyText = $false
$resolvedLang = 'en'

if (Test-Path $cfgPath) {
    try {
        $oldCfg = Get-Content -Path $cfgPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ([string]::IsNullOrWhiteSpace($SaveDirectory) -and $oldCfg.SaveDirectory) {
            $resolvedSaveDir = [string]$oldCfg.SaveDirectory
        }
        if ($null -ne $oldCfg.AskEveryTime) {
            $askEveryTime = [bool]$oldCfg.AskEveryTime
        }
        if ($null -ne $oldCfg.AutoCopyText) {
            $autoCopyText = [bool]$oldCfg.AutoCopyText
        }
        if ($oldCfg.Language -eq 'he' -or $oldCfg.Language -eq 'en') {
            $resolvedLang = [string]$oldCfg.Language
        }
    } catch {}
}

$cfgJson = [ordered]@{
    ServerUrl     = $cleanServerUrl
    WebAppUrl     = $cleanWebAppUrl
    ApiKey        = $cleanApiKey
    Topic         = $cleanTopic
    DeviceName    = $cleanDeviceName
    SaveDirectory = $resolvedSaveDir
    AskEveryTime  = $askEveryTime
    AutoCopyText  = $autoCopyText
    Language      = $resolvedLang
} | ConvertTo-Json -Depth 3

[System.IO.File]::WriteAllText($cfgPath, $cfgJson, (New-Object System.Text.UTF8Encoding $false))

Write-Host '[4/5] Registering Startup & Explorer right-click menu...' -ForegroundColor Cyan
$startupDir = [Environment]::GetFolderPath('Startup')
$lnk = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path $startupDir 'AirDrop-Relay.lnk'))
$lnk.TargetPath = 'powershell.exe'
$lnk.Arguments = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$dest\AirDrop-Listener.ps1`""
$lnk.WorkingDirectory = $dest
$lnk.WindowStyle = 7
$lnk.Save()

$ctxScript = Join-Path $dest 'Install-ContextMenu.ps1'
if (Test-Path $ctxScript) {
    $ctxArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $ctxScript)
    if ($DirectMenu) { $ctxArgs += '-DirectMenu' }
    & powershell.exe @ctxArgs
}

Write-Host '[5/5] Starting AeroDrop background listener...' -ForegroundColor Cyan
Start-Process -FilePath 'powershell.exe' -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$dest\AirDrop-Listener.ps1`""

Write-Host ""
Write-Host ("AeroDrop is installed for '{0}' ({1})!" -f $cleanDeviceName, $cleanTopic) -ForegroundColor Green
Write-Host ("Look for the AeroDrop icon near your clock. Drops save to: {0}" -f $resolvedSaveDir) -ForegroundColor Gray
