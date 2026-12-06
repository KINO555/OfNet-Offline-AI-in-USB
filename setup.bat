@echo off
setlocal
chcp 65001 >nul
title Ofnet Setup

cd /d "%~dp0"

echo Ofnet Setup
if "%~1"=="" (
  powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0_internal\scripts\Setup-PortableOfflineAIGui.ps1" -AutoStart
  exit /b
)
echo Starting the command-line setup wizard...
echo.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0_internal\scripts\Setup-PortableOfflineAI.ps1" %*
set "EXIT_CODE=%ERRORLEVEL%"

echo.
pause
exit /b %EXIT_CODE%
