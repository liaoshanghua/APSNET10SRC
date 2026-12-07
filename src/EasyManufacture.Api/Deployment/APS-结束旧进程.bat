@echo off
setlocal
cd /d "%~dp0"
title APS Kill Old Process

if not exist "%~dp0Test-ApsListenPort.ps1" (
  echo [ERROR] Missing Test-ApsListenPort.ps1
  pause
  exit /b 1
)

echo Stop APS in this folder only (configured port). Then you can start again.
echo.

%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Test-ApsListenPort.ps1" -KillApsOnly
set ERR=%ERRORLEVEL%

echo.
if %ERR% EQU 0 (
  echo [OK] This instance stopped. Run APS-启动.bat to start, or run it directly to restart.
) else (
  echo [WARN] Port still busy by another program. Check PID above.
  echo Do NOT use: taskkill /IM APS.exe /F
)
pause
exit /b %ERR%
