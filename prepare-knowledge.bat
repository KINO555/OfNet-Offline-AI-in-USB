@echo off
setlocal
chcp 65001 >nul
title Portable Offline AI Knowledge

cd /d "%~dp0"

echo Portable Offline AI Knowledge Builder
echo Put documents into _internal\knowledge\raw first.
echo Chinese details will appear in the PowerShell window below.
echo.

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0_internal\scripts\Prepare-Knowledge.ps1" %*
set "EXIT_CODE=%ERRORLEVEL%"

echo.
pause
exit /b %EXIT_CODE%
