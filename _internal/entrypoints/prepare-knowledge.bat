@echo off
setlocal
chcp 65001 >nul
title Prepare Knowledge Base

cd /d "%~dp0"

echo Prepare offline knowledge base.
echo.
echo Put .txt, .md, .markdown, or text-based .pdf files into knowledge\raw first.
echo PDF support requires tools\poppler\pdftotext.exe.
echo.

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\scripts\Prepare-Knowledge.ps1"
set "EXIT_CODE=%ERRORLEVEL%"

echo.
pause
exit /b %EXIT_CODE%
