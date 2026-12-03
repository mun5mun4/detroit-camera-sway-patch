@echo off
setlocal
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0Patch-CameraSway.ps1" -Mode Restore %*
set "patchResult=%ERRORLEVEL%"
echo.
if not "%patchResult%"=="0" echo Restore was NOT successfully completed. Read the error above.
pause
exit /b %patchResult%
