@echo off
setlocal
chcp 65001 >nul
cd /d "%~dp0"

echo [Optional] Prepare OCR runtime files.
echo This is needed only for image/scanned-PDF OCR.
echo.

call "%~dp0prepare-ocr-runtime.bat" %*
exit /b %ERRORLEVEL%

