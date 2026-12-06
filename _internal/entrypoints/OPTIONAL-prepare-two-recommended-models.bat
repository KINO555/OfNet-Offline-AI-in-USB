@echo off
setlocal
chcp 65001 >nul
cd /d "%~dp0"

echo [Optional] Download all configured recommended models.
echo This can be large. For one model only, use REQUIRED-2-prepare-model-gguf.bat.
echo.

call "%~dp0prepare-recommended-models.bat" %*
exit /b %ERRORLEVEL%

