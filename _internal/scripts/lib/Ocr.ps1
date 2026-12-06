function New-PortableOcrCheck {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Name,

        [ValidateSet("Pass", "Warn", "Fail")]
        [string]$Status,

        [Parameter(Mandatory = $true)]
        [string]$Detail
    )

    return [pscustomobject]@{
        Name = $Name
        Status = $Status
        Detail = $Detail
    }
}

function Get-PortableTesseractPath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot
    )

    $candidates = @(
        (Join-Path $ProjectRoot "tools\tesseract\tesseract.exe"),
        (Join-Path $ProjectRoot "tools\tesseract\bin\tesseract.exe")
    )

    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            return $candidate
        }
    }

    return $null
}

function Get-PortableTessdataPath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot
    )

    $candidates = @(
        (Join-Path $ProjectRoot "tools\tesseract\tessdata"),
        (Join-Path $ProjectRoot "tools\tesseract\share\tessdata")
    )

    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate -PathType Container) {
            return $candidate
        }
    }

    return $null
}

function Get-PortablePdftoppmPath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot
    )

    $candidates = @(
        (Join-Path $ProjectRoot "tools\poppler\pdftoppm.exe"),
        (Join-Path $ProjectRoot "tools\poppler\bin\pdftoppm.exe"),
        (Join-Path $ProjectRoot "tools\poppler\Library\bin\pdftoppm.exe")
    )

    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            return $candidate
        }
    }

    return $null
}

function Test-PortableOcrTools {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot,

        [bool]$RequirePdfTools = $false
    )

    $checks = New-Object Collections.Generic.List[object]
    $ready = $true

    $tesseract = Get-PortableTesseractPath -ProjectRoot $ProjectRoot
    if ([string]::IsNullOrWhiteSpace($tesseract)) {
        $ready = $false
        $checks.Add((New-PortableOcrCheck -Name "Tesseract" -Status "Fail" -Detail "Missing tools\tesseract\tesseract.exe"))
    }
    else {
        $checks.Add((New-PortableOcrCheck -Name "Tesseract" -Status "Pass" -Detail $tesseract))
    }

    $tessdata = Get-PortableTessdataPath -ProjectRoot $ProjectRoot
    if ([string]::IsNullOrWhiteSpace($tessdata)) {
        $ready = $false
        $checks.Add((New-PortableOcrCheck -Name "Tessdata" -Status "Fail" -Detail "Missing tools\tesseract\tessdata"))
    }
    else {
        $eng = Join-Path $tessdata "eng.traineddata"
        $chi = Join-Path $tessdata "chi_sim.traineddata"
        if ((Test-Path -LiteralPath $eng -PathType Leaf) -and (Test-Path -LiteralPath $chi -PathType Leaf)) {
            $checks.Add((New-PortableOcrCheck -Name "Tessdata" -Status "Pass" -Detail $tessdata))
        }
        else {
            $ready = $false
            $checks.Add((New-PortableOcrCheck -Name "Tessdata" -Status "Fail" -Detail "Missing eng.traineddata or chi_sim.traineddata in $tessdata"))
        }
    }

    $pdftoppm = Get-PortablePdftoppmPath -ProjectRoot $ProjectRoot
    if ([string]::IsNullOrWhiteSpace($pdftoppm)) {
        if ($RequirePdfTools) {
            $ready = $false
            $checks.Add((New-PortableOcrCheck -Name "Pdftoppm" -Status "Fail" -Detail "Missing tools\poppler\pdftoppm.exe"))
        }
        else {
            $checks.Add((New-PortableOcrCheck -Name "Pdftoppm" -Status "Warn" -Detail "Missing tools\poppler\pdftoppm.exe. PDF OCR will be skipped."))
        }
    }
    else {
        $checks.Add((New-PortableOcrCheck -Name "Pdftoppm" -Status "Pass" -Detail $pdftoppm))
    }

    return [pscustomobject]@{
        Ready = $ready
        Checks = $checks.ToArray()
        TesseractPath = $tesseract
        TessdataPath = $tessdata
        PdftoppmPath = $pdftoppm
    }
}

