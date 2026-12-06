@echo off
setlocal
chcp 65001 >nul
title Prepare Model From Ollama

cd /d "%~dp0"

set "MODEL_NAME=%~1"
if "%MODEL_NAME%"=="" set "MODEL_NAME=qwen2.5:3b"

echo Preparing model from Ollama: %MODEL_NAME%
echo.
echo This step may use the internet through Ollama.
echo The normal start.bat launcher remains offline after the model is copied.
echo.

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\scripts\Prepare-ModelFromOllama.ps1" -ModelName "%MODEL_NAME%"
set "EXIT_CODE=%ERRORLEVEL%"

echo.
pause
exit /b %EXIT_CODE%
