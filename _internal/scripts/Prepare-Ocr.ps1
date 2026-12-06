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
    . (Join-Path $LibRoot "FileIntegrity.ps1")
    . (Join-Path $LibRoot "Ocr.ps1")

    $config = Get-PortableConfig -ProjectRoot $ProjectRoot
    if (-not [bool]$config.ocr.enabled) {
        throw "OCR is disabled in config.json."
    }

    Write-Host ""
    Write-Host "Portable Offline AI OCR helper"
    Write-Host "------------------------------"
    Write-Host "Input folder:  $($config.ocr.inputPath)"
    Write-Host "Output folder: $($config.ocr.outputPath)"
    Write-Host "Language:      $($config.ocr.language)"
    Write-Host ""

    $result = Invoke-PortableOcrBatch -ProjectRoot $ProjectRoot -Config $config

    foreach ($check in $result.ToolReport.Checks) {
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
    Write-Host "Input files: $($result.Files.Count)"

    if (-not $result.Ready) {
        Write-Host ""
        Write-Host "OCR tools are not ready. Put portable Tesseract files into tools\tesseract\ and try again." -ForegroundColor Yellow
        Write-Host "For scanned PDF OCR, also put pdftoppm.exe into tools\poppler\."
        exit 1
    }

    Write-Host "OCR outputs: $($result.Results.Count)"
    Write-Host "OCR errors:  $($result.Errors.Count)"

    foreach ($item in $result.Results) {
        Write-Host ("[OK] {0}" -f $item.Output) -ForegroundColor Green
    }

    foreach ($item in $result.Errors) {
        Write-Host ("[ERROR] {0}: {1}" -f $item.Source, $item.Message) -ForegroundColor Red
    }

    Write-Host ""
    Write-Host "Next step: run prepare-knowledge.bat to index OCR text."
    exit 0
}
catch {
    Write-Host ""
    Write-Host "[ERROR] $($_.Exception.Message)" -ForegroundColor Red
    Write-Host ""
    Write-Host "Put images or scanned PDFs into ocr\input, install portable OCR tools, then run this again."
    exit 1
}
