@echo off
setlocal
chcp 65001 >nul
title Prepare Direct GGUF Model

cd /d "%~dp0"

set "MODEL_URL=%~1"
set "OUTPUT_FILE=%~2"

echo Prepare a direct GGUF model download.
echo.
echo This step may use the internet.
echo The normal start.bat launcher remains offline after the model is in models.
echo.

if "%OUTPUT_FILE%"=="" (
  powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\scripts\Prepare-DirectGguf.ps1" -Url "%MODEL_URL%"
) else (
  powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\scripts\Prepare-DirectGguf.ps1" -Url "%MODEL_URL%" -OutputFile "%OUTPUT_FILE%"
)
set "EXIT_CODE=%ERRORLEVEL%"

echo.
pause
exit /b %EXIT_CODE%
