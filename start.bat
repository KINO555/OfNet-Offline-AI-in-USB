@echo off
setlocal
chcp 65001 >nul
title Ofnet

cd /d "%~dp0"

echo Starting Ofnet...
echo.

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0_internal\scripts\Start-PortableOfflineAI.ps1"
set "EXIT_CODE=%ERRORLEVEL%"

if not "%EXIT_CODE%"=="0" (
  echo.
  echo Startup failed. Check _internal\logs\startup.log for details.
  echo.
  pause
  exit /b %EXIT_CODE%
)

endlocal
exit /b 0
