function Normalize-KnowledgeText {
    param(
        [AllowNull()]
        [string]$Text
    )

    if ($null -eq $Text) {
        return ""
    }

    $normalized = $Text -replace "`r`n", "`n"
    $normalized = $normalized -replace "`r", "`n"
    $normalized = $normalized -replace "\t", " "
    $normalized = $normalized -replace "[ ]{2,}", " "
    $normalized = $normalized -replace "(\n\s*){3,}", "`n`n"
    return $normalized.Trim()
}

function ConvertTo-KnowledgeTokens {
    param(
        [AllowNull()]
        [string]$Text
    )

    $tokens = New-Object Collections.Generic.HashSet[string]
    if ([string]::IsNullOrWhiteSpace($Text)) {
        return @()
    }

    $lower = $Text.ToLowerInvariant()

    [regex]::Matches($lower, "[a-z0-9][a-z0-9._-]{1,}") | ForEach-Object {
        [void]$tokens.Add($_.Value)
    }

    [regex]::Matches($Text, "[\u4e00-\u9fff]+") | ForEach-Object {
        $segment = $_.Value
        $chars = $segment.ToCharArray()

        if ($chars.Length -eq 1) {
            [void]$tokens.Add([string]$chars[0])
            return
        }

        if ($chars.Length -le 8) {
            [void]$tokens.Add($segment)
        }

        foreach ($size in @(2, 3)) {
            if ($chars.Length -lt $size) {
                continue
            }

            for ($i = 0; $i -le $chars.Length - $size; $i++) {
                [void]$tokens.Add(([string]::new($chars, $i, $size)))
            }
        }
    }

    return @($tokens | Sort-Object)
}

function Split-KnowledgeText {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Text,

        [int]$ChunkChars = 900,

        [int]$OverlapChars = 120
    )

    $textValue = Normalize-KnowledgeText -Text $Text
    if ([string]::IsNullOrWhiteSpace($textValue)) {
        return @()
    }

    if ($ChunkChars -lt 1) {
        throw "ChunkChars must be at least 1."
    }

    if ($OverlapChars -lt 0 -or $OverlapChars -ge $ChunkChars) {
        throw "OverlapChars must be zero or less than ChunkChars."
    }

    $chunks = New-Object Collections.Generic.List[object]
    $step = $ChunkChars - $OverlapChars
    $start = 0
    $index = 0

    while ($start -lt $textValue.Length) {
        $end = [Math]::Min($textValue.Length, $start + $ChunkChars)
        if ($end -lt $textValue.Length) {
            $minimumBoundary = $start + [Math]::Floor($ChunkChars * 0.55)
            $searchLength = $end - $minimumBoundary
            if ($searchLength -gt 0) {
                $window = $textValue.Substring($minimumBoundary, $searchLength)
                $boundary = -1
                foreach ($marker in @("`n`n", "`n", ([string][char]0x3002), ([string][char]0xFF01), ([string][char]0xFF1F), ". ", "! ", "? ", "; ", ([string][char]0xFF1B))) {
                    $candidate = $window.LastIndexOf($marker, [StringComparison]::Ordinal)
                    if ($candidate -ge 0) {
                        $candidateEnd = $minimumBoundary + $candidate + $marker.Length
                        if ($candidateEnd -gt $boundary) {
                            $boundary = $candidateEnd
                        }
                    }
                }

                if ($boundary -gt $start) {
                    $end = $boundary
                }
            }
        }

        $length = $end - $start
        $chunkText = $textValue.Substring($start, $length).Trim()
        if (-not [string]::IsNullOrWhiteSpace($chunkText)) {
            $chunks.Add([pscustomobject]@{
                Index = $index
                Start = $start
                Text = $chunkText
            })
            $index++
        }

        if ($end -ge $textValue.Length) {
            break
        }

        $start = [Math]::Max($start + 1, $end - $OverlapChars)
    }

    return $chunks.ToArray()
}

function Add-KnowledgeZipAssemblies {
    try {
        Add-Type -AssemblyName System.IO.Compression -ErrorAction SilentlyContinue
        Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
    }
    catch {
        throw "Office document support needs .NET zip support. This Windows PowerShell environment could not load it."
    }
}

function Read-KnowledgeZipArchiveEntryText {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Archive,

        [Parameter(Mandatory = $true)]
        [string]$EntryName,

        [int64]$MaxEntryBytes = 33554432
    )

    $entry = $Archive.Entries | Where-Object { $_.FullName -eq $EntryName } | Select-Object -First 1
    if ($null -eq $entry) {
        return $null
    }
    if ([int64]$entry.Length -gt $MaxEntryBytes) {
        throw "Office document XML part is too large: $EntryName"
    }

    $stream = $entry.Open()
    try {
        $reader = New-Object IO.StreamReader($stream, [Text.Encoding]::UTF8, $true)
        try {
            return $reader.ReadToEnd()
        }
        finally {
            $reader.Dispose()
        }
    }
    finally {
        $stream.Dispose()
    }
}

