# Encoding for publish/Deployment:
#   .ps1  -> UTF-8 with BOM (PowerShell 5.1 parses Chinese reliably)
#   .bat  -> UTF-8 WITHOUT BOM (BOM makes CMD eat first char: powershell -> owershell)
param(
    [Parameter(Mandatory = $true)]
    [string] $TargetDir
)

$ErrorActionPreference = 'Stop'
if (-not (Test-Path -LiteralPath $TargetDir)) { return }

$utf8Bom = New-Object System.Text.UTF8Encoding $true
$utf8NoBom = New-Object System.Text.UTF8Encoding $false
$psCount = 0
$batCount = 0

Get-ChildItem -LiteralPath $TargetDir -File -Recurse -ErrorAction SilentlyContinue |
    Where-Object { $_.Extension -in '.ps1', '.bat' } |
    ForEach-Object {
        $text = [System.IO.File]::ReadAllText($_.FullName).TrimStart([char]0xFEFF)
        if ($_.Extension -eq '.ps1') {
            [System.IO.File]::WriteAllText($_.FullName, $text, $utf8Bom)
            $psCount++
        }
        else {
            [System.IO.File]::WriteAllText($_.FullName, $text, $utf8NoBom)
            $batCount++
        }
    }

Write-Host ("Encoding normalized: {0} .ps1 (BOM), {1} .bat (no BOM) in {2}" -f $psCount, $batCount, $TargetDir)
