@echo off
cd /d "%~dp0"
if not exist logs mkdir logs

if exist "%~dp0\.dotnet-local-path" (
  set /p _DOTNET_DIR=<"%~dp0\.dotnet-local-path"
  set DOTNET_ROOT=%_DOTNET_DIR%
  set PATH=%_DOTNET_DIR%;%PATH%
)

set ASPNETCORE_ENVIRONMENT=Production
echo [%date% %time%] start-api.bat >> logs\startup.log

if exist "%~dp0APS.exe" (
  %SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -Command "$root=[IO.Path]::GetFullPath((Get-Location).Path); Get-CimInstance Win32_Process -Filter 'Name=''APS.exe''' -ErrorAction SilentlyContinue | ForEach-Object { if ($_.ExecutablePath) { $d=[IO.Path]::GetFullPath([IO.Path]::GetDirectoryName($_.ExecutablePath)); if ($d -eq $root) { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue } } }; Start-Sleep -Milliseconds 500"
  "%~dp0APS.exe" >> "%~dp0logs\aps-console.log" 2>&1
) else (
  dotnet "%~dp0APS.dll" >> "%~dp0logs\aps-console.log" 2>&1
)

echo [%date% %time%] exited %ERRORLEVEL% >> "%~dp0logs\startup.log"
