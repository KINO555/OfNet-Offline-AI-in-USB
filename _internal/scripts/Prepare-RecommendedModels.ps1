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
    . (Join-Path $LibRoot "Download.ps1")
    . (Join-Path $LibRoot "Gguf.ps1")
    . (Join-Path $LibRoot "ModelCatalog.ps1")

    $config = Get-PortableConfig -ProjectRoot $ProjectRoot
    $modelsDir = Join-Path $ProjectRoot "models"
    New-Item -ItemType Directory -Force -Path $modelsDir | Out-Null

    $options = Get-PortableModelDownloadOptions -Config $config
    if ($options.Count -eq 0) {
        throw "No downloadable model options are configured in config.json."
    }

    Write-Host ""
    Write-Host "Portable Offline AI recommended model downloader"
    Write-Host "------------------------------------------------"
    Write-Host "This step needs internet access while downloading."
    Write-Host "Models folder: $modelsDir"
    Write-Host ""

    foreach ($option in $options) {
        $fileName = [string]$option.file
        $urls = Get-PortableModelDownloadUrls -Option $option -PreferChinaMirror
        $destination = Join-Path $modelsDir $fileName

        Write-Host "Model: $($option.name)"
        Write-Host "File:  $fileName"

        if ((Test-Path -LiteralPath $destination -PathType Leaf) -and -not $Force) {
            $item = Get-Item -LiteralPath $destination
            $integrity = Test-PortableGgufIntegrityCached -Path $destination
            if ($integrity.Status -eq "Fail") {
                Write-Host "Status: existing file is invalid; re-download with -Force or delete it first." -ForegroundColor Red
                Write-Host $integrity.Detail
                throw "Existing model file failed GGUF integrity check: $destination"
            }
            else {
                Write-Host "Status: already exists, skipped ($($item.Length) bytes)." -ForegroundColor Yellow
            }
            Write-Host ""
            continue
        }

        $usedUrl = Save-PortableModelFromUrls -Urls $urls -DestinationPath $destination
        $downloaded = Get-Item -LiteralPath $destination
        if ($downloaded.Length -le 0) {
            throw "Downloaded file is empty: $destination"
        }
        Assert-PortableGgufIntegrity -Path $destination -Label "Downloaded model" | Out-Null

        Write-Host "Status: downloaded ($($downloaded.Length) bytes)." -ForegroundColor Green
        Write-Host "URL:    $usedUrl"
        Write-Host ""
    }

    Write-Host "Recommended model download step finished." -ForegroundColor Green
    Write-Host "Run select-model.bat to choose which model start.bat should load."
    exit 0
}
catch {
    Write-Host ""
    Write-Host "[ERROR] $($_.Exception.Message)" -ForegroundColor Red
    Write-Host ""
    Write-Host "You can download GGUF files manually and put them into models\."
    exit 1
}
