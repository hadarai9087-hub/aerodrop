# Install-ContextMenu.ps1
# Registers "Send with AeroDrop" in Windows Explorer right-click menu (HKCU - no Admin required).
# Note for Windows 11: classic HKCU shell entries appear under "Show more options" (or Shift + Right Click).

$ErrorActionPreference = "Stop"

$InstallDir = [System.IO.Path]::Combine($env:LOCALAPPDATA, "AirDrop-Relay")
$ListenerPath = Join-Path $InstallDir "AirDrop-Listener.ps1"

if (-not (Test-Path -LiteralPath $ListenerPath)) {
    Write-Warning "AeroDrop-Listener.ps1 was not found in $InstallDir. Run Install-AeroDrop.bat first or verify install path."
}

$SubKeyBase = "Software\Classes\*\shell\AeroDropSend"
$SubKeyCmd  = "$SubKeyBase\command"

$baseKey = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($SubKeyBase)
try {
    $baseKey.SetValue("", "Send with AeroDrop", [Microsoft.Win32.RegistryValueKind]::String)
    $baseKey.SetValue("Icon", "shell32.dll,-210", [Microsoft.Win32.RegistryValueKind]::String)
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

Write-Host "[OK] Context menu registered at: HKCU:\$SubKeyBase" -ForegroundColor Green
Write-Host "[i] Windows 11 note: Right-click file(s) -> 'Show more options' (or Shift + Right Click) -> 'Send with AeroDrop'." -ForegroundColor Cyan
