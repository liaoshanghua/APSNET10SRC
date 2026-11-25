@echo off
setlocal
cd /d "%~dp0"
title APS Install Auto-Start (Admin)

net session >nul 2>&1
if errorlevel 1 (
  echo [INFO] Admin required. Requesting elevation...
  %SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
  exit /b
)

if not exist "%~dp0Install-ApsAutoStart.ps1" (
  echo [ERROR] Missing Install-ApsAutoStart.ps1
  pause
  exit /b 1
)

echo Registering APS auto-start tasks...
echo.

rem Do NOT pass -PublishPath "%~dp0" (trailing \ escapes the quote in CMD)
%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Install-ApsAutoStart.ps1"
set ERR=%ERRORLEVEL%

echo.
if %ERR% NEQ 0 (
  echo [FAILED] exit code %ERR%
) else (
  echo [OK] Auto-start installed. Reboot to verify, or run task APS in Task Scheduler.
)
pause
exit /b %ERR%