function Get-KnowledgePackagePartNumber {
    param(
        [Parameter(Mandatory = $true)]
        [string]$EntryName
    )

    $match = [regex]::Match($EntryName, "(\d+)\.xml$")
    if ($match.Success) {
        return [int]$match.Groups[1].Value
    }
    return [int]::MaxValue
}

function Assert-KnowledgeOfficePackageSafe {
    param(
        [Parameter(Mandatory = $true)]
        [string]$PackagePath,

        [Parameter(Mandatory = $true)]
        [ValidateSet("docx", "pptx", "xlsx")]
        [string]$PackageType
    )

    Add-KnowledgeZipAssemblies
    $zip = [IO.Compression.ZipFile]::OpenRead($PackagePath)
    try {
        if ($zip.Entries.Count -gt 20000) {
            throw "Office document contains too many package entries."
        }

        $totalLength = 0L
        foreach ($entry in $zip.Entries) {
            $name = [string]$entry.FullName
            if ($name.StartsWith("/") -or $name -match "(^|/)\.\.(/|$)") {
                throw "Office document contains an unsafe package path: $name"
            }

            $length = [int64]$entry.Length
            $compressedLength = [int64]$entry.CompressedLength
            if ($length -gt 67108864) {
                throw "Office document contains an oversized package entry: $name"
            }
            $totalLength += $length
            if ($totalLength -gt 536870912) {
                throw "Office document expands beyond the safe 512 MB limit."
            }
            if ($length -gt 1048576 -and $compressedLength -gt 0 -and ($length / [double]$compressedLength) -gt 500) {
                throw "Office document contains a suspiciously compressed package entry: $name"
            }
        }

        $names = @($zip.Entries | ForEach-Object { [string]$_.FullName })
        $valid = switch ($PackageType) {
            "docx" { $names -contains "word/document.xml" }
            "pptx" { $null -ne ($names | Where-Object { $_ -match "^ppt/slides/slide\d+\.xml$" } | Select-Object -First 1) }
            "xlsx" { $null -ne ($names | Where-Object { $_ -match "^xl/worksheets/sheet\d+\.xml$" } | Select-Object -First 1) }
        }
        if (-not $valid) {
            throw "File content is not a valid $PackageType document."
        }
    }
    finally {
        $zip.Dispose()
    }
}

function Read-KnowledgeZipEntryText {
    param(
        [Parameter(Mandatory = $true)]
        [string]$PackagePath,

        [Parameter(Mandatory = $true)]
        [string]$EntryName
    )

    Add-KnowledgeZipAssemblies
    $zip = [IO.Compression.ZipFile]::OpenRead($PackagePath)
    try {
        return Read-KnowledgeZipArchiveEntryText -Archive $zip -EntryName $EntryName
    }
    finally {
        $zip.Dispose()
    }
}

function Get-KnowledgeZipEntryNames {
    param(
        [Parameter(Mandatory = $true)]
        [string]$PackagePath,

        [Parameter(Mandatory = $true)]
        [string]$Prefix,

        [Parameter(Mandatory = $true)]
        [string]$Suffix
    )

    Add-KnowledgeZipAssemblies
    $zip = [IO.Compression.ZipFile]::OpenRead($PackagePath)
    try {
        return @(
            $zip.Entries |
                Where-Object { $_.FullName.StartsWith($Prefix) -and $_.FullName.EndsWith($Suffix) } |
                ForEach-Object { $_.FullName } |
                Sort-Object
        )
    }
    finally {
        $zip.Dispose()
    }
}

function ConvertFrom-KnowledgeXmlText {
    param(
        [AllowNull()]
        [string]$XmlText,

        [Parameter(Mandatory = $true)]
        [string[]]$ElementNames
    )

    if ([string]::IsNullOrWhiteSpace($XmlText)) {
        return ""
    }

    $xml = New-Object Xml.XmlDocument
    $xml.PreserveWhitespace = $false
    $xml.LoadXml($XmlText)

    $values = New-Object Collections.Generic.List[string]
    foreach ($elementName in $ElementNames) {
        $nodes = $xml.SelectNodes("//*[local-name()='$elementName']")
        foreach ($node in $nodes) {
            if (-not [string]::IsNullOrWhiteSpace($node.InnerText)) {
                $values.Add($node.InnerText)
            }
        }
    }

    return ($values.ToArray() -join "`n")
}

