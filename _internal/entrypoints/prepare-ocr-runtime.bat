@echo off
setlocal
cd /d "%~dp0"

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\scripts\Prepare-OcrRuntime.ps1"

echo.
pause
