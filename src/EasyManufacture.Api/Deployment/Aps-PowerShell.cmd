@echo off
setlocal
set "APS_PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if not exist "%APS_PS%" set "APS_PS=%SystemRoot%\SysWOW64\WindowsPowerShell\v1.0\powershell.exe"
if not exist "%APS_PS%" (
  echo [ERROR] Cannot find powershell.exe under %SystemRoot%\System32 or SysWOW64
  exit /b 9009
)
"%APS_PS%" %*
exit /b %ERRORLEVEL%