function Convert-KnowledgeDocxToText {
    param(
        [Parameter(Mandatory = $true)]
        [string]$DocxPath
    )

    Assert-KnowledgeOfficePackageSafe -PackagePath $DocxPath -PackageType "docx"
    Add-KnowledgeZipAssemblies
    $zip = [IO.Compression.ZipFile]::OpenRead($DocxPath)
    try {
        $parts = New-Object Collections.Generic.List[string]
        $mainText = ConvertFrom-KnowledgeXmlText `
            -XmlText (Read-KnowledgeZipArchiveEntryText -Archive $zip -EntryName "word/document.xml") `
            -ElementNames @("t")
        if (-not [string]::IsNullOrWhiteSpace($mainText)) {
            $parts.Add($mainText)
        }

        $supplementalEntries = @(
            $zip.Entries |
                Where-Object { $_.FullName -match "^word/(header\d+|footer\d+|footnotes|endnotes)\.xml$" } |
                Sort-Object FullName
        )
        foreach ($entry in $supplementalEntries) {
            $text = ConvertFrom-KnowledgeXmlText `
                -XmlText (Read-KnowledgeZipArchiveEntryText -Archive $zip -EntryName $entry.FullName) `
                -ElementNames @("t")
            if (-not [string]::IsNullOrWhiteSpace($text)) {
                $label = [IO.Path]::GetFileNameWithoutExtension($entry.FullName)
                $parts.Add("[$label]`n$text")
            }
        }

        return ($parts.ToArray() -join "`n`n")
    }
    finally {
        $zip.Dispose()
    }
}

function Convert-KnowledgePptxToText {
    param(
        [Parameter(Mandatory = $true)]
        [string]$PptxPath
    )

    Assert-KnowledgeOfficePackageSafe -PackagePath $PptxPath -PackageType "pptx"
    Add-KnowledgeZipAssemblies
    $zip = [IO.Compression.ZipFile]::OpenRead($PptxPath)
    try {
        $texts = New-Object Collections.Generic.List[string]
        $slideEntries = @(
            $zip.Entries |
                Where-Object { $_.FullName -match "^ppt/slides/slide\d+\.xml$" } |
                Sort-Object @{ Expression = { Get-KnowledgePackagePartNumber -EntryName $_.FullName } }, FullName
        )
        foreach ($entry in $slideEntries) {
            $slideNumber = Get-KnowledgePackagePartNumber -EntryName $entry.FullName
            $slideText = ConvertFrom-KnowledgeXmlText `
                -XmlText (Read-KnowledgeZipArchiveEntryText -Archive $zip -EntryName $entry.FullName) `
                -ElementNames @("t")
            $noteName = "ppt/notesSlides/notesSlide$slideNumber.xml"
            $notesText = ConvertFrom-KnowledgeXmlText `
                -XmlText (Read-KnowledgeZipArchiveEntryText -Archive $zip -EntryName $noteName) `
                -ElementNames @("t")

            $section = New-Object Collections.Generic.List[string]
            if (-not [string]::IsNullOrWhiteSpace($slideText)) {
                $section.Add("[Slide $slideNumber]`n$slideText")
            }
            if (-not [string]::IsNullOrWhiteSpace($notesText)) {
                $section.Add("[Slide $slideNumber notes]`n$notesText")
            }
            if ($section.Count -gt 0) {
                $texts.Add(($section.ToArray() -join "`n"))
            }
        }

        return ($texts.ToArray() -join "`n`n")
    }
    finally {
        $zip.Dispose()
    }
}

function Get-KnowledgeXlsxSharedStringsFromArchive {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Archive
    )

    $xmlText = Read-KnowledgeZipArchiveEntryText -Archive $Archive -EntryName "xl/sharedStrings.xml"
    if ([string]::IsNullOrWhiteSpace($xmlText)) {
        return @()
    }

    $xml = New-Object Xml.XmlDocument
    $xml.PreserveWhitespace = $false
    $xml.LoadXml($xmlText)

    return @(
        $xml.SelectNodes("//*[local-name()='si']") | ForEach-Object {
            $parts = New-Object Collections.Generic.List[string]
            $_.SelectNodes(".//*[local-name()='t']") | ForEach-Object {
                $parts.Add($_.InnerText)
            }
            ($parts.ToArray() -join "")
        }
    )
}

function Get-KnowledgeXlsxSharedStrings {
    param(
        [Parameter(Mandatory = $true)]
        [string]$XlsxPath
    )

    Add-KnowledgeZipAssemblies
    $zip = [IO.Compression.ZipFile]::OpenRead($XlsxPath)
    try {
        return @(Get-KnowledgeXlsxSharedStringsFromArchive -Archive $zip)
    }
    finally {
        $zip.Dispose()
    }
}

