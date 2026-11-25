# ASCII only. Stop APS.exe whose path is this script folder (not other installs).
$root = [IO.Path]::GetFullPath($PSScriptRoot)
Get-CimInstance Win32_Process -Filter "Name = 'APS.exe'" -ErrorAction SilentlyContinue | ForEach-Object {
    if ([string]::IsNullOrWhiteSpace($_.ExecutablePath)) { return }
    $dir = [IO.Path]::GetFullPath([IO.Path]::GetDirectoryName($_.ExecutablePath))
    if ($dir.Equals($root, [StringComparison]::OrdinalIgnoreCase)) {
        Write-Host ("stop PID " + $_.ProcessId)
        Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
    }
}
Start-Sleep -Milliseconds 500
