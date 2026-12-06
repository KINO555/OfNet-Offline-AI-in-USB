param(
    [int]$ChunkChars = 900,
    [int]$OverlapChars = 120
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
    . (Join-Path $LibRoot "FileIntegrity.ps1")
    . (Join-Path $LibRoot "Knowledge.ps1")
    . (Join-Path $LibRoot "Ocr.ps1")
    . (Join-Path $LibRoot "DocumentExtraction.ps1")

    Write-Host ""
    Write-Host "Portable Offline AI knowledge builder"
    Write-Host "-------------------------------------"
    Write-Host "Raw folder: knowledge\raw"
    Write-Host "Chunk chars: $ChunkChars"
    Write-Host "Overlap chars: $OverlapChars"
    Write-Host ""

    $result = Build-PortableKnowledgeIndex -ProjectRoot $ProjectRoot -ChunkChars $ChunkChars -OverlapChars $OverlapChars

    Write-Host "Knowledge index generated:" -ForegroundColor Green
    Write-Host $result.IndexPath
    Write-Host $result.WebIndexPath
    Write-Host ""
    Write-Host "Documents: $($result.DocumentCount)"
    Write-Host "Chunks:    $($result.ChunkCount)"
    Write-Host "Errors:    $($result.ErrorCount)"

    if ($result.ErrorCount -gt 0) {
        Write-Host ""
        Write-Host "Some documents could not be indexed. Open knowledge\index\knowledge.json for details." -ForegroundColor Yellow
    }

    exit 0
}
catch {
    Write-Host ""
    Write-Host "[ERROR] $($_.Exception.Message)" -ForegroundColor Red
    Write-Host ""
    Write-Host "Put .txt, .md, .csv, .docx, .pptx, .xlsx, or text-based .pdf files into knowledge\raw, then run this again."
    exit 1
}
