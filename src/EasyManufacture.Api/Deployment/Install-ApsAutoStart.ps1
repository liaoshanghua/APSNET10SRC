# Register APS auto-start tasks (ASCII-only script for Windows PowerShell 5.1 encoding safety)
# 1) APS       - ONSTART as SYSTEM
# 2) APS-Logon - ONLOGON as current user (tray)
# Admin: powershell -ExecutionPolicy Bypass -File .\Install-ApsAutoStart.ps1
param(
    [string]$PublishPath = $PSScriptRoot,
    [string]$TaskName = 'APS',
    [string]$LogonTaskName = 'APS-Logon',
    [int]$Port = 0,
    [string]$ExeName = 'APS'
)

$ErrorActionPreference = 'Stop'

function Resolve-PublishPath {
    param([string]$Candidate)
    $pathsToTry = @()
    if (-not [string]::IsNullOrWhiteSpace($Candidate)) {
        $clean = $Candidate.Trim().Trim([char]34).Trim([char]39).TrimEnd([char]92).TrimEnd([char]47)
        if ($clean -match '[<>|?*]') { $clean = $clean -replace '[<>|?*]', '' }
        if ($clean) { $pathsToTry += $clean }
    }
    $pathsToTry += $PSScriptRoot
    foreach ($p in $pathsToTry) {
        if ($p -and (Test-Path -LiteralPath $p)) {
            return (Resolve-Path -LiteralPath $p).Path
        }
    }
    throw "Cannot resolve publish path. ScriptRoot=$PSScriptRoot Candidate=$Candidate"
}

function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $p = New-Object Security.Principal.WindowsPrincipal($id)
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Invoke-SchTasks {
    param(
        [Parameter(Mandatory)]
        [string[]]$ArgumentList,
        [switch]$AllowFailure
    )
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & schtasks.exe @ArgumentList 2>&1 | Out-Null
        $code = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $prevEap
    }
    if (-not $AllowFailure -and $code -ne 0) {
        throw "schtasks exit $code : schtasks.exe $($ArgumentList -join ' ')"
    }
    return $code
}

function Remove-TaskIfExists {
    param([string]$Name)
    if ((Invoke-SchTasks -ArgumentList @('/Query', '/TN', $Name) -AllowFailure) -eq 0) {
        Invoke-SchTasks -ArgumentList @('/Delete', '/TN', $Name, '/F') -AllowFailure | Out-Null
    }
}

function Write-TextFile {
    param([string]$Path, [string]$Content)
    $enc = New-Object System.Text.UTF8Encoding $false
    $text = $Content -replace "`r`n", "`n" -replace "`n", "`r`n"
    [System.IO.File]::WriteAllText($Path, $text, $enc)
}

if (-not (Test-IsAdmin)) {
    Write-Host '[ERROR] Run as Administrator.' -ForegroundColor Red
    exit 1
}

try {
    $PublishPath = Resolve-PublishPath $PublishPath
}
catch {
    Write-Host ("[ERROR] {0}" -f $_.Exception.Message) -ForegroundColor Red
    exit 1
}

$appSettingsPath = Join-Path $PublishPath 'appsettings.json'
if ($Port -le 0 -and (Test-Path $appSettingsPath)) {
    try {
        $raw = Get-Content $appSettingsPath -Raw -Encoding UTF8
        $raw = [regex]::Replace($raw, '(?m)^\s*//.*?$', '')
        $raw = [regex]::Replace($raw, ',(\s*\})', '$1')
        $raw = [regex]::Replace($raw, ',(\s*\])', '$1')
        $json = $raw | ConvertFrom-Json
        if ($json.AutoStart -and $json.AutoStart.Port -and [int]$json.AutoStart.Port -gt 0) {
            $Port = [int]$json.AutoStart.Port
        }
        elseif ($json.Kestrel -and $json.Kestrel.Endpoints -and $json.Kestrel.Endpoints.Http -and $json.Kestrel.Endpoints.Http.Url) {
            $url = [string]$json.Kestrel.Endpoints.Http.Url
            if ($url -match ':([0-9]+)\s*$') {
                $Port = [int]$Matches[1]
            }
        }
        if ($json.AutoStart -and $json.AutoStart.TaskName) { $TaskName = [string]$json.AutoStart.TaskName }
        if ($json.AutoStart -and $json.AutoStart.LogonTaskName) { $LogonTaskName = [string]$json.AutoStart.LogonTaskName }
        if ($json.AutoStart -and $json.AutoStart.ExeName) { $ExeName = [string]$json.AutoStart.ExeName }
    }
    catch { }
}

if ($Port -le 0) { $Port = 9999 }

$entryExe = "$ExeName.exe"
$entryDll = "$ExeName.dll"
if (-not (Test-Path (Join-Path $PublishPath $entryExe)) -and -not (Test-Path (Join-Path $PublishPath $entryDll))) {
    Write-Host ("[ERROR] Missing {0} / {1}. PublishPath={2}" -f $entryExe, $entryDll, $PublishPath) -ForegroundColor Red
    exit 1
}

