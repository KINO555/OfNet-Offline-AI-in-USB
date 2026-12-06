param(
    [string]$TesseractZipUrl = "",
    [string]$PopplerZipUrl = "",
    [switch]$SkipTessdata,
    [switch]$SkipPoppler,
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
    . (Join-Path $LibRoot "FileIntegrity.ps1")
    . (Join-Path $LibRoot "Ocr.ps1")
    . (Join-Path $LibRoot "OcrRuntime.ps1")

    $downloadDir = Join-Path $ProjectRoot "downloads\ocr"
    $tesseractDir = Join-Path $ProjectRoot "tools\tesseract"
    $popplerDir = Join-Path $ProjectRoot "tools\poppler"
    New-Item -ItemType Directory -Force -Path $downloadDir, $tesseractDir, $popplerDir | Out-Null

    Write-Host ""
    Write-Host "Portable Offline AI OCR runtime helper"
    Write-Host "--------------------------------------"
    Write-Host "This step needs internet access only while downloading OCR runtime files."
    Write-Host ""

    if (-not [string]::IsNullOrWhiteSpace($TesseractZipUrl)) {
        if (Test-Path -LiteralPath $TesseractZipUrl -PathType Leaf) {
            $tesseractZip = (Resolve-Path -LiteralPath $TesseractZipUrl).Path
            Write-Host "Using local Tesseract runtime zip:"
            Write-Host $tesseractZip
        }
        else {
            $tesseractZip = Join-Path $downloadDir "tesseract-runtime.zip"
            Write-Host "Downloading Tesseract runtime zip..."
            Save-PortableModelFromUrls -Urls (Get-PortableChinaFriendlyDownloadUrls -Url $TesseractZipUrl) -DestinationPath $tesseractZip | Out-Null
        }

        $installed = Install-PortableOcrZipRuntime -ZipPath $tesseractZip -TargetDir $tesseractDir -ExecutableName "tesseract.exe"
        Write-Host "Tesseract installed from zip:" -ForegroundColor Green
        Write-Host $installed.Executable
        Write-Host ""
    }
    elseif (Test-Path -LiteralPath (Join-Path $tesseractDir "tesseract.exe") -PathType Leaf) {
        Write-Host "Tesseract runtime already exists, skipped." -ForegroundColor Yellow
        Write-Host ""
    }
    else {
        Write-Host "Tesseract runtime zip URL was not provided." -ForegroundColor Yellow
        Write-Host "Put tesseract.exe into tools\tesseract\, or rerun with:"
        Write-Host "powershell -NoProfile -ExecutionPolicy Bypass -File scripts\Prepare-OcrRuntime.ps1 -TesseractZipUrl <portable-zip-url>"
        Write-Host ""
    }

    if (-not $SkipTessdata) {
        Write-Host "Preparing tessdata language files..."
        $tessdataResults = Save-PortableOcrTessdata -ProjectRoot $ProjectRoot -Force:$Force
        foreach ($item in $tessdataResults) {
            Write-Host ("[{0}] {1}: {2}" -f $item.Action, $item.Language, $item.Path)
        }
        Write-Host ""
    }

    if (-not $SkipPoppler) {
        try {
            $existingPoppler = Get-PortablePdftoppmPath -ProjectRoot $ProjectRoot
            if ((-not [string]::IsNullOrWhiteSpace($existingPoppler)) -and [string]::IsNullOrWhiteSpace($PopplerZipUrl) -and -not $Force) {
                Write-Host "Poppler runtime already exists, skipped." -ForegroundColor Yellow
                Write-Host $existingPoppler
                Write-Host ""
            }
            elseif ([string]::IsNullOrWhiteSpace($PopplerZipUrl)) {
                Write-Host "Finding latest Poppler Windows release..."
                $headers = Get-PortableGithubRequestHeaders
                try {
                    $release = Invoke-WebRequest -Uri "https://api.github.com/repos/oschwartz10612/poppler-windows/releases/latest" -UseBasicParsing -Headers $headers
                    $asset = Select-PopplerWindowsReleaseAsset -ReleaseJson $release.Content
                }
                catch {
                    Write-Host ("[Warn] GitHub API request failed: {0}" -f $_.Exception.Message) -ForegroundColor Yellow
                    Write-Host "Trying GitHub releases page fallback..."
                    $releasePage = Invoke-WebRequest -Uri "https://github.com/oschwartz10612/poppler-windows/releases" -UseBasicParsing -Headers $headers
                    $asset = Select-PopplerWindowsReleaseAssetFromHtml -ReleasesHtml $releasePage.Content
                }

                $PopplerZipUrl = $asset.Url
                $popplerZipName = $asset.Name
            }
            elseif (-not [string]::IsNullOrWhiteSpace($PopplerZipUrl)) {
                if (Test-Path -LiteralPath $PopplerZipUrl -PathType Leaf) {
                    $popplerZipName = [IO.Path]::GetFileName($PopplerZipUrl)
                }
                else {
                    $popplerZipName = "poppler-runtime.zip"
                }
            }

            if (-not [string]::IsNullOrWhiteSpace($PopplerZipUrl)) {
                if (Test-Path -LiteralPath $PopplerZipUrl -PathType Leaf) {
                    $popplerZip = (Resolve-Path -LiteralPath $PopplerZipUrl).Path
                    Write-Host "Using local Poppler runtime zip:"
                    Write-Host $popplerZip
                }
                else {
                    $popplerZip = Join-Path $downloadDir $popplerZipName
                    Write-Host "Downloading Poppler runtime zip..."
                    Save-PortableModelFromUrls -Urls (Get-PortableChinaFriendlyDownloadUrls -Url $PopplerZipUrl) -DestinationPath $popplerZip | Out-Null
                }

                $installedPoppler = Install-PortableOcrZipRuntime -ZipPath $popplerZip -TargetDir $popplerDir -ExecutableName "pdftoppm.exe"
                Write-Host "Poppler installed from zip:" -ForegroundColor Green
                Write-Host $installedPoppler.Executable
                Write-Host ""
            }
        }
        catch {
            Write-Host ("[Warn] Poppler preparation failed: {0}" -f $_.Exception.Message) -ForegroundColor Yellow
            Write-Host "Image OCR can still work without Poppler. PDF OCR needs tools\poppler\pdftoppm.exe."
            Write-Host "You can rerun with -PopplerZipUrl <portable-poppler-zip-url> or prepare tools\poppler\ manually."
            Write-Host ""
        }
    }

    $report = Test-PortableOcrTools -ProjectRoot $ProjectRoot -RequirePdfTools:$false
    foreach ($check in $report.Checks) {
        $color = "White"
        if ($check.Status -eq "Pass") {
            $color = "Green"
        }
        elseif ($check.Status -eq "Warn") {
            $color = "Yellow"
        }
        elseif ($check.Status -eq "Fail") {
            $color = "Red"
        }

        Write-Host ("[{0}] {1}: {2}" -f $check.Status, $check.Name, $check.Detail) -ForegroundColor $color
    }

    Write-Host ""
    if ($report.Ready) {
        Write-Host "OCR runtime is ready." -ForegroundColor Green
        exit 0
    }

    Write-Host "OCR runtime is not fully ready yet. Tesseract main program is still required." -ForegroundColor Yellow
    exit 1
}
catch {
    Write-Host ""
    Write-Host "[ERROR] $($_.Exception.Message)" -ForegroundColor Red
    Write-Host ""
    Write-Host "You can also prepare OCR manually by placing files under tools\tesseract\ and tools\poppler\."
    exit 1
}
