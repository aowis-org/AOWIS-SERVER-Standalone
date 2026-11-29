@echo off
setlocal
cd /d "%~dp0" || exit /b 1
chcp 65001 >nul
echo === AOWIS Windows support session ===
if exist "aowis-build-info.txt" type "aowis-build-info.txt"
"%~dp0aowis-support.exe"
set "AOWIS_EXIT=%ERRORLEVEL%"
echo.
echo Copy the terminal contents to AOWIS support. Review for private information first.
echo Press any key to close this window.
pause >nul
exit /b %AOWIS_EXIT%