$batPath = Join-Path $PublishPath 'start-api.bat'
$vbsPath = Join-Path $PublishPath 'start-api-min.vbs'
$logonBatPath = Join-Path $PublishPath 'start-api-logon.bat'
$userId = "$env:USERDOMAIN\$env:USERNAME"

$batLines = @(
    '@echo off',
    'cd /d "%~dp0"',
    'if not exist logs mkdir logs',
    'if exist "%~dp0Install-ApsDependencies.ps1" if exist "%~dp0Aps-PowerShell.cmd" (',
    '  call "%~dp0Aps-PowerShell.cmd" -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "%~dp0Install-ApsDependencies.ps1" >> logs\deps-console.log 2>&1',
    ')',
    'set ASPNETCORE_ENVIRONMENT=Production',
    ("set ASPNETCORE_URLS=http://0.0.0.0:{0}" -f $Port),
    'echo [%date% %time%] start-api.bat >> logs\startup.log',
    ("if exist `"%~dp0{0}`" (" -f $entryExe),
    ("  start `"APS`" /MIN `"%~dp0{0}`"" -f $entryExe),
    ') else (',
    ("  start `"APS`" /MIN dotnet `"%~dp0{0}`"" -f $entryDll),
    ')',
    'echo [%date% %time%] launched >> logs\startup.log'
)
Write-TextFile -Path $batPath -Content ($batLines -join "`n")

$logonLines = @(
    '@echo off',
    'cd /d "%~dp0"',
    'if not exist logs mkdir logs',
    'echo [%date% %time%] logon: restart for tray >> logs\startup.log',
    ("taskkill /F /IM {0} >nul 2>&1" -f $entryExe),
    'ping 127.0.0.1 -n 3 >nul',
    'set ASPNETCORE_ENVIRONMENT=Production',
    ("set ASPNETCORE_URLS=http://0.0.0.0:{0}" -f $Port),
    ("if exist `"%~dp0{0}`" (" -f $entryExe),
    ("  start `"APS`" `"%~dp0{0}`"" -f $entryExe),
    ') else (',
    ("  start `"APS`" dotnet `"%~dp0{0}`"" -f $entryDll),
    ')',
    'echo [%date% %time%] logon: launched >> logs\startup.log'
)
Write-TextFile -Path $logonBatPath -Content ($logonLines -join "`n")

$vbsLines = @(
    "' APS boot: minimize start-api.bat",
    'Option Explicit',
    'Dim sh, fso, base',
    'Set sh = CreateObject("WScript.Shell")',
    'Set fso = CreateObject("Scripting.FileSystemObject")',
    'base = fso.GetParentFolderName(WScript.ScriptFullName)',
    'If Right(base, 1) <> "\" Then base = base & "\"',
    'sh.CurrentDirectory = base',
    'sh.Run "cmd /c """ & base & "start-api.bat""", 7, True'
)
Write-TextFile -Path $vbsPath -Content ($vbsLines -join "`n")

Remove-TaskIfExists -Name $TaskName
Remove-TaskIfExists -Name $LogonTaskName

$trBoot = 'wscript.exe //B "' + $vbsPath + '"'
$trLogon = 'cmd.exe /c "' + $logonBatPath + '"'

try {
    Invoke-SchTasks -ArgumentList @('/Create', '/F', '/TN', $TaskName, '/TR', $trBoot, '/SC', 'ONSTART', '/RU', 'SYSTEM', '/RL', 'HIGHEST')
    Invoke-SchTasks -ArgumentList @('/Create', '/F', '/TN', $LogonTaskName, '/TR', $trLogon, '/SC', 'ONLOGON', '/RU', $userId, '/RL', 'HIGHEST')
}
catch {
    Write-Host ("[ERROR] schtasks failed: {0}" -f $_.Exception.Message) -ForegroundColor Red
    exit 1
}

$marker = @{
    TaskName      = $TaskName
    LogonTaskName = $LogonTaskName
    PublishPath   = $PublishPath
    TriggerMode   = 'AtStartup+AtLogOn'
    InstalledAt   = (Get-Date).ToString('o')
} | ConvertTo-Json
Set-Content -Path (Join-Path $PublishPath '.autostart-installed.json') -Value $marker -Encoding UTF8

Write-Host ''
Write-Host '[OK] Scheduled tasks registered:' -ForegroundColor Green
Write-Host ("  1) {0}      - ONSTART / SYSTEM" -f $TaskName)
Write-Host ("  2) {0} - ONLOGON / {1}" -f $LogonTaskName, $userId)
Write-Host ("  start-api.bat: {0}" -f $batPath)
Write-Host ("  logon bat:    {0}" -f $logonBatPath)
Write-Host ("  Port: {0}" -f $Port)
Write-Host ''
Write-Host 'Check: Task Scheduler -> APS / APS-Logon' -ForegroundColor Cyan
Write-Host 'Log:   logs\startup.log' -ForegroundColor Cyan
exit 0
