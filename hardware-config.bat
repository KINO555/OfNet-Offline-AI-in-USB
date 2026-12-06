@echo off
setlocal
chcp 65001 >nul
title Portable Offline AI Hardware Config

cd /d "%~dp0"
echo Portable Offline AI Hardware Config
echo Chinese prompts will appear in the PowerShell window below.
echo.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0_internal\scripts\Configure-PortableOfflineAI.ps1" %*
set "EXIT_CODE=%ERRORLEVEL%"

echo.
pause
exit /b %EXIT_CODE%
