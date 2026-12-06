$ErrorActionPreference = "Stop"
$internalRoot = Split-Path -Parent $PSScriptRoot
$lib = Join-Path $internalRoot "scripts\lib"
foreach ($name in @("Config", "FileIntegrity", "Knowledge", "Ocr", "DocumentExtraction", "OcrHttp")) {
    . (Join-Path $lib "$name.ps1")
}
$library = Join-Path $lib "KnowledgeLibrary.ps1"
if (Test-Path -LiteralPath $library) { . $library }

function Assert-Equal($expected, $actual, $label) {
    if ($expected -ne $actual) { throw "${label}: expected [$expected], got [$actual]" }
    Write-Host "PASS $label"
}

function New-TestPdfBytes {
    $pages = @(
        'BT /F1 14 Tf 50 710 Td (This page is about the propulsion test baseline.) Tj ET',
        'BT /F1 14 Tf 50 710 Td (This second page contains the mission altitude value.) Tj ET'
    )
    $objects = @(
        '<< /Type /Catalog /Pages 2 0 R >>',
        '<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >>',
        '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 7 0 R >> >> /Contents 5 0 R >>',
        '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 7 0 R >> >> /Contents 6 0 R >>',
        ("<< /Length $($pages[0].Length) >>`nstream`n$($pages[0])`nendstream"),
        ("<< /Length $($pages[1].Length) >>`nstream`n$($pages[1])`nendstream"),
        '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>'
    )
    $pdf = New-Object Text.StringBuilder
    $offsets = New-Object Collections.Generic.List[int]
    [void]$pdf.Append("%PDF-1.4`n")
    for ($i = 0; $i -lt $objects.Count; $i++) {
        $offsets.Add($pdf.Length)
        [void]$pdf.Append("$($i + 1) 0 obj`n$($objects[$i])`nendobj`n")
    }
    $xref = $pdf.Length
    [void]$pdf.Append("xref`n0 8`n0000000000 65535 f `n")
    foreach ($offset in $offsets) {
        [void]$pdf.Append(("{0:0000000000} 00000 n `n" -f $offset))
    }
    [void]$pdf.Append("trailer`n<< /Size 8 /Root 1 0 R >>`nstartxref`n$xref`n%%EOF`n")
    return ([Text.Encoding]::ASCII.GetBytes($pdf.ToString()))
}

$tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\') + '\'
$fixtureName = "portable-knowledge-test-" + [Guid]::NewGuid().ToString("N")
$fixtureRoot = Join-Path $tempRoot $fixtureName
$padding = [Math]::Max(5, 169 - $fixtureRoot.Length - 1)
$projectRoot = Join-Path $fixtureRoot ("p" * $padding)

