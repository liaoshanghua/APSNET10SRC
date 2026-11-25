@echo off
setlocal
cd /d "%~dp0"

net session >nul 2>&1
if errorlevel 1 (
  echo [ERROR] Please right-click and Run as administrator.
  pause
  exit /b 1
)

if not exist "%~dp0Uninstall-ApsAutoStart.ps1" (
  echo [ERROR] Missing Uninstall-ApsAutoStart.ps1
  pause
  exit /b 1
)

rem Avoid -PublishPath "C:\path\" which escapes the closing quote in CMD
set "PUBROOT=%CD%"

%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Uninstall-ApsAutoStart.ps1" -PublishPath "%PUBROOT%"
set ERR=%ERRORLEVEL%
echo.
if %ERR% NEQ 0 (
  echo [FAILED] exit code %ERR%
) else (
  echo [OK] Auto-start disabled.
)
pause
exit /b %ERR%
