# Install-ContextMenu.ps1
# Registers "Send with AeroDrop" in Windows Explorer right-click menu and SendTo (HKCU - no Admin required).
# Optional -DirectMenu restores the full Windows 11 right-click menu so AeroDrop appears on the first click without "Show more options".

param(
    [switch]$DirectMenu,
    [switch]$RestoreCompactMenu
)

$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Drawing

$InstallDir   = [System.IO.Path]::Combine($env:LOCALAPPDATA, "AirDrop-Relay")
if (-not (Test-Path -LiteralPath $InstallDir)) { New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null }
$ListenerPath = Join-Path $InstallDir "AirDrop-Listener.ps1"
$ConfigPath   = Join-Path $InstallDir "config.json"
$IconPath     = Join-Path $InstallDir "AeroDrop.ico"

if (-not (Test-Path -LiteralPath $ListenerPath)) {
    Write-Warning "AirDrop-Listener.ps1 was not found in $InstallDir. Run Install-AeroDrop.bat first or verify install path."
}

function New-AeroDropIcoFile([string]$outPath) {
    $bmp = New-Object System.Drawing.Bitmap(64, 64, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.Clear([System.Drawing.Color]::Transparent)

    $bgBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 10, 132, 255))
    $g.FillEllipse($bgBrush, 2, 2, 60, 60)

    $dotBrush = [System.Drawing.SolidBrush]::new([System.Drawing.Color]::White)
    $g.FillEllipse($dotBrush, 27, 42, 10, 10)

    $penOuter = New-Object System.Drawing.Pen([System.Drawing.Color]::White, 4.4)
    $penOuter.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
    $penOuter.EndCap   = [System.Drawing.Drawing2D.LineCap]::Round

    $g.DrawArc($penOuter, 21, 33, 22, 22, 220, 100)
    $g.DrawArc($penOuter, 14, 24, 36, 36, 218, 104)
    $g.DrawArc($penOuter, 7,  15, 50, 50, 216, 108)

    $penOuter.Dispose()
    $dotBrush.Dispose()
    $bgBrush.Dispose()
    $g.Dispose()

    $hIcon = $bmp.GetHicon()
    $ico = [System.Drawing.Icon]::FromHandle($hIcon)
    $fs = [System.IO.File]::Create($outPath)
    try {
        $ico.Save($fs)
    } finally {
        $fs.Close()
        $ico.Dispose()
        $bmp.Dispose()
    }
}

try {
    New-AeroDropIcoFile -outPath $IconPath
} catch {}

$uiLang = "en"
if (Test-Path -LiteralPath $ConfigPath) {
    try {
        $cfgObj = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($cfgObj.Language -eq "he") { $uiLang = "he" }
    } catch {}
}
$menuLabel = if ($uiLang -eq "he") { "שלח עם AeroDrop" } else { "Send with AeroDrop" }
$iconValue = if (Test-Path -LiteralPath $IconPath) { "`"$IconPath`",0" } else { "shell32.dll,-210" }

$SubKeyBase = "Software\Classes\*\shell\AeroDropSend"
$SubKeyCmd  = "$SubKeyBase\command"

$baseKey = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($SubKeyBase)
try {
    $baseKey.SetValue("", $menuLabel, [Microsoft.Win32.RegistryValueKind]::String)
    $baseKey.SetValue("Icon", $iconValue, [Microsoft.Win32.RegistryValueKind]::String)
    $baseKey.SetValue("MultiSelectModel", "Player", [Microsoft.Win32.RegistryValueKind]::String)
} finally {
    $baseKey.Dispose()
}

$cmdKey = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($SubKeyCmd)
try {
    $commandValue = "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$ListenerPath`" --send `"%1`""
    $cmdKey.SetValue("", $commandValue, [Microsoft.Win32.RegistryValueKind]::String)
} finally {
    $cmdKey.Dispose()
}

# Also add shortcut to Windows SendTo menu for multi-file convenience
try {
    $sendToDir = [Environment]::GetFolderPath("SendTo")
    if ($sendToDir -and (Test-Path -LiteralPath $sendToDir)) {
        $lnkPath = Join-Path $sendToDir "AeroDrop.lnk"
        $wsh = New-Object -ComObject WScript.Shell
        $sc = $wsh.CreateShortcut($lnkPath)
        $sc.TargetPath = "powershell.exe"
        $sc.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$ListenerPath`" --send"
        $sc.WorkingDirectory = $InstallDir
        $sc.WindowStyle = 7
        if (Test-Path -LiteralPath $IconPath) { $sc.IconLocation = "$IconPath,0" }
        $sc.Save()
    }
} catch {}

$win11ClsidKey = "Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}"
if ($DirectMenu) {
    $k = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey("$win11ClsidKey\InprocServer32")
    try {
        $k.SetValue("", "", [Microsoft.Win32.RegistryValueKind]::String)
    } finally {
        $k.Dispose()
    }
    Get-Process explorer -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Process explorer.exe
    Write-Host "[OK] Enabled Windows 11 Direct Context Menu so '$menuLabel' appears on the first right-click." -ForegroundColor Green
} elseif ($RestoreCompactMenu) {
    $existingWin11 = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($win11ClsidKey, $false)
    if ($null -ne $existingWin11) {
        $existingWin11.Dispose()
        [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree($win11ClsidKey, $false)
    }
    Get-Process explorer -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Process explorer.exe
    Write-Host "[OK] Restored default Windows 11 compact context menu." -ForegroundColor Green
}

Write-Host "[OK] Context menu registered at: HKCU:\$SubKeyBase ($menuLabel)" -ForegroundColor Green
if (-not $DirectMenu) {
    Write-Host "[i] Windows 11 tip: Right-click -> 'Show more options' (or Shift + Right Click), or re-run with -DirectMenu to show on the first click." -ForegroundColor Cyan
}
