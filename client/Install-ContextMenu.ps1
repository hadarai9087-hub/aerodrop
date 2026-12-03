# Install-ContextMenu.ps1
# Registers "Send with AeroDrop" in Windows Explorer right-click menu (HKCU - no Admin required).
# Note for Windows 11: classic HKCU shell entries appear under "Show more options" (or Shift + Right Click).

$ErrorActionPreference = "Stop"

$InstallDir = [System.IO.Path]::Combine($env:LOCALAPPDATA, "AirDrop-Relay")
$ListenerPath = Join-Path $InstallDir "AirDrop-Listener.ps1"

if (-not (Test-Path $ListenerPath)) {
    Write-Warning "AeroDrop-Listener.ps1 was not found in $InstallDir. Run Install-AeroDrop.bat first or verify install path."
}

$RegBase = "HKCU:\Software\Classes\*\shell\AeroDropSend"
$RegCmd  = "$RegBase\command"

New-Item -Path $RegBase -Force | Out-Null
Set-ItemProperty -Path $RegBase -Name "(default)" -Value "Send with AeroDrop"
Set-ItemProperty -Path $RegBase -Name "Icon" -Value "shell32.dll,-210"
Set-ItemProperty -Path $RegBase -Name "MultiSelectModel" -Value "Player"

New-Item -Path $RegCmd -Force | Out-Null
$commandValue = "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$ListenerPath`" --send `"%1`""
Set-ItemProperty -Path $RegCmd -Name "(default)" -Value $commandValue

Write-Host "[OK] Context menu registered at: $RegBase" -ForegroundColor Green
Write-Host "[i] Windows 11 note: Right-click file(s) -> 'Show more options' (or Shift + Right Click) -> 'Send with AeroDrop'." -ForegroundColor Cyan
