# 检查 appsettings 中配置的 Kestrel 端口是否已被占用
# 退出码: 0=可用 1=被占用（其他程序占用，本目录 APS 无法释放）
# -KillApsOnly: 结束本安装目录的 APS 进程（含未监听端口的残留），再确认端口可用
param(
    [string]$PublishPath = $PSScriptRoot,
    [switch]$KillApsOnly
)

function Resolve-PublishRoot {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $PSScriptRoot }
    $clean = $Path.Trim().Trim('"').Trim("'")
    while ($clean.Length -gt 0 -and ($clean[-1] -eq '\' -or $clean[-1] -eq '/')) {
        $clean = $clean.Substring(0, $clean.Length - 1)
    }
    if ([string]::IsNullOrWhiteSpace($clean)) { return $PSScriptRoot }
    if (Test-Path -LiteralPath $clean) { return (Resolve-Path -LiteralPath $clean).Path }
    return $clean
}

function Get-ConfiguredPort {
    param([string]$Root)
    $port = 9999
    $cfg = Join-Path $Root 'appsettings.json'
    if (-not (Test-Path -LiteralPath $cfg)) { return $port }
    try {
        $j = Get-Content -LiteralPath $cfg -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($j.AutoStart.Port -and [int]$j.AutoStart.Port -gt 0) { return [int]$j.AutoStart.Port }
        $url = $j.Kestrel.Endpoints.Http.Url
        if ($url -match ':(\d+)\s*$') { return [int]$matches[1] }
    }
    catch { }
    return $port
}

function Get-ListenerProcessIds {
    param([int]$Port)
    # 不用 Get-NetTCPConnection：首次加载 NetTCPIP 在部分机器上会卡住几十秒，双击像没反应
    $ids = New-Object 'System.Collections.Generic.HashSet[int]'
    $pattern = ':' + $Port + '\s+\S+\s+LISTENING\s+(\d+)'
    foreach ($line in @(netstat -ano -p TCP 2>$null)) {
        if ($line -match $pattern) {
            [void]$ids.Add([int]$Matches[1])
        }
    }
    return @($ids)
}

function Get-ProcessCim {
    param([int]$ProcessId)
    Get-CimInstance Win32_Process -Filter "ProcessId=$ProcessId" -ErrorAction SilentlyContinue
}

function Test-ProcessFromInstallRoot {
    param(
        [int]$ProcessId,
        [string]$InstallRoot
    )
    $proc = Get-ProcessCim -ProcessId $ProcessId
    if (-not $proc) { return $false }
    if ([string]::IsNullOrWhiteSpace($proc.ExecutablePath)) { return $false }
    $exeDir = [IO.Path]::GetFullPath([IO.Path]::GetDirectoryName($proc.ExecutablePath))
    $root = [IO.Path]::GetFullPath($InstallRoot)
    return $exeDir.Equals($root, [StringComparison]::OrdinalIgnoreCase)
}

function Get-InstallApsProcessIds {
    param(
        [string]$InstallRoot,
        [int]$Port
    )
    $ids = New-Object 'System.Collections.Generic.HashSet[int]'
    $root = [IO.Path]::GetFullPath($InstallRoot)

    foreach ($procId in @(Get-ListenerProcessIds -Port $Port)) {
        if (Test-ProcessFromInstallRoot -ProcessId $procId -InstallRoot $InstallRoot) {
            [void]$ids.Add([int]$procId)
        }
    }

    foreach ($proc in @(Get-CimInstance Win32_Process -Filter "Name = 'APS.exe'" -ErrorAction SilentlyContinue)) {
        $exe = $proc.ExecutablePath
        if ([string]::IsNullOrWhiteSpace($exe)) { continue }
        $exeDir = [IO.Path]::GetFullPath([IO.Path]::GetDirectoryName($exe))
        if ($exeDir.Equals($root, [StringComparison]::OrdinalIgnoreCase)) {
            [void]$ids.Add([int]$proc.ProcessId)
        }
    }

    foreach ($proc in @(Get-CimInstance Win32_Process -Filter "Name = 'dotnet.exe'" -ErrorAction SilentlyContinue)) {
        $cmd = $proc.CommandLine
        if ([string]::IsNullOrWhiteSpace($cmd)) { continue }
        if ($cmd.IndexOf($root, [StringComparison]::OrdinalIgnoreCase) -ge 0 -and
            $cmd.IndexOf('APS.dll', [StringComparison]::OrdinalIgnoreCase) -ge 0) {
            [void]$ids.Add([int]$proc.ProcessId)
        }
    }

    return @($ids)
}