function Convert-KnowledgeXlsxToText {
    param(
        [Parameter(Mandatory = $true)]
        [string]$XlsxPath
    )

    Assert-KnowledgeOfficePackageSafe -PackagePath $XlsxPath -PackageType "xlsx"
    Add-KnowledgeZipAssemblies
    $zip = [IO.Compression.ZipFile]::OpenRead($XlsxPath)
    try {
        $sharedStrings = @(Get-KnowledgeXlsxSharedStringsFromArchive -Archive $zip)
        $lines = New-Object Collections.Generic.List[string]
        $sheetEntries = @(
            $zip.Entries |
                Where-Object { $_.FullName -match "^xl/worksheets/sheet\d+\.xml$" } |
                Sort-Object @{ Expression = { Get-KnowledgePackagePartNumber -EntryName $_.FullName } }, FullName
        )

        foreach ($entry in $sheetEntries) {
        $sheetNumber = Get-KnowledgePackagePartNumber -EntryName $entry.FullName
        $xmlText = Read-KnowledgeZipArchiveEntryText -Archive $zip -EntryName $entry.FullName
        if ([string]::IsNullOrWhiteSpace($xmlText)) {
            continue
        }

        $lines.Add("[Sheet $sheetNumber]")

        $xml = New-Object Xml.XmlDocument
        $xml.PreserveWhitespace = $false
        $xml.LoadXml($xmlText)

        foreach ($row in $xml.SelectNodes("//*[local-name()='row']")) {
            $cells = New-Object Collections.Generic.List[string]
            foreach ($cell in $row.SelectNodes("./*[local-name()='c']")) {
                $cellType = $cell.GetAttribute("t")
                $value = ""

                if ($cellType -eq "s") {
                    $valueNode = $cell.SelectSingleNode("./*[local-name()='v']")
                    if ($null -ne $valueNode) {
                        $index = 0
                        if ([int]::TryParse($valueNode.InnerText, [ref]$index) -and $index -ge 0 -and $index -lt $sharedStrings.Count) {
                            $value = $sharedStrings[$index]
                        }
                    }
                }
                elseif ($cellType -eq "inlineStr") {
                    $value = ConvertFrom-KnowledgeXmlText -XmlText $cell.OuterXml -ElementNames @("t")
                }
                else {
                    $valueNode = $cell.SelectSingleNode("./*[local-name()='v']")
                    if ($null -ne $valueNode) {
                        $value = $valueNode.InnerText
                    }
                }

                if (-not [string]::IsNullOrWhiteSpace($value)) {
                    $cells.Add($value)
                }
            }

            if ($cells.Count -gt 0) {
                $lines.Add(($cells.ToArray() -join " "))
            }
        }
        }

        return ($lines.ToArray() -join "`n")
    }
    finally {
        $zip.Dispose()
    }
}

function Get-KnowledgePdftotextPath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot
    )

    $candidates = @(
        (Join-Path $ProjectRoot "tools\poppler\pdftotext.exe"),
        (Join-Path $ProjectRoot "tools\poppler\bin\pdftotext.exe"),
        (Join-Path $ProjectRoot "tools\poppler\Library\bin\pdftotext.exe"),
        (Join-Path $ProjectRoot "tools\pdftotext\pdftotext.exe")
    )

    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            return $candidate
        }
    }

    return $null
}

function Convert-KnowledgePdfToText {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot,

        [Parameter(Mandatory = $true)]
        [string]$PdfPath,

        [Parameter(Mandatory = $true)]
        [string]$OutputTextPath
    )

    $tool = Get-KnowledgePdftotextPath -ProjectRoot $ProjectRoot
    if ([string]::IsNullOrWhiteSpace($tool)) {
        throw "PDF support needs pdftotext.exe. Put Poppler pdftotext.exe into tools\poppler\pdftotext.exe."
    }

    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $OutputTextPath) | Out-Null
    & $tool "-layout" "-enc" "UTF-8" $PdfPath $OutputTextPath
    if ($LASTEXITCODE -ne 0) {
        throw "pdftotext failed for: $PdfPath"
    }

    if (-not (Test-Path -LiteralPath $OutputTextPath -PathType Leaf)) {
        throw "pdftotext did not create output: $OutputTextPath"
    }
}

function ConvertTo-PortablePdfPageText {
    param([AllowNull()] [string]$Text)

    if ([string]::IsNullOrWhiteSpace($Text)) {
        return ""
    }

    $pages = @($Text -split "\f")
    $sections = New-Object Collections.Generic.List[string]
    for ($i = 0; $i -lt $pages.Count; $i++) {
        $page = Normalize-KnowledgeText -Text $pages[$i]
        if (-not [string]::IsNullOrWhiteSpace($page)) {
            $sections.Add("[Page $($i + 1)]`n$page")
        }
    }
    return ($sections.ToArray() -join "`n`n")
}

