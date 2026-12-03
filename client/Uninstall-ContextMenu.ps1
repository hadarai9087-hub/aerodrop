# Uninstall-ContextMenu.ps1
# Cleanly removes the "Send with AeroDrop" Windows Explorer context menu registry key.

$SubKeyBase = "Software\Classes\*\shell\AeroDropSend"
$existing = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($SubKeyBase, $false)
if ($null -ne $existing) {
    $existing.Dispose()
    [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree($SubKeyBase, $false)
    Write-Host "[OK] Removed context menu key: HKCU:\$SubKeyBase" -ForegroundColor Green
} else {
    Write-Host "[i] Context menu key not present: HKCU:\$SubKeyBase" -ForegroundColor Yellow
}