function Resolve-PortableOcrOutputPath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$SourcePath,

        [Parameter(Mandatory = $true)]
        [string]$OutputRoot,

        [string]$InputRoot = ""
    )

    $name = [IO.Path]::GetFileNameWithoutExtension($SourcePath)
    $name = $name -replace "[^A-Za-z0-9._-]", "-"
    $name = $name.Trim("-")
    if ([string]::IsNullOrWhiteSpace($name)) {
        $name = "ocr-output"
    }

    $extension = [IO.Path]::GetExtension($SourcePath).TrimStart(".").ToLowerInvariant()
    if ([string]::IsNullOrWhiteSpace($extension)) {
        $extension = "file"
    }

    $sourceIdentity = [IO.Path]::GetFullPath($SourcePath)
    if (-not [string]::IsNullOrWhiteSpace($InputRoot)) {
        $inputFullPath = [IO.Path]::GetFullPath($InputRoot).TrimEnd("\", "/")
        if ($sourceIdentity.StartsWith($inputFullPath + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
            $sourceIdentity = $sourceIdentity.Substring($inputFullPath.Length).TrimStart("\", "/")
        }
    }

    $sourceIdentity = $sourceIdentity.Replace("\", "/").ToLowerInvariant()
    $identityHash = (Get-PortableTextFingerprint -Text $sourceIdentity).Substring(0, 10)
    return Join-Path $OutputRoot "$name.$extension-$identityHash.ocr.txt"
}

function Get-PortableOcrInputFiles {
    param(
        [Parameter(Mandatory = $true)]
        [string]$InputRoot
    )

    if (-not (Test-Path -LiteralPath $InputRoot -PathType Container)) {
        return @()
    }

    $extensions = @(".png", ".jpg", ".jpeg", ".bmp", ".tif", ".tiff", ".pdf")
    return @(
        Get-ChildItem -LiteralPath $InputRoot -Recurse -File |
            Where-Object { $extensions -contains $_.Extension.ToLowerInvariant() } |
            Sort-Object FullName
    )
}

function Join-PortableOcrProcessArguments {
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$Arguments
    )

    return (($Arguments | ForEach-Object {
        if ($_ -notmatch '[\s"]') {
            $_
        }
        else {
            '"' + ($_ -replace '"', '\"') + '"'
        }
    }) -join " ")
}

function Invoke-PortableOcrProcess {
    param(
        [Parameter(Mandatory = $true)]
        [string]$FilePath,

        [Parameter(Mandatory = $true)]
        [string[]]$Arguments,

        [int]$TimeoutSeconds = 120
    )

    $stdout = Join-Path ([IO.Path]::GetTempPath()) ("portable-ai-ocr-" + [Guid]::NewGuid().ToString("N") + ".out")
    $stderr = Join-Path ([IO.Path]::GetTempPath()) ("portable-ai-ocr-" + [Guid]::NewGuid().ToString("N") + ".err")
    $process = $null
    try {
        $process = Start-Process `
            -FilePath $FilePath `
            -ArgumentList (Join-PortableOcrProcessArguments -Arguments $Arguments) `
            -WorkingDirectory (Split-Path -Parent $FilePath) `
            -PassThru `
            -WindowStyle Hidden `
            -RedirectStandardOutput $stdout `
            -RedirectStandardError $stderr

        if (-not $process.WaitForExit($TimeoutSeconds * 1000)) {
            Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue
            throw "OCR tool timed out after $TimeoutSeconds seconds: $([IO.Path]::GetFileName($FilePath))"
        }
        $process.WaitForExit()

        $output = ""
        $errorText = ""
        if (Test-Path -LiteralPath $stdout -PathType Leaf) {
            $output = [string](Get-Content -Raw -LiteralPath $stdout -Encoding UTF8 -ErrorAction SilentlyContinue)
        }
        if (Test-Path -LiteralPath $stderr -PathType Leaf) {
            $errorText = [string](Get-Content -Raw -LiteralPath $stderr -Encoding UTF8 -ErrorAction SilentlyContinue)
        }

        return [pscustomobject]@{
            ExitCode = [int]$process.ExitCode
            Output = $output.Trim()
            Error = $errorText.Trim()
        }
    }
    finally {
        if ($null -ne $process) {
            $process.Dispose()
        }
        Remove-Item -LiteralPath $stdout, $stderr -Force -ErrorAction SilentlyContinue
    }
}

function Invoke-PortableImageOcr {
    param(
        [Parameter(Mandatory = $true)]
        [string]$TesseractPath,

        [Parameter(Mandatory = $true)]
        [string]$TessdataPath,

        [Parameter(Mandatory = $true)]
        [string]$ImagePath,

        [Parameter(Mandatory = $true)]
        [string]$Language,

        [int]$TimeoutSeconds = 120
    )

    $result = Invoke-PortableOcrProcess `
        -FilePath $TesseractPath `
        -Arguments @($ImagePath, "stdout", "-l", $Language, "--tessdata-dir", $TessdataPath) `
        -TimeoutSeconds $TimeoutSeconds
    if ($result.ExitCode -ne 0) {
        throw "Tesseract failed for $ImagePath`n$($result.Error)"
    }

    return $result.Output.Trim()
}

function Remove-PortablePdfOcrTempDirectory {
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
        $name.StartsWith("portable-ai-ocr-", [StringComparison]::OrdinalIgnoreCase)) {
        Remove-Item -LiteralPath $resolved -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Invoke-PortablePdfOcr {
    param(
        [Parameter(Mandatory = $true)]
        [string]$PdftoppmPath,

        [Parameter(Mandatory = $true)]
        [string]$TesseractPath,

        [Parameter(Mandatory = $true)]
        [string]$TessdataPath,

        [Parameter(Mandatory = $true)]
        [string]$PdfPath,

        [Parameter(Mandatory = $true)]
        [string]$Language,

        [int]$Dpi = 200,

        [int]$MaxPages = 20,

        [int]$TimeoutSeconds = 120
    )

    $tempDir = Join-Path ([IO.Path]::GetTempPath()) ("portable-ai-ocr-" + [Guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Force -Path $tempDir | Out-Null

    try {
        $prefix = Join-Path $tempDir "page"
        $render = Invoke-PortableOcrProcess `
            -FilePath $PdftoppmPath `
            -Arguments @("-f", "1", "-l", ([string]$MaxPages), "-r", ([string]$Dpi), "-png", $PdfPath, $prefix) `
            -TimeoutSeconds $TimeoutSeconds
        if ($render.ExitCode -ne 0) {
            throw "pdftoppm failed for $PdfPath`n$($render.Error)"
        }

        $pages = Get-ChildItem -LiteralPath $tempDir -Filter "page-*.png" -File | Sort-Object Name
        if ($pages.Count -eq 0) {
            throw "pdftoppm did not create page images for $PdfPath"
        }

        $parts = New-Object Collections.Generic.List[string]
        $pageNumber = 0
        foreach ($page in $pages) {
            $pageNumber++
            $text = Invoke-PortableImageOcr -TesseractPath $TesseractPath -TessdataPath $TessdataPath -ImagePath $page.FullName -Language $Language -TimeoutSeconds $TimeoutSeconds
            if (-not [string]::IsNullOrWhiteSpace($text)) {
                $parts.Add("[Page $pageNumber]`n$text")
            }
        }

        return ($parts.ToArray() -join "`n`n").Trim()
    }
    finally {
        Remove-PortablePdfOcrTempDirectory -Path $tempDir
    }
}

function Invoke-PortableOcrBatch {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot,

        [Parameter(Mandatory = $true)]
        [object]$Config
    )

    $inputRoot = Resolve-PortablePath -ProjectRoot $ProjectRoot -Path ([string]$Config.ocr.inputPath)
    $outputRoot = Resolve-PortablePath -ProjectRoot $ProjectRoot -Path ([string]$Config.ocr.outputPath)
    $language = [string]$Config.ocr.language
    $dpi = [int]$Config.ocr.dpi
    $maxPdfPages = [int]$Config.ocr.maxPdfPages
    $timeoutSeconds = [int]$Config.ocr.processTimeoutSeconds

    New-Item -ItemType Directory -Force -Path $inputRoot, $outputRoot | Out-Null
    $files = Get-PortableOcrInputFiles -InputRoot $inputRoot
    if ($files.Count -eq 0) {
        return [pscustomobject]@{
            Ready = $true
            InputRoot = $inputRoot
            OutputRoot = $outputRoot
            Files = $files
            Results = @()
            Errors = @()
            ToolReport = [pscustomobject]@{
                Ready = $true
                Checks = @((New-PortableOcrCheck -Name "Input" -Status "Warn" -Detail "No OCR input files found."))
                TesseractPath = $null
                TessdataPath = $null
                PdftoppmPath = $null
            }
        }
    }

    $needsPdf = $null -ne ($files | Where-Object { $_.Extension.ToLowerInvariant() -eq ".pdf" } | Select-Object -First 1)
    $tools = Test-PortableOcrTools -ProjectRoot $ProjectRoot -RequirePdfTools:$needsPdf
    if (-not $tools.Ready) {
        return [pscustomobject]@{
            Ready = $false
            InputRoot = $inputRoot
            OutputRoot = $outputRoot
            Files = $files
            Results = @()
            Errors = @()
            ToolReport = $tools
        }
    }

    $results = New-Object Collections.Generic.List[object]
    $errors = New-Object Collections.Generic.List[object]
    foreach ($file in $files) {
        try {
            $extension = $file.Extension.ToLowerInvariant()
            if ($extension -eq ".pdf") {
                $text = Invoke-PortablePdfOcr -PdftoppmPath $tools.PdftoppmPath -TesseractPath $tools.TesseractPath -TessdataPath $tools.TessdataPath -PdfPath $file.FullName -Language $language -Dpi $dpi -MaxPages $maxPdfPages -TimeoutSeconds $timeoutSeconds
            }
            else {
                $text = Invoke-PortableImageOcr -TesseractPath $tools.TesseractPath -TessdataPath $tools.TessdataPath -ImagePath $file.FullName -Language $language -TimeoutSeconds $timeoutSeconds
            }

            $outputPath = Resolve-PortableOcrOutputPath -SourcePath $file.FullName -OutputRoot $outputRoot -InputRoot $inputRoot
            Set-Content -LiteralPath $outputPath -Value $text -Encoding UTF8
            $results.Add([pscustomobject]@{
                Source = $file.FullName
                Output = $outputPath
                Length = $text.Length
            })
        }
        catch {
            $errors.Add([pscustomobject]@{
                Source = $file.FullName
                Message = $_.Exception.Message
            })
        }
    }

    return [pscustomobject]@{
        Ready = $true
        InputRoot = $inputRoot
        OutputRoot = $outputRoot
        Files = $files
        Results = $results.ToArray()
        Errors = $errors.ToArray()
        ToolReport = $tools
    }
}
