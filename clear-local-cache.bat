@echo off
setlocal
chcp 65001 >nul
title Portable Offline AI Cache Cleanup
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0_internal\scripts\Clear-PortableOfflineAICache.ps1" %*
set "EXIT_CODE=%ERRORLEVEL%"
echo.
pause
exit /b %EXIT_CODE%
