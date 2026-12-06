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
    . (Join-Path $LibRoot "Runtime.ps1")
    . (Join-Path $LibRoot "FileIntegrity.ps1")
    . (Join-Path $LibRoot "Hardware.ps1")
    . (Join-Path $LibRoot "ModelCache.ps1")
    . (Join-Path $LibRoot "Gguf.ps1")
    . (Join-Path $LibRoot "ModelCatalog.ps1")
    . (Join-Path $LibRoot "PortCheck.ps1")
    . (Join-Path $LibRoot "Preflight.ps1")
    . (Join-Path $LibRoot "Knowledge.ps1")
    . (Join-Path $LibRoot "Ocr.ps1")

    function Write-Zh {
        param(
            [Parameter(Mandatory = $true)]
            [string]$Base64,

            [string]$Color = ""
        )

        $text = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($Base64))
        if ([string]::IsNullOrWhiteSpace($Color)) {
            Write-Host $text
        }
        else {
            Write-Host $text -ForegroundColor $Color
        }
    }

    Write-Host ""
    Write-Zh -Base64 "UG9ydGFibGUgT2ZmbGluZSBBSSDmnKzlnLDnjq/looPmo4Dmn6U=" -Color "Cyan"
    Write-Zh -Base64 "5aaC5p6c5Ye6546wIEZhaWzvvIzor7flhYjov5DooYwgc2V0dXAuYmF077yM5oiW5oyJ5o+Q56S66KGl6b2Q5a+55bqU5paH5Lu244CC"

    $config = Get-PortableConfig -ProjectRoot $ProjectRoot
    $report = Test-PortablePreflight -ProjectRoot $ProjectRoot -CheckPort:$true
    Write-PortablePreflightReport -Report $report

    Write-Host ""
    Write-Zh -Base64 "56a757q/5paH5qGj6K+75Y+W5qOA5p+l"
    Write-Host "--------------------"
    if ([bool]$config.documentExtraction.enabled) {
        Write-Host "[Pass] OfficeDocuments: DOCX, PPTX and XLSX use built-in offline extractors." -ForegroundColor Green
    }
    else {
        Write-Host "[Warn] OfficeDocuments: temporary document extraction is disabled in config.json." -ForegroundColor Yellow
    }
    $pdfTextTool = Get-KnowledgePdftotextPath -ProjectRoot $ProjectRoot
    if (-not [string]::IsNullOrWhiteSpace($pdfTextTool)) {
        Write-Host "[Pass] PdfText: $pdfTextTool" -ForegroundColor Green
    }
    else {
        Write-Host "[Warn] PdfText: pdftotext.exe is missing. DOCX/PPTX/XLSX still work; PDFs need Poppler or OCR." -ForegroundColor Yellow
    }

    Write-Host ""
    Write-Zh -Base64 "5Y+v6YCJIE9DUiDmo4Dmn6U="
    Write-Host "-------------"
    $ocrReport = Test-PortableOcrTools -ProjectRoot $ProjectRoot -RequirePdfTools:$false
    foreach ($check in $ocrReport.Checks) {
        $color = "White"
        if ($check.Status -eq "Pass") {
            $color = "Green"
        }
        elseif ($check.Status -eq "Warn") {
            $color = "Yellow"
        }
        elseif ($check.Status -eq "Fail") {
            $color = "Yellow"
        }

        Write-Host ("[{0}] {1}: {2}" -f $check.Status, $check.Name, $check.Detail) -ForegroundColor $color
    }

    if ($report.Ready) {
        Write-Host ""
        Write-Zh -Base64 "5qOA5p+l6YCa6L+H77ya5Y+v5Lul6L+Q6KGMIHN0YXJ0LmJhdOOAgg==" -Color "Green"
        exit 0
    }

    Write-Host ""
    Write-Zh -Base64 "5qOA5p+l5pyq6YCa6L+H77ya5bu66K6u6L+Q6KGMIHNldHVwLmJhdCDmjInkuK3mloflkJHlr7zooaXpvZDmlofku7bjgII=" -Color "Yellow"
    exit 1
}
catch {
    Write-Host "[ERROR] $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
