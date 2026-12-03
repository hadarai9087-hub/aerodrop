# Uninstall-ContextMenu.ps1
# Cleanly removes the "Send with AeroDrop" Windows Explorer context menu registry key.

$RegBase = "HKCU:\Software\Classes\*\shell\AeroDropSend"
if (Test-Path $RegBase) {
    Remove-Item -Path $RegBase -Recurse -Force
    Write-Host "[OK] Removed context menu key: $RegBase" -ForegroundColor Green
} else {
    Write-Host "[i] Context menu key not present: $RegBase" -ForegroundColor Yellow
}
