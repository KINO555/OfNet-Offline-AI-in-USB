@echo off
setlocal
cd /d "%~dp0"
echo This compatibility entry now opens release.bat.
echo.
call "%~dp0release.bat" %*
exit /b %ERRORLEVEL%
