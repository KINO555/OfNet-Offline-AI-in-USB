@echo off
setlocal
chcp 65001 >nul
cd /d "%~dp0"

echo [Optional] Run batch OCR for files in ocr\input.
echo Prepare OCR runtime first if this is your first OCR use.
echo.

call "%~dp0prepare-ocr.bat" %*
exit /b %ERRORLEVEL%

