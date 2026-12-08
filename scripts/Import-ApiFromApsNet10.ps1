# 公版 APSNET10 Api -> 源码版 EasyManufacture.Net10
# 默认：只同步 Legacy/APSAPIController.LegacyBusiness.cs
# 全量 Api 目录同步（不含 csproj / Lib*.props）：加 -Full

param(
    [string]$ApsNet10Root = '',
    [switch]$Full,
    [switch]$WhatIf
)

$ErrorActionPreference = 'Stop'
$net10 = Split-Path $PSScriptRoot -Parent
if ([string]::IsNullOrWhiteSpace($ApsNet10Root)) {
    $ApsNet10Root = Join-Path $net10 '..\APSNET10'
}
$ApsNet10Root = [IO.Path]::GetFullPath($ApsNet10Root)

$apiSrc = Join-Path $ApsNet10Root 'src\EasyManufacture.Api'
$apiDest = Join-Path $net10 'src\EasyManufacture.Api'

if (-not (Test-Path -LiteralPath $apiSrc)) {
    throw "Public Api folder not found: $apiSrc"
}
if (-not (Test-Path -LiteralPath $apiDest)) {
    throw "Source Api folder not found: $apiDest"
}

$relLegacy = 'Legacy\APSAPIController.LegacyBusiness.cs'

if (-not $Full) {
    $srcFile = Join-Path $apiSrc $relLegacy
    $destFile = Join-Path $apiDest $relLegacy
    if (-not (Test-Path -LiteralPath $srcFile)) {
        throw "Source file not found: $srcFile"
    }
    Write-Host "Sync (default): $relLegacy" -ForegroundColor Cyan
    Write-Host "  from: $srcFile" -ForegroundColor DarkGray
    Write-Host "  to:   $destFile" -ForegroundColor DarkGray
    if ($WhatIf) {
        Write-Host "[WhatIf] would copy 1 file" -ForegroundColor Yellow
    }
    else {
        $destDir = Split-Path $destFile -Parent
        if (-not (Test-Path -LiteralPath $destDir)) {
            New-Item -ItemType Directory -Path $destDir -Force | Out-Null
        }
        Copy-Item -LiteralPath $srcFile -Destination $destFile -Force
        Write-Host "Done." -ForegroundColor Green
    }
    return
}

Write-Host "Sync Api FULL: $apiSrc -> $apiDest" -ForegroundColor Cyan
Write-Host "Skip: EasyManufacture.Api.csproj, LibRefs.props, LibRuntime.props" -ForegroundColor DarkGray

$robocopyArgs = @(
    $apiSrc,
    $apiDest,
    '/E',
    '/XD', 'bin', 'obj', '.vs',
    '/XF', 'EasyManufacture.Api.csproj', 'EasyManufacture.LibRefs.props', 'EasyManufacture.LibRuntime.props', '*.user',
    '/NFL', '/NDL', '/NJH', '/NJS', '/nc', '/ns', '/np'
)
if ($WhatIf) { $robocopyArgs += '/L' }

& robocopy @robocopyArgs | Out-Host
if ($LASTEXITCODE -ge 8) { throw "robocopy failed: $LASTEXITCODE" }

Write-Host "Done. Verify: dotnet build EasyManufacture.Net10.sln -c Release" -ForegroundColor Green