function Get-KnowledgeDocumentText {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot,

        [Parameter(Mandatory = $true)]
        [IO.FileInfo]$File
    )

    $extension = $File.Extension.ToLowerInvariant()
    switch ($extension) {
        { $_ -in @(".txt", ".md", ".markdown", ".csv") } {
            if (Get-Command ConvertFrom-PortableDocumentTextBytes -ErrorAction SilentlyContinue) {
                return (ConvertFrom-PortableDocumentTextBytes -Bytes ([IO.File]::ReadAllBytes($File.FullName))).Text
            }
            return Get-Content -Raw -LiteralPath $File.FullName -Encoding UTF8
        }
        ".docx" {
            return Convert-KnowledgeDocxToText -DocxPath $File.FullName
        }
        ".pptx" {
            return Convert-KnowledgePptxToText -PptxPath $File.FullName
        }
        ".xlsx" {
            return Convert-KnowledgeXlsxToText -XlsxPath $File.FullName
        }
        ".pdf" {
            $rawRoot = Join-Path $ProjectRoot "knowledge\raw"
            $textRoot = Join-Path $ProjectRoot "knowledge\text"
            $relative = $File.FullName.Substring($rawRoot.Length).TrimStart("\", "/")
            $safeRelative = [IO.Path]::ChangeExtension($relative, ".txt")
            $output = Join-Path $textRoot $safeRelative
            if ((Get-Command Read-PortablePdfDocument -ErrorAction SilentlyContinue) -and
                (Get-Command Test-PortableOcrTools -ErrorAction SilentlyContinue) -and
                (Test-Path -LiteralPath (Join-Path $ProjectRoot "config.json") -PathType Leaf)) {
                $config = Get-PortableConfig -ProjectRoot $ProjectRoot
                return (Read-PortablePdfDocument -ProjectRoot $ProjectRoot -Config $config -PdfPath $File.FullName -OutputTextPath $output).Text
            }
            Convert-KnowledgePdfToText -ProjectRoot $ProjectRoot -PdfPath $File.FullName -OutputTextPath $output
            return ConvertTo-PortablePdfPageText -Text (Get-Content -Raw -LiteralPath $output -Encoding UTF8)
        }
        default {
            throw "Unsupported knowledge file type: $($File.Extension)"
        }
    }
}

function Get-PortableKnowledgeExtractionCachePaths {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot,

        [Parameter(Mandatory = $true)]
        [string]$RelativePath
    )

    $cacheRoot = Join-Path $ProjectRoot "knowledge\text\cache"
    $cacheId = (Get-PortableTextFingerprint -Text $RelativePath.Replace("\", "/").ToLowerInvariant()).Substring(0, 24)
    return [pscustomobject]@{
        Root = $cacheRoot
        TextPath = Join-Path $cacheRoot "$cacheId.txt"
        MetadataPath = Join-Path $cacheRoot "$cacheId.json"
    }
}

function Get-PortableKnowledgeDocumentTextCached {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot,

        [Parameter(Mandatory = $true)]
        [IO.FileInfo]$File,

        [Parameter(Mandatory = $true)]
        [object]$SourceManifestEntry
    )

    $cache = Get-PortableKnowledgeExtractionCachePaths -ProjectRoot $ProjectRoot -RelativePath ([string]$SourceManifestEntry.path)
    if ((Test-Path -LiteralPath $cache.TextPath -PathType Leaf) -and (Test-Path -LiteralPath $cache.MetadataPath -PathType Leaf)) {
        try {
            $metadata = Get-Content -Raw -LiteralPath $cache.MetadataPath -Encoding UTF8 | ConvertFrom-Json
            if ([int]$metadata.extractorVersion -eq 3 -and
                [string]$metadata.path -eq [string]$SourceManifestEntry.path -and
                [string]$metadata.fingerprint -eq [string]$SourceManifestEntry.fingerprint) {
                return Get-Content -Raw -LiteralPath $cache.TextPath -Encoding UTF8
            }
        }
        catch {
        }
    }

    $text = Normalize-KnowledgeText -Text (Get-KnowledgeDocumentText -ProjectRoot $ProjectRoot -File $File)
    Set-PortableKnowledgeExtractionCache -ProjectRoot $ProjectRoot -SourceManifestEntry $SourceManifestEntry -Text $text
    return $text
}

function Set-PortableKnowledgeExtractionCache {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot,

        [Parameter(Mandatory = $true)]
        [object]$SourceManifestEntry,

        [AllowEmptyString()]
        [string]$Text
    )

    $cache = Get-PortableKnowledgeExtractionCachePaths -ProjectRoot $ProjectRoot -RelativePath ([string]$SourceManifestEntry.path)
    Set-PortableAtomicTextFile -Path $cache.TextPath -Value $Text
    $metadata = [ordered]@{
        extractorVersion = 3
        path = [string]$SourceManifestEntry.path
        fingerprint = [string]$SourceManifestEntry.fingerprint
        extractedAt = (Get-Date).ToUniversalTime().ToString("o")
    } | ConvertTo-Json -Depth 4
    Set-PortableAtomicTextFile -Path $cache.MetadataPath -Value $metadata
}

function Remove-PortableKnowledgeUnusedExtractionCache {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot,

        [Parameter(Mandatory = $true)]
        [AllowEmptyCollection()]
        [object[]]$SourceManifest
    )

    $cacheRoot = Join-Path $ProjectRoot "knowledge\text\cache"
    if (-not (Test-Path -LiteralPath $cacheRoot -PathType Container)) {
        return
    }

    $activeNames = New-Object Collections.Generic.HashSet[string] ([StringComparer]::OrdinalIgnoreCase)
    foreach ($entry in $SourceManifest) {
        $cache = Get-PortableKnowledgeExtractionCachePaths -ProjectRoot $ProjectRoot -RelativePath ([string]$entry.path)
        [void]$activeNames.Add((Split-Path -Leaf $cache.TextPath))
        [void]$activeNames.Add((Split-Path -Leaf $cache.MetadataPath))
    }

    Get-ChildItem -LiteralPath $cacheRoot -File | ForEach-Object {
        if (-not $activeNames.Contains($_.Name)) {
            Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue
        }
    }
}

