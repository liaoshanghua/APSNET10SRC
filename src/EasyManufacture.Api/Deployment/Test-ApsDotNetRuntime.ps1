# Detect .NET 10 runtimes for APS (ASP.NET Core + Windows Desktop).
# Exit: 0=OK 1=generic fail 2=no AspNetCore 3=no Desktop 4=both missing 10=no dotnet
param(
    [string]$PublishPath = $PSScriptRoot,
    [string]$MinimumVersion = '10.0.0'
)

function Resolve-PublishRoot {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $PSScriptRoot }
    $clean = $Path.Trim().Trim('"').Trim("'")
    while ($clean.Length -gt 0 -and ($clean[-1] -eq '\' -or $clean[-1] -eq '/')) {
        $clean = $clean.Substring(0, $clean.Length - 1)
    }
    if ([string]::IsNullOrWhiteSpace($clean)) { return $PSScriptRoot }
    if (Test-Path -LiteralPath $clean) {
        return (Resolve-Path -LiteralPath $clean).Path
    }
    return $clean
}

$PublishPath = Resolve-PublishRoot $PublishPath

function Get-DotNetExePath {
    param([string]$Root)
    $pathFile = Join-Path $Root '.dotnet-local-path'
    if (Test-Path $pathFile) {
        $dir = (Get-Content $pathFile -Raw).Trim()
        $exe = Join-Path $dir 'dotnet.exe'
        if (Test-Path $exe) { return $exe }
    }
    foreach ($candidate in @(
            (Join-Path $Root 'runtime\dotnet\dotnet.exe'),
            (Join-Path $env:LOCALAPPDATA 'dotnet\dotnet.exe'),
            (Join-Path ${env:ProgramFiles} 'dotnet\dotnet.exe')
        )) {
        if ($candidate -and (Test-Path $candidate)) { return $candidate }
    }
    $cmd = Get-Command dotnet -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

function Test-FrameworkFromList {
    param([string[]]$Lines, [string]$Framework, [string]$MinVersion)
    $min = [Version]$MinVersion
    foreach ($line in $Lines) {
        if ($line -match "^$([regex]::Escape($Framework))\s+(\S+)") {
            $ver = [Version]$Matches[1]
            if ($ver.Major -eq $min.Major -and $ver -ge $min) { return $true }
        }
    }
    return $false
}

function Test-FrameworkFromShared {
    param([string]$DotNetExe, [string]$FrameworkFolder, [string]$MinVersion)
    if (-not $DotNetExe) { return $false }
    $root = Split-Path -Parent $DotNetExe
    $shared = Join-Path $root "shared\$FrameworkFolder"
    if (-not (Test-Path -LiteralPath $shared)) { return $false }
    $min = [Version]$MinVersion
    Get-ChildItem -LiteralPath $shared -Directory -ErrorAction SilentlyContinue | ForEach-Object {
        try {
            $ver = [Version]$_.Name
            if ($ver.Major -eq $min.Major -and $ver -ge $min) { return $true }
        }
        catch { }
    }
    return $false
}

function Test-RuntimePresent {
    param([string]$DotNetExe, [string[]]$Lines, [string]$ListName, [string]$SharedName, [string]$MinVersion)
    if (Test-FrameworkFromList $Lines $ListName $MinVersion) { return $true }
    return (Test-FrameworkFromShared $DotNetExe $SharedName $MinVersion)
}

$dotnet = Get-DotNetExePath $PublishPath
if (-not $dotnet) { exit 10 }

$lines = @(& $dotnet --list-runtimes 2>$null)

$hasAspNet = Test-RuntimePresent $dotnet $lines 'Microsoft.AspNetCore.App' 'Microsoft.AspNetCore.App' $MinimumVersion
$hasDesktop = Test-RuntimePresent $dotnet $lines 'Microsoft.WindowsDesktop.App' 'Microsoft.WindowsDesktop.App' $MinimumVersion

if ($hasAspNet -and $hasDesktop) { exit 0 }
if (-not $hasAspNet -and -not $hasDesktop) { exit 4 }
if (-not $hasAspNet) { exit 2 }
exit 3
