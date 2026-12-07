@echo off
setlocal
cd /d "%~dp0"
title APS
if not exist logs mkdir logs

echo.
echo ============================================
echo   APS start
echo ============================================
echo.

echo [%date% %time%] APS-start >> logs\startup.log

if not exist "%~dp0APS.exe" (
  echo ERROR: APS.exe not found in this folder:
  echo   %CD%
  pause
  exit /b 1
)

echo Stopping APS.exe in THIS folder only ...
if exist "%~dp0Stop-ApsThisFolder.ps1" (
  %SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Stop-ApsThisFolder.ps1"
) else (
  echo WARN: Stop-ApsThisFolder.ps1 missing, skip stop.
)

echo Starting APS.exe ...
echo [%date% %time%] start APS.exe >> logs\startup.log
set ASPNETCORE_ENVIRONMENT=Production
start "APS" "%~dp0APS.exe"

echo Started. Tray icon = running. Window will close.
timeout /t 2 /nobreak >nul
exit /b 0
