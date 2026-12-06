function Get-PortableDocumentConfigValue {
    param(
        [Parameter(Mandatory = $true)]
        [AllowNull()]
        [object]$Config,

        [Parameter(Mandatory = $true)]
        [string]$Name,

        [Parameter(Mandatory = $true)]
        [AllowNull()]
        [object]$DefaultValue
    )

    if ($null -eq $Config -or $null -eq $Config.documentExtraction) {
        return $DefaultValue
    }
    $property = $Config.documentExtraction.PSObject.Properties | Where-Object { $_.Name -eq $Name } | Select-Object -First 1
    if ($null -eq $property -or $null -eq $property.Value) {
        return $DefaultValue
    }
    return $property.Value
}

function Test-PortableDocumentExtractionEnabled {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Config
    )

    return [bool](Get-PortableDocumentConfigValue -Config $Config -Name "enabled" -DefaultValue $true)
}

function Get-PortableDocumentMaxUploadBytes {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Config
    )

    return [int](Get-PortableDocumentConfigValue -Config $Config -Name "maxUploadBytes" -DefaultValue 15728640)
}

function Get-PortableDocumentMaxExtractedChars {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Config
    )

    return [int](Get-PortableDocumentConfigValue -Config $Config -Name "maxExtractedChars" -DefaultValue 120000)
}

function Get-PortableDocumentAllowedExtensions {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Config
    )

    $defaults = @(".txt", ".md", ".markdown", ".csv", ".log", ".json", ".pdf", ".docx", ".pptx", ".xlsx")
    $configured = Get-PortableDocumentConfigValue -Config $Config -Name "allowedExtensions" -DefaultValue $defaults
    $values = @(
        $configured | ForEach-Object {
            $value = ([string]$_).Trim().ToLowerInvariant()
            if (-not [string]::IsNullOrWhiteSpace($value)) {
                if (-not $value.StartsWith(".")) {
                    $value = ".$value"
                }
                $value
            }
        }
    )
    if ($values.Count -eq 0) {
        return $defaults
    }
    return $values
}

function Test-PortableDocumentUploadExtension {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Config,

        [Parameter(Mandatory = $true)]
        [string]$FileName
    )

    $extension = [IO.Path]::GetExtension($FileName).ToLowerInvariant()
    return -not [string]::IsNullOrWhiteSpace($extension) -and
        (Get-PortableDocumentAllowedExtensions -Config $Config) -contains $extension
}

function Test-PortableDocumentUploadSignature {
    param(
        [Parameter(Mandatory = $true)]
        [string]$FileName,

        [Parameter(Mandatory = $true)]
        [AllowEmptyCollection()]
        [byte[]]$Bytes
    )

    $extension = [IO.Path]::GetExtension($FileName).ToLowerInvariant()
    if ($extension -eq ".pdf") {
        return $Bytes.Length -ge 5 -and [Text.Encoding]::ASCII.GetString($Bytes, 0, 5) -eq "%PDF-"
    }
    if ($extension -in @(".docx", ".pptx", ".xlsx")) {
        if ($Bytes.Length -lt 4 -or $Bytes[0] -ne 80 -or $Bytes[1] -ne 75) {
            return $false
        }
        return ($Bytes[2] -eq 3 -and $Bytes[3] -eq 4) -or
            ($Bytes[2] -eq 5 -and $Bytes[3] -eq 6) -or
            ($Bytes[2] -eq 7 -and $Bytes[3] -eq 8)
    }
    if ($extension -in @(".txt", ".md", ".markdown", ".csv", ".log", ".json")) {
        if ($Bytes.Length -eq 0) {
            return $true
        }
        $hasUtf16Bom = $Bytes.Length -ge 2 -and (
            ($Bytes[0] -eq 255 -and $Bytes[1] -eq 254) -or
            ($Bytes[0] -eq 254 -and $Bytes[1] -eq 255)
        )
        if ($hasUtf16Bom) {
            return $true
        }
        $sampleLength = [Math]::Min($Bytes.Length, 4096)
        $nullCount = 0
        for ($i = 0; $i -lt $sampleLength; $i++) {
            if ($Bytes[$i] -eq 0) {
                $nullCount++
            }
        }
        return $nullCount -le [Math]::Max(2, [Math]::Floor($sampleLength / 100))
    }
    return $false
}

