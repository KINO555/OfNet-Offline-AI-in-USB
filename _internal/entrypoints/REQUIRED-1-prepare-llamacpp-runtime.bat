@echo off
setlocal
chcp 65001 >nul
cd /d "%~dp0"

echo [Required 1/2] Prepare llama.cpp runtime.
echo This step needs internet access on the preparation computer.
echo.

call "%~dp0prepare-llamacpp-runtime.bat" %*
exit /b %ERRORLEVEL%

