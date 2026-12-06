@echo off
setlocal
cd /d "%~dp0"
echo Stopping Ofnet...
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0_internal\scripts\Stop-PortableOfflineAI.ps1"
echo.
pause
