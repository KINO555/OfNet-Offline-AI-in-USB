@echo off
setlocal
chcp 65001 >nul
title Portable Offline AI Release

cd /d "%~dp0"

echo Portable Offline AI Release Helper
echo Chinese prompts will appear in the PowerShell window below.
echo.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0_internal\scripts\Release-PortableOfflineAI.ps1" %*
set "EXIT_CODE=%ERRORLEVEL%"

echo.
pause
exit /b %EXIT_CODE%