function ConvertFrom-PortableDocumentTextBytes {
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyCollection()]
        [byte[]]$Bytes
    )

    if ($Bytes.Length -eq 0) {
        return [pscustomobject]@{ Text = ""; Encoding = "empty" }
    }

    if ($Bytes.Length -ge 3 -and $Bytes[0] -eq 239 -and $Bytes[1] -eq 187 -and $Bytes[2] -eq 191) {
        return [pscustomobject]@{ Text = [Text.Encoding]::UTF8.GetString($Bytes, 3, $Bytes.Length - 3); Encoding = "UTF-8 BOM" }
    }
    if ($Bytes.Length -ge 2 -and $Bytes[0] -eq 255 -and $Bytes[1] -eq 254) {
        return [pscustomobject]@{ Text = [Text.Encoding]::Unicode.GetString($Bytes, 2, $Bytes.Length - 2); Encoding = "UTF-16 LE" }
    }
    if ($Bytes.Length -ge 2 -and $Bytes[0] -eq 254 -and $Bytes[1] -eq 255) {
        return [pscustomobject]@{ Text = [Text.Encoding]::BigEndianUnicode.GetString($Bytes, 2, $Bytes.Length - 2); Encoding = "UTF-16 BE" }
    }

    try {
        $strictUtf8 = New-Object Text.UTF8Encoding($false, $true)
        return [pscustomobject]@{ Text = $strictUtf8.GetString($Bytes); Encoding = "UTF-8" }
    }
    catch {
        try {
            $gb18030 = [Text.Encoding]::GetEncoding(54936)
            return [pscustomobject]@{ Text = $gb18030.GetString($Bytes); Encoding = "GB18030" }
        }
        catch {
            return [pscustomobject]@{ Text = [Text.Encoding]::Default.GetString($Bytes); Encoding = [Text.Encoding]::Default.WebName }
        }
    }
}

