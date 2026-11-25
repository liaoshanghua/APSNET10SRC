@echo off
setlocal
cd /d "%~dp0"
title APS Install .NET 10 Runtime (Admin)

net session >nul 2>&1
if errorlevel 1 (
  echo [INFO] Admin required. Requesting elevation...
  %SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
  exit /b
)

if not exist "%~dp0Install-ApsDependencies.ps1" (
  echo [ERROR] Missing Install-ApsDependencies.ps1
  echo         Please copy full publish package.
  pause
  exit /b 1
)

if not exist logs mkdir logs
echo Installing .NET 10 runtimes from runtime\ ...
echo Log: %~dp0logs\deps-install.log
echo.

%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Install-ApsDependencies.ps1" -Force
set ERR=%ERRORLEVEL%

echo.
if %ERR% NEQ 0 (
  echo [FAILED] exit code %ERR%. See logs\deps-install.log
) else (
  echo [OK] Runtime install finished. Run APS-启动.bat again.
)
pause
exit /b %ERR%