function Get-PortableKnowledgeExtensions {
    return @(".txt", ".md", ".markdown", ".csv", ".docx", ".pptx", ".xlsx", ".pdf")
}

function Get-PortableKnowledgeRawFiles {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot
    )

    $rawDir = Join-Path $ProjectRoot "knowledge\raw"
    if (-not (Test-Path -LiteralPath $rawDir -PathType Container)) {
        return @()
    }

    $extensions = @(Get-PortableKnowledgeExtensions)
    return @(
        Get-ChildItem -LiteralPath $rawDir -Recurse -File |
            Where-Object {
                ($extensions -contains $_.Extension.ToLowerInvariant()) -and
                -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -and
                ($_.Name -notlike "README*")
            } |
            Sort-Object FullName
    )
}

function Get-PortableKnowledgeSourceManifest {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot,

        [AllowNull()]
        [object[]]$Files
    )

    $rawDir = Join-Path $ProjectRoot "knowledge\raw"
    if ($null -eq $Files) {
        $Files = @(Get-PortableKnowledgeRawFiles -ProjectRoot $ProjectRoot)
    }

    return @(
        $Files | ForEach-Object {
            $relativePath = $_.FullName.Substring($rawDir.Length).TrimStart("\", "/")
            [pscustomobject][ordered]@{
                path = $relativePath
                sizeBytes = [int64]$_.Length
                lastWriteTimeUtc = $_.LastWriteTimeUtc.ToString("o")
                fingerprint = Get-PortableFileQuickFingerprint -Path $_.FullName
            }
        } | Sort-Object path
    )
}

function Test-PortableKnowledgeIndexStale {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot
    )

    $files = @(Get-PortableKnowledgeRawFiles -ProjectRoot $ProjectRoot)
    $currentManifest = @(Get-PortableKnowledgeSourceManifest -ProjectRoot $ProjectRoot -Files $files)
    $indexPath = Join-Path $ProjectRoot "knowledge\index\knowledge.json"
    $webIndexPath = Join-Path $ProjectRoot "web\knowledge\index.json"
    if ((-not (Test-Path -LiteralPath $indexPath -PathType Leaf)) -or (-not (Test-Path -LiteralPath $webIndexPath -PathType Leaf))) {
        if ($files.Count -eq 0 -and
            (-not (Test-Path -LiteralPath $indexPath -PathType Leaf)) -and
            (-not (Test-Path -LiteralPath $webIndexPath -PathType Leaf))) {
            return [pscustomobject]@{
                ShouldBuild = $false
                Reason = "No raw knowledge files found."
                RawFileCount = 0
                NewestRawFile = $null
            }
        }

        return [pscustomobject]@{
            ShouldBuild = $true
            Reason = "Knowledge index file is missing."
            RawFileCount = $files.Count
            NewestRawFile = $(if ($files.Count -gt 0) { ($files | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1).FullName } else { $null })
        }
    }

    try {
        $index = Get-Content -Raw -LiteralPath $indexPath -Encoding UTF8 | ConvertFrom-Json
    }
    catch {
        return [pscustomobject]@{
            ShouldBuild = $true
            Reason = "Knowledge index cannot be read."
            RawFileCount = $files.Count
            NewestRawFile = $(if ($files.Count -gt 0) { ($files | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1).FullName } else { $null })
        }
    }

    if ([int]$index.version -lt 3) {
        return [pscustomobject]@{
            ShouldBuild = $true
            Reason = "Knowledge index needs a compact search index upgrade."
            RawFileCount = $files.Count
            NewestRawFile = $(if ($files.Count -gt 0) { ($files | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1).FullName } else { $null })
        }
    }

    if ([int]$index.extractorVersion -ne 3) {
        return [pscustomobject]@{
            ShouldBuild = $true
            Reason = "Knowledge index needs updated source locations."
            RawFileCount = $files.Count
            NewestRawFile = $(if ($files.Count -gt 0) { ($files | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1).FullName } else { $null })
        }
    }

    $sourceFilesProperty = $index.PSObject.Properties | Where-Object { $_.Name -eq "sourceFiles" } | Select-Object -First 1
    if ($null -eq $sourceFilesProperty) {
        return [pscustomobject]@{
            ShouldBuild = $true
            Reason = "Knowledge index needs a source manifest upgrade."
            RawFileCount = $files.Count
            NewestRawFile = $(if ($files.Count -gt 0) { ($files | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1).FullName } else { $null })
        }
    }

    $indexedManifest = @(
        @($sourceFilesProperty.Value) | ForEach-Object {
            [pscustomobject][ordered]@{
                path = [string]$_.path
                sizeBytes = [int64]$_.sizeBytes
                lastWriteTimeUtc = if ($_.lastWriteTimeUtc -is [datetime]) {
                    $_.lastWriteTimeUtc.ToUniversalTime().ToString("o")
                } else {
                    [string]$_.lastWriteTimeUtc
                }
                fingerprint = [string]$_.fingerprint
            }
        } | Sort-Object path
    )
    $currentManifestJson = ConvertTo-Json -InputObject @($currentManifest) -Depth 6 -Compress
    $indexedManifestJson = ConvertTo-Json -InputObject @($indexedManifest) -Depth 6 -Compress
    if ($currentManifestJson -ne $indexedManifestJson) {
        return [pscustomobject]@{
            ShouldBuild = $true
            Reason = "Raw knowledge files were added, changed, renamed, or removed."
            RawFileCount = $files.Count
            NewestRawFile = $(if ($files.Count -gt 0) { ($files | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1).FullName } else { $null })
        }
    }

    $indexItem = Get-Item -LiteralPath $indexPath
    $webIndexItem = Get-Item -LiteralPath $webIndexPath
    if ($indexItem.Length -ne $webIndexItem.Length -or
        (Get-PortableFileQuickFingerprint -Path $indexPath) -ne (Get-PortableFileQuickFingerprint -Path $webIndexPath)) {
        return [pscustomobject]@{
            ShouldBuild = $true
            Reason = "Knowledge index copies do not match."
            RawFileCount = $files.Count
            NewestRawFile = $(if ($files.Count -gt 0) { ($files | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1).FullName } else { $null })
        }
    }

    return [pscustomobject]@{
        ShouldBuild = $false
        Reason = "Knowledge index is up to date."
        RawFileCount = $files.Count
        NewestRawFile = $(if ($files.Count -gt 0) { ($files | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1).FullName } else { $null })
    }
}

