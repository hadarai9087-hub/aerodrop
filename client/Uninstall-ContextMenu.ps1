# Uninstall-ContextMenu.ps1
# Cleanly removes the AeroDrop Explorer context menu key, SendTo shortcut, and generated icon.

param(
    [switch]$RestoreCompactMenu
)

$SubKeyBase = "Software\Classes\*\shell\AeroDropSend"
$existing = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($SubKeyBase, $false)
if ($null -ne $existing) {
    $existing.Dispose()
    [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree($SubKeyBase, $false)
    Write-Host "[OK] Removed context menu key: HKCU:\$SubKeyBase" -ForegroundColor Green
} else {
    Write-Host "[i] Context menu key not present: HKCU:\$SubKeyBase" -ForegroundColor Yellow
}

$sendToLnk = Join-Path ([Environment]::GetFolderPath("SendTo")) "AeroDrop.lnk"
if (Test-Path -LiteralPath $sendToLnk) {
    Remove-Item -LiteralPath $sendToLnk -Force -ErrorAction SilentlyContinue
    Write-Host "[OK] Removed SendTo shortcut: $sendToLnk" -ForegroundColor Green
}

$icoPath = Join-Path ([System.IO.Path]::Combine($env:LOCALAPPDATA, "AirDrop-Relay")) "AeroDrop.ico"
if (Test-Path -LiteralPath $icoPath) {
    Remove-Item -LiteralPath $icoPath -Force -ErrorAction SilentlyContinue
}

if ($RestoreCompactMenu) {
    $win11ClsidKey = "Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}"
    $existingWin11 = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($win11ClsidKey, $false)
    if ($null -ne $existingWin11) {
        $existingWin11.Dispose()
        [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree($win11ClsidKey, $false)
        Get-Process explorer -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        Start-Process explorer.exe
        Write-Host "[OK] Restored Windows 11 compact context menu." -ForegroundColor Green
    }
}