try {
    New-Item -ItemType Directory -Path $projectRoot -Force | Out-Null
    $rawRoot = Join-Path $projectRoot "knowledge\raw"
    New-Item -ItemType Directory -Path $rawRoot -Force | Out-Null
    $rawPath = Join-Path $rawRoot "manual.txt"
    [IO.File]::WriteAllText($rawPath, "Manual test material.")
    [IO.File]::WriteAllText((Join-Path $projectRoot "config.json"), '{"model":{"file":"test.gguf"}}')
    $config = Get-PortableConfig -ProjectRoot $projectRoot
    $result = Build-PortableKnowledgeIndex -ProjectRoot $projectRoot
    Assert-Equal 1 $result.DocumentCount "deep project path indexes a document"
    Assert-Equal $false (Test-PortableKnowledgeIndexStale -ProjectRoot $projectRoot).ShouldBuild "freshly built index stays fresh across PowerShell versions"

    $token = "fixture-token"
    $origin = Get-PortableOcrAllowedOrigin -Config $config
    function Invoke-KnowledgeRequest($method, $body, $requestToken = $token, $requestOrigin = $origin, $path = "/knowledge") {
        $request = [pscustomobject]@{
            Method = $method
            Path = $path
            Headers = @{ "x-portable-token" = $requestToken; origin = $requestOrigin }
            Body = if ($null -eq $body) { "" } else { ConvertTo-Json -InputObject $body -Compress }
        }
        Invoke-PortableOcrHttpRequest -Request $request -ProjectRoot $projectRoot -Config $config -ApiKey $token
    }
    Assert-Equal 401 (Invoke-KnowledgeRequest "GET" $null "missing").StatusCode "unauthenticated knowledge request is rejected"
    Assert-Equal 403 (Invoke-KnowledgeRequest "GET" $null $token "https://example.com").StatusCode "nonlocal origin is rejected"
    Assert-Equal 1 @( (Invoke-KnowledgeRequest "GET" $null).Body.documents ).Count "GET lists existing material"

    $settingsPath = "/settings/context"
    Assert-Equal 401 (Invoke-KnowledgeRequest "POST" @{ctxSize = 8192} "missing" $origin $settingsPath).StatusCode "context writes require a session token"
    Assert-Equal 403 (Invoke-KnowledgeRequest "POST" @{ctxSize = 8192} $token "https://example.com" $settingsPath).StatusCode "context writes require the local origin"
    Assert-Equal 400 (Invoke-KnowledgeRequest "POST" @{ctxSize = "8192"} $token $origin $settingsPath).StatusCode "context writes require a supported integer"
    $saved = Invoke-KnowledgeRequest "POST" @{ctxSize = 16384} $token $origin $settingsPath
    Assert-Equal 200 $saved.StatusCode "context can be saved"
    Assert-Equal $true $saved.Body.requiresRestart "new context waits for a restart"
    Assert-Equal 16384 (Invoke-KnowledgeRequest "GET" $null $token $origin $settingsPath).Body.ctxSize "saved context is read back from the drive"
    Assert-Equal 2048 $config.generation.ctxSize "running context stays unchanged"

    $uploadText = "Upload test material: orbital retrieval sample."
    $payload = @{ fileName = "lecture.txt"; dataBase64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($uploadText)) }
    $uploaded = Invoke-KnowledgeRequest "POST" $payload
    if ($uploaded.StatusCode -ne 200) { throw $uploaded.Body.error }
    Assert-Equal 2 @($uploaded.Body.documents).Count "upload is immediately indexed"
    Assert-Equal $uploadText ([IO.File]::ReadAllText((Join-Path $rawRoot "lecture.txt"))) "original upload persists on disk"
    $index = Get-Content -Raw -LiteralPath (Join-Path $projectRoot "web\knowledge\index.json") -Encoding UTF8 | ConvertFrom-Json
    Assert-Equal $uploadText ($index.chunks | Where-Object path -eq "lecture.txt").text "published web index contains the uploaded text"
    Assert-Equal $true (Invoke-KnowledgeRequest "POST" $payload).Body.duplicate "identical upload is idempotent"

    $unsafeUpload = @{ fileName = "..\unexpected.txt"; dataBase64 = $payload.dataBase64 }
    Assert-Equal 400 (Invoke-KnowledgeRequest "POST" $unsafeUpload).StatusCode "upload refuses invalid relative paths"
    Assert-Equal 400 (Invoke-KnowledgeRequest "DELETE" @{ path = "..\config.json" }).StatusCode "delete refuses out-of-folder paths"
    Assert-Equal 1 @( (Invoke-KnowledgeRequest "DELETE" @{ path = "lecture.txt" }).Body.documents ).Count "deleted material is immediately deindexed"
    Assert-Equal $false (Test-Path -LiteralPath (Join-Path $rawRoot "lecture.txt")) "deleted material is removed from disk"
    Assert-Equal $true (Test-Path -LiteralPath $rawPath) "independent material remains intact"

    $sameName = @{ fileName = "manual.txt"; dataBase64 = $payload.dataBase64 }
    Assert-Equal "manual (2).txt" (Invoke-KnowledgeRequest "POST" $sameName).Body.fileName "same-name originals are preserved"
    $badPdf = @{ fileName = "invalid.pdf"; dataBase64 = $payload.dataBase64 }
    Assert-Equal 400 (Invoke-KnowledgeRequest "POST" $badPdf).StatusCode "malformed PDF is rejected before persistence"

    $pdfText = ConvertTo-PortablePdfPageText -Text ("Page one text." + [char]12 + "Page two text.")
    $pageChunks = @(Split-PortableKnowledgeDocument -Type "pdf" -Text $pdfText -ChunkChars 80 -OverlapChars 10)
    Assert-Equal "Page 2" $pageChunks[1].Location "retrievable PDF chunks carry their own page"

    $poppler = Join-Path $internalRoot "tools\poppler"
    if (Test-Path -LiteralPath (Join-Path $poppler "pdftotext.exe") -PathType Leaf) {
        $tools = Join-Path $projectRoot "tools"
        New-Item -ItemType Directory -Path $tools -Force | Out-Null
        Copy-Item -LiteralPath $poppler -Destination $tools -Recurse
        $pdfPayload = @{ fileName = "flight.pdf"; dataBase64 = [Convert]::ToBase64String([byte[]](New-TestPdfBytes)) }
        $uploaded = Invoke-KnowledgeRequest "POST" $pdfPayload
        if ($uploaded.StatusCode -ne 200) { throw $uploaded.Body.error }
        $index = Get-Content -Raw -LiteralPath (Join-Path $projectRoot "web\knowledge\index.json") -Encoding UTF8 | ConvertFrom-Json
        $page2 = $index.chunks | Where-Object { $_.path -eq "flight.pdf" -and $_.location -eq "Page 2" }
        Assert-Equal $true ($page2.text -like "*mission altitude*") "bundled Poppler extracts an uploaded PDF with page citations"
    }
}
finally {
    if (Test-Path -LiteralPath $fixtureRoot -PathType Container) {
        $resolved = (Resolve-Path -LiteralPath $fixtureRoot).ProviderPath
        if ($resolved.StartsWith($tempRoot, [StringComparison]::OrdinalIgnoreCase) -and (Split-Path -Leaf $resolved) -eq $fixtureName) {
            Remove-Item -LiteralPath $resolved -Recurse -Force
        }
    }
}