function Update-PortableKnowledgeIndexIfNeeded {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot,

        [int]$ChunkChars = 900,

        [int]$OverlapChars = 120,

        [switch]$Force
    )

    $status = Test-PortableKnowledgeIndexStale -ProjectRoot $ProjectRoot
    if (-not $Force -and -not $status.ShouldBuild) {
        return [pscustomobject]@{
            Action = "Skipped"
            Reason = $status.Reason
            RawFileCount = $status.RawFileCount
            Result = $null
        }
    }

    $result = Build-PortableKnowledgeIndex -ProjectRoot $ProjectRoot -ChunkChars $ChunkChars -OverlapChars $OverlapChars
    return [pscustomobject]@{
        Action = "Built"
        Reason = $status.Reason
        RawFileCount = $status.RawFileCount
        Result = $result
    }
}

function Invoke-WithPortableKnowledgeLock {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot,

        [Parameter(Mandatory = $true)]
        [scriptblock]$Action
    )

    $root = [IO.Path]::GetFullPath($ProjectRoot).TrimEnd('\').ToLowerInvariant()
    $id = (Get-PortableTextFingerprint -Text $root).Substring(0, 24)
    $mutex = New-Object Threading.Mutex($false, "Local\PortableOfflineAI-Knowledge-$id")
    $acquired = $false
    try {
        try {
            $acquired = $mutex.WaitOne(30000)
        }
        catch [Threading.AbandonedMutexException] {
            $acquired = $true
        }
        if (-not $acquired) {
            throw "The knowledge library is busy. Try again after indexing finishes."
        }
        & $Action
    }
    finally {
        if ($acquired) { $mutex.ReleaseMutex() }
        $mutex.Dispose()
    }
}

function Build-PortableKnowledgeIndex {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot,

        [int]$ChunkChars = 900,

        [int]$OverlapChars = 120
    )

    Invoke-WithPortableKnowledgeLock -ProjectRoot $ProjectRoot -Action {
        Build-PortableKnowledgeIndexCore -ProjectRoot $ProjectRoot -ChunkChars $ChunkChars -OverlapChars $OverlapChars
    }
}

function Split-PortableKnowledgeDocument {
    param([string]$Type, [string]$Text, [int]$ChunkChars, [int]$OverlapChars)

    $marker = switch ($Type) {
        "pdf" { "Page \d+" }
        "pptx" { "Slide \d+(?: notes)?" }
        "xlsx" { "Sheet \d+" }
        default { "" }
    }
    $headings = @()
    if ($marker) {
        $headings = [regex]::Matches($Text, "(?m)^\[($marker)\][ \t]*(?:\n|$)")
    }
    if ($headings.Count -eq 0) {
        return (Split-KnowledgeText -Text $Text -ChunkChars $ChunkChars -OverlapChars $OverlapChars)
    }

    $chunks = New-Object Collections.Generic.List[object]
    for ($i = 0; $i -lt $headings.Count; $i++) {
        $heading = $headings[$i]
        $start = $heading.Index + $heading.Length
        $end = if ($i + 1 -lt $headings.Count) { $headings[$i + 1].Index } else { $Text.Length }
        $section = $Text.Substring($start, $end - $start).Trim()
        if (-not $section) { continue }
        foreach ($chunk in (Split-KnowledgeText -Text $section -ChunkChars $ChunkChars -OverlapChars $OverlapChars)) {
            $location = $heading.Groups[1].Value
            $chunks.Add([pscustomobject]@{
                Index = $chunks.Count
                Location = $location
                Text = "[$location]`n$($chunk.Text)"
            })
        }
    }
    return $chunks.ToArray()
}

