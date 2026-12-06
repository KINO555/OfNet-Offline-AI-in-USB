@echo off
setlocal
chcp 65001 >nul
cd /d "%~dp0"

echo [Optional] Try importing a model that Ollama already downloaded.
echo Direct GGUF download is still the recommended path.
echo.

call "%~dp0prepare-from-ollama.bat" %*
exit /b %ERRORLEVEL%

