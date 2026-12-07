@echo off
setlocal EnableDelayedExpansion
cd /d "%~dp0"
rem Pure-CMD fallback when powershell is unavailable (ScriptVersion=2026-09-02-4)

set "PORT=9999"
set "TASK=APS"
set "LOGON_TASK=APS-Logon"
set "EXE=APS"

if exist "appsettings.json" (
  for /f "usebackq tokens=*" %%L in (`findstr /i /c:"\"Port\"" appsettings.json 2^>nul`) do (
    set "LINE=%%L"
    for /f "tokens=2 delims=:," %%P in ("!LINE!") do (
      set "P=%%P"
      set "P=!P: =!"
      set "P=!P:"=!"
      if not "!P!"=="" if !P! GTR 0 set "PORT=!P!"
    )
  )
)

if not exist "APS.exe" if not exist "APS.dll" (
  echo [ERROR] Missing APS.exe / APS.dll in %CD%
  exit /b 1
)

if not exist "logs" mkdir logs

(
echo @echo off
echo cd /d "%%~dp0"
echo if not exist logs mkdir logs
echo if exist "%%~dp0Install-ApsDependencies.ps1" if exist "%%~dp0Aps-PowerShell.cmd" ^(
echo   call "%%~dp0Aps-PowerShell.cmd" -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "%%~dp0Install-ApsDependencies.ps1" ^>^> logs\deps-console.log 2^>^&1
echo ^)
echo set ASPNETCORE_ENVIRONMENT=Production
echo set ASPNETCORE_URLS=http://0.0.0.0:%PORT%
echo echo [%%date%% %%time%%] start-api.bat ^>^> logs\startup.log
echo if exist "%%~dp0APS.exe" ^(
echo   start "APS" /MIN "%%~dp0APS.exe"
echo ^) else ^(
echo   start "APS" /MIN dotnet "%%~dp0APS.dll"
echo ^)
echo echo [%%date%% %%time%%] launched ^>^> logs\startup.log
)>"start-api.bat"

(
echo @echo off
echo cd /d "%%~dp0"
echo if not exist logs mkdir logs
echo echo [%%date%% %%time%%] logon: restart for tray ^>^> logs\startup.log
echo taskkill /F /IM %EXE%.exe ^>nul 2^>^&1
echo ping 127.0.0.1 -n 3 ^>nul
echo set ASPNETCORE_ENVIRONMENT=Production
echo set ASPNETCORE_URLS=http://0.0.0.0:%PORT%
echo if exist "%%~dp0APS.exe" ^(
echo   start "APS" "%%~dp0APS.exe"
echo ^) else ^(
echo   start "APS" dotnet "%%~dp0APS.dll"
echo ^)
echo echo [%%date%% %%time%%] logon: launched ^>^> logs\startup.log
)>"start-api-logon.bat"

(
echo ' APS boot: minimize start-api.bat
echo Option Explicit
echo Dim sh, fso, base
echo Set sh = CreateObject^("WScript.Shell"^)
echo Set fso = CreateObject^("Scripting.FileSystemObject"^)
echo base = fso.GetParentFolderName^(WScript.ScriptFullName^)
echo If Right^(base, 1^) ^<^> Chr^(92^) Then base = base ^& Chr^(92^)
echo sh.CurrentDirectory = base
echo sh.Run "cmd /c """ ^& base ^& "start-api.bat""", 7, True
)>"start-api-min.vbs"

set "VBS=%~dp0start-api-min.vbs"
set "LOGON=%~dp0start-api-logon.bat"

schtasks /Delete /TN "%TASK%" /F >nul 2>&1
schtasks /Delete /TN "%LOGON_TASK%" /F >nul 2>&1

schtasks /Create /F /TN "%TASK%" /TR "wscript.exe //B \"%VBS%\"" /SC ONSTART /RU SYSTEM /RL HIGHEST
if errorlevel 1 (
  echo [ERROR] schtasks failed for %TASK%
  exit /b 1
)

schtasks /Create /F /TN "%LOGON_TASK%" /TR "cmd.exe /c \"%LOGON%\"" /SC ONLOGON /RU "%USERDOMAIN%\%USERNAME%" /RL HIGHEST
if errorlevel 1 (
  echo [ERROR] schtasks failed for %LOGON_TASK%
  exit /b 1
)

echo.
echo [OK] Scheduled tasks registered ^(CMD fallback^):
echo   1^) %TASK%      - ONSTART / SYSTEM
echo   2^) %LOGON_TASK% - ONLOGON / %USERDOMAIN%\%USERNAME%
echo   Port: %PORT%
echo.
exit /b 0