function Build-PortableKnowledgeIndexCore {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot,

        [int]$ChunkChars = 900,

        [int]$OverlapChars = 120
    )

    $rawDir = Join-Path $ProjectRoot "knowledge\raw"
    $textDir = Join-Path $ProjectRoot "knowledge\text"
    $indexDir = Join-Path $ProjectRoot "knowledge\index"
    $webKnowledgeDir = Join-Path $ProjectRoot "web\knowledge"

    New-Item -ItemType Directory -Force -Path $rawDir, $textDir, $indexDir, $webKnowledgeDir | Out-Null

    $files = @(Get-PortableKnowledgeRawFiles -ProjectRoot $ProjectRoot)
    $sourceManifest = @(Get-PortableKnowledgeSourceManifest -ProjectRoot $ProjectRoot -Files $files)

    $documents = New-Object Collections.Generic.List[object]
    $chunks = New-Object Collections.Generic.List[object]
    $errors = New-Object Collections.Generic.List[object]
    $postings = @{}
    $manifestLookup = @{}
    foreach ($entry in $sourceManifest) {
        $manifestLookup[[string]$entry.path] = $entry
    }
    $docId = 0

    foreach ($file in $files) {
        $relativePath = $file.FullName.Substring($rawDir.Length).TrimStart("\", "/")
        try {
            $text = Normalize-KnowledgeText -Text (Get-PortableKnowledgeDocumentTextCached `
                -ProjectRoot $ProjectRoot `
                -File $file `
                -SourceManifestEntry $manifestLookup[$relativePath])
            if ([string]::IsNullOrWhiteSpace($text)) {
                $errors.Add([pscustomobject]@{
                    path = $relativePath
                    message = "Document text is empty."
                })
                continue
            }

            $document = [pscustomobject]@{
                id = "doc-$docId"
                title = [IO.Path]::GetFileNameWithoutExtension($file.Name)
                path = $relativePath
                type = $file.Extension.TrimStart(".").ToLowerInvariant()
                length = $text.Length
            }
            $documents.Add($document)

            $docChunks = Split-PortableKnowledgeDocument -Type $document.type -Text $text -ChunkChars $ChunkChars -OverlapChars $OverlapChars
            foreach ($chunk in $docChunks) {
                $chunkId = "{0}-chunk-{1}" -f $document.id, $chunk.Index
                $chunkTokens = ConvertTo-KnowledgeTokens -Text ($document.title + " " + $chunk.Text)
                $chunkPosition = $chunks.Count
                foreach ($token in $chunkTokens) {
                    if (-not $postings.ContainsKey($token)) {
                        $postings[$token] = New-Object Collections.Generic.List[int]
                    }
                    $postings[$token].Add($chunkPosition)
                }
                $chunkEntry = [ordered]@{
                    id = $chunkId
                    documentId = $document.id
                    source = $document.title
                    path = $relativePath
                    chunkIndex = $chunk.Index
                    text = $chunk.Text
                }
                if ($chunk.Location) { $chunkEntry.location = $chunk.Location }
                $chunks.Add([pscustomobject]$chunkEntry)
            }

            $docId++
        }
        catch {
            $errors.Add([pscustomobject]@{
                path = $relativePath
                message = $_.Exception.Message
            })
        }
    }

    Remove-PortableKnowledgeUnusedExtractionCache -ProjectRoot $ProjectRoot -SourceManifest $sourceManifest
    $invertedIndex = [ordered]@{}
    foreach ($token in @($postings.Keys | Sort-Object)) {
        $invertedIndex[$token] = @($postings[$token].ToArray())
    }

    $indexObject = [ordered]@{
        version = 3
        extractorVersion = 3
        createdAt = (Get-Date).ToString("s")
        chunkChars = $ChunkChars
        overlapChars = $OverlapChars
        sourceFiles = $sourceManifest
        documents = $documents.ToArray()
        chunks = $chunks.ToArray()
        invertedIndex = $invertedIndex
        errors = $errors.ToArray()
    }

    $indexPath = Join-Path $indexDir "knowledge.json"
    $webIndexPath = Join-Path $webKnowledgeDir "index.json"
    $json = $indexObject | ConvertTo-Json -Depth 20
    Set-PortableAtomicTextFile -Path $indexPath -Value $json
    Set-PortableAtomicTextFile -Path $webIndexPath -Value $json

    return [pscustomobject]@{
        IndexPath = $indexPath
        WebIndexPath = $webIndexPath
        DocumentCount = $documents.Count
        ChunkCount = $chunks.Count
        ErrorCount = $errors.Count
    }
}
