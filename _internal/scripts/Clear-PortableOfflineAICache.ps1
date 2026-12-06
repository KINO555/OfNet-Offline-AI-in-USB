param(
    [switch]$Force
)

$ErrorActionPreference = "Stop"

try {
    [Console]::OutputEncoding = New-Object Text.UTF8Encoding($false)
}
catch {
}

try {
    $ScriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
    $ProjectRoot = Split-Path -Parent $ScriptRoot
    $LibRoot = Join-Path $ScriptRoot "lib"
    . (Join-Path $LibRoot "Config.ps1")
    . (Join-Path $LibRoot "ModelCache.ps1")

    $config = Get-PortableConfig -ProjectRoot $ProjectRoot
    $cacheRoot = [IO.Path]::GetFullPath((Get-PortableModelCacheRoot -ProjectRoot $ProjectRoot -Config $config)).TrimEnd("\", "/")
    $driveRoot = [IO.Path]::GetPathRoot($cacheRoot).TrimEnd("\", "/")
    $projectFullPath = [IO.Path]::GetFullPath($ProjectRoot).TrimEnd("\", "/")
    if ([string]::IsNullOrWhiteSpace($cacheRoot) -or
        $cacheRoot.Equals($driveRoot, [StringComparison]::OrdinalIgnoreCase) -or
        $cacheRoot.Equals($projectFullPath, [StringComparison]::OrdinalIgnoreCase)) {
        throw "Refusing to clean an unsafe cache path: $cacheRoot"
    }

    Write-Host ""
    Write-Host "Portable Offline AI local cache cleanup" -ForegroundColor Cyan
    Write-Host "---------------------------------------"
    Write-Host "Cache directory: $cacheRoot"

    if (-not (Test-Path -LiteralPath $cacheRoot -PathType Container)) {
        Write-Host "The local cache directory does not exist. Nothing to clean." -ForegroundColor Green
        exit 0
    }

    $files = @(
        Get-ChildItem -LiteralPath $cacheRoot -File -ErrorAction SilentlyContinue |
            Where-Object {
                $_.Extension -eq ".gguf" -or
                $_.Name -like "*.portable-cache.json" -or
                $_.Name -like "*.partial-*"
            }
    )
    if ($files.Count -eq 0) {
        Write-Host "No local model cache files were found." -ForegroundColor Green
        exit 0
    }

    $totalBytes = ($files | Measure-Object -Property Length -Sum).Sum
    Write-Host ("This will remove {0} file(s) and free about {1:N2} GB." -f $files.Count, ($totalBytes / 1GB)) -ForegroundColor Yellow
    foreach ($file in $files | Sort-Object Name) {
        Write-Host ("- {0:N2} GB  {1}" -f ($file.Length / 1GB), $file.Name)
    }

    if (-not $Force) {
        Write-Host ""
        $answer = Read-Host "Type DELETE to confirm; any other input cancels"
        if ($answer.Trim() -cne "DELETE") {
            Write-Host "Cancelled. No files were removed."
            exit 0
        }
    }

    foreach ($file in $files) {
        Remove-Item -LiteralPath $file.FullName -Force
    }
    Write-Host "Local model cache removed. Model files on the USB drive were not changed." -ForegroundColor Green
    exit 0
}
catch {
    Write-Host "[ERROR] $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
