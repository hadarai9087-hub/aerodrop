@echo off
title AeroDrop Windows Installer
echo =======================================================
echo   AeroDrop - Windows Client Installer
echo =======================================================
echo.

set TARGET=%LOCALAPPDATA%\AirDrop-Relay
if not exist "%TARGET%" mkdir "%TARGET%"

echo [*] Copying client scripts to: %TARGET%
copy /y "%~dp0AirDrop-Listener.ps1" "%TARGET%\" >nul
copy /y "%~dp0TrayMenu.ps1" "%TARGET%\" >nul
copy /y "%~dp0Show-AirDropBanner.ps1" "%TARGET%\" >nul
copy /y "%~dp0Show-QuickPicker.ps1" "%TARGET%\" >nul
copy /y "%~dp0Install-ContextMenu.ps1" "%TARGET%\" >nul
copy /y "%~dp0Uninstall-ContextMenu.ps1" "%TARGET%\" >nul

if not exist "%TARGET%\config.json" (
    echo [*] Creating default config.json from config.example.json...
    copy /y "%~dp0config.example.json" "%TARGET%\config.json" >nul
    echo [!] Edit %TARGET%\config.json with your ServerUrl, ApiKey, and Topic!
)

echo [*] Registering Windows Startup shortcut...
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "$wsh = New-Object -ComObject WScript.Shell; $startupPath = [System.Environment]::GetFolderPath('Startup'); $s = $wsh.CreateShortcut(\"$startupPath\AirDrop-Relay.lnk\"); $s.TargetPath = 'powershell.exe'; $s.Arguments = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File \"' + \"$env:LOCALAPPDATA\AirDrop-Relay\AirDrop-Listener.ps1\" + '\"'; $s.WindowStyle = 7; $s.Save()"

echo [*] Registering Windows Explorer Right-Click Context Menu...
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%TARGET%\Install-ContextMenu.ps1"

echo [*] Restarting AeroDrop Listener in background...
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -like '*AirDrop-Listener*' -and $_.ProcessId -ne $PID } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }" >nul 2>&1
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%TARGET%\AirDrop-Listener.ps1"

echo.
echo =======================================================
echo [OK] AeroDrop Client installed and running!
echo [i] Windows 11 Context Menu: Shift + Right Click -> Send with AeroDrop
echo =======================================================
timeout /t 3 >nul
