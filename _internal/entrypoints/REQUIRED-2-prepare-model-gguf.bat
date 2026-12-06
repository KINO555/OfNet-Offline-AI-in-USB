@echo off
setlocal
chcp 65001 >nul
cd /d "%~dp0"

echo [Required 2/2] Prepare at least one GGUF model.
echo Choose a recommended model or paste your own GGUF URL.
echo.

call "%~dp0prepare-direct-gguf.bat" %*
exit /b %ERRORLEVEL%

