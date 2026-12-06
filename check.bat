@echo off
setlocal
chcp 65001 >nul
title Portable Offline AI Check

cd /d "%~dp0"

echo Portable Offline AI Check
echo.
echo If this is the first setup on a new computer, run:
echo   setup.bat
echo.
echo Chinese details will appear in the PowerShell check below.
echo.

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0_internal\scripts\Check-PortableOfflineAI.ps1"
set "EXIT_CODE=%ERRORLEVEL%"

echo.
if not "%EXIT_CODE%"=="0" (
  echo Check did not fully pass. Read the Fail items above, or run setup.bat.
  echo.
)
pause
exit /b %EXIT_CODE%
