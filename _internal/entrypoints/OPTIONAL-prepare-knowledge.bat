@echo off
setlocal
chcp 65001 >nul
cd /d "%~dp0"

echo [Optional] Build the offline knowledge index from knowledge\raw.
echo.

call "%~dp0prepare-knowledge.bat" %*
exit /b %ERRORLEVEL%