function Write-PortOccupants {
    param(
        [string]$InstallRoot,
        [int]$Port
    )
    foreach ($procId in @(Get-ListenerProcessIds -Port $Port)) {
        $proc = Get-ProcessCim -ProcessId $procId
        $name = if ($proc) { $proc.Name } else { '?' }
        $path = if ($proc) { $proc.ExecutablePath } else { '?' }
        $tag = if (Test-ProcessFromInstallRoot -ProcessId $procId -InstallRoot $InstallRoot) { '本实例' } else { '其他程序' }
        Write-Host "  PID $procId  ($name) [$tag] $path"
    }
}

function Stop-InstallApsProcesses {
    param(
        [string]$InstallRoot,
        [int]$Port,
        [int[]]$ProcessIds
    )
    $pids = @($ProcessIds)
    if ($pids.Count -eq 0) {
        return (@(Get-ListenerProcessIds -Port $Port).Count -eq 0)
    }

    foreach ($procId in $pids) {
        Write-Host "正在结束本实例 PID $procId ..."
        Stop-Process -Id $procId -Force -ErrorAction SilentlyContinue
    }

    $deadline = [DateTime]::UtcNow.AddSeconds(8)
    do {
        Start-Sleep -Milliseconds 300
        $alive = @($pids | Where-Object { Get-Process -Id $_ -ErrorAction SilentlyContinue })
        if ($alive.Count -eq 0) { break }
    } while ([DateTime]::UtcNow -lt $deadline)

    foreach ($procId in $pids) {
        if (Get-Process -Id $procId -ErrorAction SilentlyContinue) {
            Stop-Process -Id $procId -Force -ErrorAction SilentlyContinue
        }
    }
    Start-Sleep -Milliseconds 300

    return (@(Get-ListenerProcessIds -Port $Port).Count -eq 0)
}

$root = Resolve-PublishRoot $PublishPath
$port = Get-ConfiguredPort $root

if ($KillApsOnly) {
    Write-Host "正在检查本目录是否已有 APS 进程（端口 $port）..."
    $own = @(Get-InstallApsProcessIds -InstallRoot $root -Port $port)
    if ($own.Count -gt 0) {
        Write-Host "本目录 APS 已在运行，正在结束以便重新启动..."
    }
    if (Stop-InstallApsProcesses -InstallRoot $root -Port $port -ProcessIds $own) {
        if ($own.Count -gt 0) {
            Write-Host ("端口 {0} 已释放，将重新启动本实例。" -f $port) -ForegroundColor Green
        }
        exit 0
    }

    Write-Host ""
    Write-Host "[错误] 端口 $port 仍被占用，无法启动本目录 APS。" -ForegroundColor Red
    Write-Host "  安装目录: $root"
    Write-Host ""
    Write-PortOccupants -InstallRoot $root -Port $port
    Write-Host ""
    Write-Host "占用进程不属于本安装目录时，请改 appsettings.json 中的 Kestrel 端口。"
    Write-Host "勿使用 taskkill /IM APS.exe /F（会误杀其他端口的 APS 实例）。"
    exit 1
}

$listeners = @(Get-ListenerProcessIds -Port $port)
if ($listeners.Count -eq 0) { exit 0 }

Write-Host ""
Write-Host "[错误] 端口 $port 已被占用，APS 无法启动。" -ForegroundColor Red
Write-Host "  安装目录: $root"
Write-Host ""
Write-PortOccupants -InstallRoot $root -Port $port
Write-Host ""
Write-Host "处理："
Write-Host "  1) 再运行一次 APS-启动.bat（会自动结束本目录旧进程并重启）"
Write-Host "  2) 或运行 APS-结束旧进程.bat"
Write-Host "  3) 或修改 appsettings.json 中 Kestrel 端口"
Write-Host "  4) 勿使用 taskkill /IM APS.exe /F（会误杀其他端口的 APS 实例）"
Write-Host ""
exit 1