function Remove-PortableDocumentTempDirectory {
    param(
        [AllowNull()]
        [string]$Path
    )

    if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -LiteralPath $Path -PathType Container)) {
        return
    }
    $resolved = [IO.Path]::GetFullPath($Path).TrimEnd([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar)
    $tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar)
    $prefix = $tempRoot + [IO.Path]::DirectorySeparatorChar
    $name = Split-Path -Leaf $resolved
    if ($resolved.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase) -and
        $name.StartsWith("portable-ai-document-", [StringComparison]::OrdinalIgnoreCase)) {
        Remove-Item -LiteralPath $resolved -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Remove-PortableStaleDocumentTempDirectories {
    param(
        [int]$MinimumAgeHours = 12
    )

    $cutoff = (Get-Date).ToUniversalTime().AddHours(-[Math]::Max(1, $MinimumAgeHours))
    $directories = @(
        Get-ChildItem -LiteralPath ([IO.Path]::GetTempPath()) -Directory -Filter "portable-ai-document-*" -ErrorAction SilentlyContinue |
            Where-Object { $_.LastWriteTimeUtc -lt $cutoff }
    )
    foreach ($directory in $directories) {
        Remove-PortableDocumentTempDirectory -Path $directory.FullName
    }
    return $directories.Count
}

function Read-PortablePdfDocument {
    param([string]$ProjectRoot, [object]$Config, [string]$PdfPath, [string]$OutputTextPath)

    $text = ""
    $extractor = "pdf-text"
    try {
        Convert-KnowledgePdfToText -ProjectRoot $ProjectRoot -PdfPath $PdfPath -OutputTextPath $OutputTextPath
        $text = Get-Content -LiteralPath $OutputTextPath -Raw -Encoding UTF8
    }
    catch {
        $text = ""
    }

    $useOcrFallback = [bool](Get-PortableDocumentConfigValue -Config $Config -Name "ocrFallbackForPdf" -DefaultValue $true)
    if ($useOcrFallback -and ([string]$text).Trim().Length -lt 40 -and [bool]$Config.ocr.enabled) {
        $tools = Test-PortableOcrTools -ProjectRoot $ProjectRoot -RequirePdfTools:$true
        if ($tools.Ready) {
            $ocrText = Invoke-PortablePdfOcr `
                -PdftoppmPath $tools.PdftoppmPath `
                -TesseractPath $tools.TesseractPath `
                -TessdataPath $tools.TessdataPath `
                -PdfPath $PdfPath `
                -Language ([string]$Config.ocr.language) `
                -Dpi ([int]$Config.ocr.dpi) `
                -MaxPages ([int]$Config.ocr.maxPdfPages) `
                -TimeoutSeconds ([int]$Config.ocr.processTimeoutSeconds)
            if (-not [string]::IsNullOrWhiteSpace($ocrText)) {
                return [pscustomobject]@{ Text = $ocrText; Extractor = "pdf-ocr"; UsedOcrFallback = $true }
            }
        }
    }
    if ([string]::IsNullOrWhiteSpace($text)) {
        throw "No text could be extracted from the PDF. Install Poppler, or prepare OCR for scanned PDFs."
    }
    return [pscustomobject]@{ Text = (ConvertTo-PortablePdfPageText -Text $text); Extractor = $extractor; UsedOcrFallback = $false }
}

function Invoke-PortableDocumentUpload {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot,

        [Parameter(Mandatory = $true)]
        [object]$Config,

        [Parameter(Mandatory = $true)]
        [string]$FileName,

        [Parameter(Mandatory = $true)]
        [string]$DataBase64,

        [switch]$ForKnowledge
    )

    if (-not (Test-PortableDocumentExtractionEnabled -Config $Config)) {
        throw "Temporary document extraction is disabled in config.json."
    }
    if (-not (Test-PortableDocumentUploadExtension -Config $Config -FileName $FileName)) {
        throw "Unsupported temporary document type: $FileName"
    }
    if ([string]::IsNullOrWhiteSpace($DataBase64)) {
        throw "Document upload body is empty."
    }

    try {
        $bytes = [Convert]::FromBase64String($DataBase64)
    }
    catch {
        throw "Document upload data is not valid base64."
    }

    $maxUploadBytes = Get-PortableDocumentMaxUploadBytes -Config $Config
    if ($bytes.Length -gt $maxUploadBytes) {
        throw "Document upload is too large: $($bytes.Length) bytes. Limit: $maxUploadBytes bytes."
    }
    if (-not (Test-PortableDocumentUploadSignature -FileName $FileName -Bytes $bytes)) {
        throw "Document content does not match its file extension: $FileName"
    }

    $extension = [IO.Path]::GetExtension($FileName).ToLowerInvariant()
    $tempDir = Join-Path ([IO.Path]::GetTempPath()) ("portable-ai-document-" + [Guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Force -Path $tempDir | Out-Null

    try {
        $inputPath = Join-Path $tempDir "input$extension"
        [IO.File]::WriteAllBytes($inputPath, $bytes)

        $text = ""
        $extractor = ""
        $encoding = ""
        $usedOcrFallback = $false

        switch ($extension) {
            { $_ -in @(".txt", ".md", ".markdown", ".csv", ".log", ".json") } {
                $decoded = ConvertFrom-PortableDocumentTextBytes -Bytes $bytes
                $text = [string]$decoded.Text
                $encoding = [string]$decoded.Encoding
                $extractor = "text"
            }
            ".docx" {
                $text = Convert-KnowledgeDocxToText -DocxPath $inputPath
                $extractor = "docx"
            }
            ".pptx" {
                $text = Convert-KnowledgePptxToText -PptxPath $inputPath
                $extractor = "pptx"
            }
            ".xlsx" {
                $text = Convert-KnowledgeXlsxToText -XlsxPath $inputPath
                $extractor = "xlsx"
            }
            ".pdf" {
                $pdf = Read-PortablePdfDocument -ProjectRoot $ProjectRoot -Config $Config -PdfPath $inputPath -OutputTextPath (Join-Path $tempDir "pdf-text.txt")
                $text = $pdf.Text
                $extractor = $pdf.Extractor
                $usedOcrFallback = $pdf.UsedOcrFallback
            }
        }

        $normalized = Normalize-KnowledgeText -Text ([string]$text)
        if ([string]::IsNullOrWhiteSpace($normalized)) {
            throw "No readable text was found in: $FileName"
        }

        $originalLength = $normalized.Length
        $maxExtractedChars = Get-PortableDocumentMaxExtractedChars -Config $Config
        if ($ForKnowledge -and $originalLength -gt [Math]::Max(500000, $maxExtractedChars)) {
            throw "The extracted text is too long for the library. Split the document into smaller parts and upload each part."
        }
        $truncated = -not $ForKnowledge -and $originalLength -gt $maxExtractedChars
        if ($truncated) {
            $normalized = $normalized.Substring(0, $maxExtractedChars)
        }

        $unitCount = switch ($extractor) {
            "pptx" { [regex]::Matches($normalized, "(?m)^\[Slide \d+\]$").Count }
            "xlsx" { [regex]::Matches($normalized, "(?m)^\[Sheet \d+\]$").Count }
            { $_ -like "pdf-*" } { [Math]::Max(1, [regex]::Matches($normalized, "(?m)^\[Page \d+\]$").Count) }
            default { 0 }
        }

        $result = [pscustomobject]@{
            FileName = [IO.Path]::GetFileName($FileName)
            Extension = $extension
            Text = $normalized
            Length = $normalized.Length
            OriginalLength = $originalLength
            Truncated = $truncated
            Extractor = $extractor
            Encoding = $encoding
            UnitCount = [int]$unitCount
            UsedOcrFallback = $usedOcrFallback
        }
        if ($ForKnowledge) {
            $result | Add-Member -NotePropertyName SourceBytes -NotePropertyValue $bytes
        }
        return $result
    }
    finally {
        Remove-PortableDocumentTempDirectory -Path $tempDir
    }
}
