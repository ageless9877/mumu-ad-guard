@echo off
cd /d "%~dp0"
echo MuMu Ad Guard - Uninstall and restore shortcut
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0uninstall.ps1"
echo.
pause