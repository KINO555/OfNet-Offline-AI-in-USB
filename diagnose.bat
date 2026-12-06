@echo off
setlocal
chcp 65001 >nul
title Portable Offline AI Diagnostics

cd /d "%~dp0"
echo Portable Offline AI Sanitized Diagnostics
echo Chinese details will appear in the PowerShell window below.
echo.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0_internal\scripts\Export-PortableDiagnostics.ps1"
set "EXIT_CODE=%ERRORLEVEL%"

echo.
pause
exit /b %EXIT_CODE%
