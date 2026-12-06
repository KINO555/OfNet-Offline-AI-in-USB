@echo off
setlocal
chcp 65001 >nul
title Prepare llama.cpp Runtime

cd /d "%~dp0"

set "PROFILE=%~1"
set "RUNTIME_URL=%~2"

if "%PROFILE%"=="" set "PROFILE=win-x64-cpu"

echo Prepare llama.cpp runtime.
echo.
echo Default profile: win-x64-cpu
echo This step may use the internet.
echo The normal start.bat launcher remains offline after runtime files are installed.
echo.

if "%RUNTIME_URL%"=="" (
  powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\scripts\Prepare-LlamaCppRuntime.ps1" -Profile "%PROFILE%"
) else (
  powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\scripts\Prepare-LlamaCppRuntime.ps1" -Profile "%PROFILE%" -RuntimeZipUrl "%RUNTIME_URL%"
)
set "EXIT_CODE=%ERRORLEVEL%"

echo.
pause
exit /b %EXIT_CODE%
