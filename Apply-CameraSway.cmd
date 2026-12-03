@echo off
setlocal
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0Patch-CameraSway.ps1" -Mode Apply %*
set "patchResult=%ERRORLEVEL%"
echo.
if not "%patchResult%"=="0" echo Patch was NOT successfully applied. Read the error above.
pause
exit /b %patchResult%
