@echo off
cd /d "%~dp0"
echo MuMu Ad Guard - Install
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1"
echo.
pause