@echo off
setlocal
cd /d "%~dp0"

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0_internal\scripts\Select-PortableModel.ps1"

echo.
pause
