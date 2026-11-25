@echo off
setlocal
cd /d "%~dp0"
title APS
if not exist logs mkdir logs

echo.
echo ============================================
echo   APS start
echo ============================================
echo   Keep this window. Tray icon = running.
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

echo Waiting for port 9999 ...
set "_OK=0"
for /L %%i in (1,1,20) do (
  %SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe -NoProfile -ExecutionPolicy Bypass -Command ^
    "try { $r=Invoke-WebRequest -Uri 'http://127.0.0.1:9999/APSAPI/Ping' -TimeoutSec 1 -UseBasicParsing; if ($r.StatusCode -eq 200) { exit 0 } else { exit 1 } } catch { exit 1 }"
  if not errorlevel 1 (
    set "_OK=1"
    goto :ping_done
  )
  timeout /t 1 /nobreak >nul
)
:ping_done

echo.
if "%_OK%"=="1" (
  echo [OK] APS is running. Ping http://127.0.0.1:9999/APSAPI/Ping
  echo Look at the tray (bottom-right) for APS.
  echo [%date% %time%] start OK >> logs\startup.log
) else (
  echo [FAIL] APS did not listen on 9999.
  echo Check logs\aps-crash.log  ^(often: port already in use^)
  echo Or run APS-诊断.bat
  echo [%date% %time%] start FAIL >> logs\startup.log
  if exist "%~dp0logs\aps-crash.log" (
    echo ---- last crash lines ----
    %SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe -NoProfile -Command "Get-Content -LiteralPath '%~dp0logs\aps-crash.log' -Tail 15 -ErrorAction SilentlyContinue"
  )
)
echo.
pause
if "%_OK%"=="1" (exit /b 0) else (exit /b 1)
