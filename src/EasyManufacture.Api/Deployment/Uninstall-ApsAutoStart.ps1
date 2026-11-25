# Disable / uninstall APS auto-start (remove APS + APS-Logon, write Disabled marker)
# Run as Administrator: powershell -ExecutionPolicy Bypass -File .\Uninstall-ApsAutoStart.ps1
param(
    [string]$PublishPath = '',
    [string]$TaskName = 'APS',
    [string]$LogonTaskName = 'APS-Logon'
)

$ErrorActionPreference = 'Continue'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

function Normalize-PublishPath {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $Path }
    $clean = $Path.Trim().Trim('"').Trim("'")
    # CMD: -PublishPath "C:\APSNEW\"  ->  PowerShell receives C:\APSNEW"
    while ($clean.EndsWith('\') -or $clean.EndsWith('/')) {
        $clean = $clean.Substring(0, $clean.Length - 1)
    }
    $clean = $clean.TrimEnd('"').TrimEnd("'")
    return $clean
}

$PublishPath = Normalize-PublishPath $PublishPath

function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $p = New-Object Security.Principal.WindowsPrincipal($id)
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Remove-TaskIfExists {
    param([string]$Name)
    & schtasks.exe /Query /TN $Name 2>$null | Out-Null
    if ($LASTEXITCODE -eq 0) {
        & schtasks.exe /Delete /TN $Name /F 2>$null | Out-Null
        if ($LASTEXITCODE -eq 0) {
            Write-Host ("[OK] Removed scheduled task: {0}" -f $Name) -ForegroundColor Green
        }
        else {
            Write-Host ("[WARN] Failed to remove: {0} (need Administrator?)" -f $Name) -ForegroundColor Yellow
        }
    }
    else {
        Write-Host ("Task not found: {0}" -f $Name)
    }
}

if (-not $PublishPath) {
    if ($PSScriptRoot -and (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'APS.exe'))) {
        $PublishPath = $PSScriptRoot
    }
    elseif ($PSScriptRoot -and (Test-Path -LiteralPath (Join-Path $PSScriptRoot '..\src\EasyManufacture.Api\Deployment'))) {
        $PublishPath = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\src\EasyManufacture.Api\bin\Release\net10.0-windows\publish') -ErrorAction SilentlyContinue).Path
        if (-not $PublishPath) {
            $PublishPath = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\src\EasyManufacture.Api\bin\Release\net10.0\publish') -ErrorAction SilentlyContinue).Path
        }
    }
    if (-not $PublishPath) { $PublishPath = $PSScriptRoot }
}

Remove-TaskIfExists -Name $TaskName
Remove-TaskIfExists -Name $LogonTaskName

$pathOk = $false
if ($PublishPath) {
    try {
        $pathOk = Test-Path -LiteralPath $PublishPath -ErrorAction Stop
    }
    catch {
        Write-Host ("[WARN] Invalid PublishPath (ignored): {0}" -f $PublishPath) -ForegroundColor Yellow
        if ($PSScriptRoot -and (Test-Path -LiteralPath $PSScriptRoot)) {
            $PublishPath = $PSScriptRoot
            $pathOk = $true
            Write-Host ("[INFO] Fallback PublishPath: {0}" -f $PublishPath)
        }
    }
}

if ($pathOk) {
    $marker = @{
        TaskName      = $TaskName
        LogonTaskName = $LogonTaskName
        PublishPath   = (Resolve-Path -LiteralPath $PublishPath).Path
        TriggerMode   = 'Disabled'
        InstalledAt   = (Get-Date).ToString('o')
    } | ConvertTo-Json
    $markerPath = Join-Path $PublishPath '.autostart-installed.json'
    Set-Content -Path $markerPath -Value $marker -Encoding UTF8
    Write-Host ("[OK] Wrote disable marker: {0} (TriggerMode=Disabled)" -f $markerPath) -ForegroundColor Green
}

$remain = @()
& schtasks.exe /Query /TN $TaskName 2>$null | Out-Null
if ($LASTEXITCODE -eq 0) { $remain += $TaskName }
& schtasks.exe /Query /TN $LogonTaskName 2>$null | Out-Null
if ($LASTEXITCODE -eq 0) { $remain += $LogonTaskName }

if ($remain.Count -gt 0) {
    Write-Host ''
    Write-Host ("[WARN] Tasks still remain: {0}" -f ($remain -join ', ')) -ForegroundColor Yellow
    if (-not (Test-IsAdmin)) {
        Write-Host '[WARN] Please right-click APS-禁止开机自启.bat and Run as administrator.' -ForegroundColor Yellow
        exit 1
    }
    exit 1
}

Write-Host ''
Write-Host '[OK] Auto-start disabled. To restore: run APS-安装开机自启.bat as administrator.' -ForegroundColor Cyan
exit 0
