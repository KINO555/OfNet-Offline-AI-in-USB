function Get-PortableObjectPropertyValue {
    param(
        [Parameter(Mandatory = $true)]
        [AllowNull()]
        [object]$Object,

        [Parameter(Mandatory = $true)]
        [string]$Name,

        [Parameter(Mandatory = $true)]
        [AllowNull()]
        [object]$DefaultValue
    )

    if ($null -eq $Object) {
        return $DefaultValue
    }

    $property = $Object.PSObject.Properties | Where-Object { $_.Name -eq $Name } | Select-Object -First 1
    if ($null -eq $property -or $null -eq $property.Value) {
        return $DefaultValue
    }

    return $property.Value
}

function Get-PortableOcrServiceHost {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Config
    )

    return [string](Get-PortableObjectPropertyValue -Object $Config.ocr -Name "serviceHost" -DefaultValue "127.0.0.1")
}

function Get-PortableOcrProjectId {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot
    )

    $identity = [IO.Path]::GetFullPath($ProjectRoot).TrimEnd("\", "/").Replace("\", "/").ToLowerInvariant()
    return (Get-PortableTextFingerprint -Text $identity).Substring(0, 16)
}

function Get-PortableOcrServicePort {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Config
    )

    return [int](Get-PortableObjectPropertyValue -Object $Config.ocr -Name "servicePort" -DefaultValue 18081)
}

function Get-PortableOcrMaxUploadBytes {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Config
    )

    return [int](Get-PortableObjectPropertyValue -Object $Config.ocr -Name "maxUploadBytes" -DefaultValue 5242880)
}

function Get-PortableOcrAllowedExtensions {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Config
    )

    $defaultExtensions = @(".png", ".jpg", ".jpeg", ".bmp", ".tif", ".tiff", ".pdf")
    $extensions = Get-PortableObjectPropertyValue -Object $Config.ocr -Name "allowedExtensions" -DefaultValue $defaultExtensions
    if ($null -eq $extensions) {
        return $defaultExtensions
    }

    $values = @(
        $extensions | ForEach-Object {
            $value = [string]$_
            if (-not [string]::IsNullOrWhiteSpace($value)) {
                $value.ToLowerInvariant()
            }
        }
    )

    if ($values.Count -eq 0) {
        return $defaultExtensions
    }

    return $values
}

function Get-PortableOcrServiceUrl {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Config
    )

    $hostName = Get-PortableOcrServiceHost -Config $Config
    $port = Get-PortableOcrServicePort -Config $Config
    return "http://$hostName`:$port"
}

function Test-PortableOcrUploadExtension {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Config,

        [Parameter(Mandatory = $true)]
        [string]$FileName
    )

    $extension = [IO.Path]::GetExtension($FileName).ToLowerInvariant()
    if ([string]::IsNullOrWhiteSpace($extension)) {
        return $false
    }

    return (Get-PortableOcrAllowedExtensions -Config $Config) -contains $extension
}

function Test-PortableOcrUploadSignature {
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
    if ($extension -eq ".png") {
        return $Bytes.Length -ge 8 -and @($Bytes[0..7]) -join "," -eq "137,80,78,71,13,10,26,10"
    }
    if ($extension -eq ".jpg" -or $extension -eq ".jpeg") {
        return $Bytes.Length -ge 3 -and $Bytes[0] -eq 255 -and $Bytes[1] -eq 216 -and $Bytes[2] -eq 255
    }
    if ($extension -eq ".bmp") {
        return $Bytes.Length -ge 2 -and $Bytes[0] -eq 66 -and $Bytes[1] -eq 77
    }
    if ($extension -eq ".tif" -or $extension -eq ".tiff") {
        return $Bytes.Length -ge 4 -and (
            ($Bytes[0] -eq 73 -and $Bytes[1] -eq 73 -and $Bytes[2] -eq 42 -and $Bytes[3] -eq 0) -or
            ($Bytes[0] -eq 77 -and $Bytes[1] -eq 77 -and $Bytes[2] -eq 0 -and $Bytes[3] -eq 42)
        )
    }

    return $false
}

function Get-PortableOcrAllowedOrigin {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Config
    )

    return "http://$([string]$Config.app.host):$([int]$Config.app.port)"
}

function ConvertTo-PortableSafeUploadFileName {
    param(
        [Parameter(Mandatory = $true)]
        [string]$FileName
    )

    $name = [IO.Path]::GetFileName($FileName)
    $extension = [IO.Path]::GetExtension($name)
    $baseName = [IO.Path]::GetFileNameWithoutExtension($name)
    $baseName = $baseName -replace "[^A-Za-z0-9._-]", "-"
    $baseName = $baseName.Trim("-")

    if ([string]::IsNullOrWhiteSpace($baseName)) {
        $baseName = "ocr-upload"
    }

    return "$baseName$extension"
}

function Remove-PortableOcrUploadTempDirectory {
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
        $name.StartsWith("portable-ai-web-ocr-", [StringComparison]::OrdinalIgnoreCase)) {
        Remove-Item -LiteralPath $resolved -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Invoke-PortableOcrUpload {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot,

        [Parameter(Mandatory = $true)]
        [object]$Config,

        [Parameter(Mandatory = $true)]
        [string]$FileName,

        [Parameter(Mandatory = $true)]
        [string]$DataBase64
    )

    if (-not (Test-PortableOcrUploadExtension -Config $Config -FileName $FileName)) {
        throw "Unsupported OCR upload file type: $FileName"
    }

    if ([string]::IsNullOrWhiteSpace($DataBase64)) {
        throw "OCR upload body is empty."
    }

    try {
        $bytes = [Convert]::FromBase64String($DataBase64)
    }
    catch {
        throw "OCR upload data is not valid base64."
    }

    $maxUploadBytes = Get-PortableOcrMaxUploadBytes -Config $Config
    if ($bytes.Length -gt $maxUploadBytes) {
        throw "OCR upload is too large: $($bytes.Length) bytes. Limit: $maxUploadBytes bytes."
    }
    if (-not (Test-PortableOcrUploadSignature -FileName $FileName -Bytes $bytes)) {
        throw "OCR upload content does not match its file extension: $FileName"
    }

    $extension = [IO.Path]::GetExtension($FileName).ToLowerInvariant()
    $needsPdf = $extension -eq ".pdf"
    $tools = Test-PortableOcrTools -ProjectRoot $ProjectRoot -RequirePdfTools:$needsPdf
    if (-not $tools.Ready) {
        $details = @(
            $tools.Checks |
                Where-Object { $_.Status -eq "Fail" } |
                ForEach-Object { "$($_.Name): $($_.Detail)" }
        ) -join "; "
        throw "OCR tools are not ready. $details"
    }

    $tempDir = Join-Path ([IO.Path]::GetTempPath()) ("portable-ai-web-ocr-" + [Guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Force -Path $tempDir | Out-Null

    try {
        $safeName = ConvertTo-PortableSafeUploadFileName -FileName $FileName
        $inputPath = Join-Path $tempDir $safeName
        [IO.File]::WriteAllBytes($inputPath, $bytes)

        if ($needsPdf) {
            $text = Invoke-PortablePdfOcr `
                -PdftoppmPath $tools.PdftoppmPath `
                -TesseractPath $tools.TesseractPath `
                -TessdataPath $tools.TessdataPath `
                -PdfPath $inputPath `
                -Language ([string]$Config.ocr.language) `
                -Dpi ([int]$Config.ocr.dpi) `
                -MaxPages ([int]$Config.ocr.maxPdfPages) `
                -TimeoutSeconds ([int]$Config.ocr.processTimeoutSeconds)
        }
        else {
            $text = Invoke-PortableImageOcr `
                -TesseractPath $tools.TesseractPath `
                -TessdataPath $tools.TessdataPath `
                -ImagePath $inputPath `
                -Language ([string]$Config.ocr.language) `
                -TimeoutSeconds ([int]$Config.ocr.processTimeoutSeconds)
        }

        return [pscustomobject]@{
            FileName = [IO.Path]::GetFileName($FileName)
            Extension = $extension
            Text = [string]$text
            Length = ([string]$text).Length
        }
    }
    finally {
        Remove-PortableOcrUploadTempDirectory -Path $tempDir
    }
}

function Find-PortableByteSequence {
    param(
        [Parameter(Mandatory = $true)]
        [byte[]]$Bytes,

        [Parameter(Mandatory = $true)]
        [byte[]]$Sequence
    )

    if ($Bytes.Length -lt $Sequence.Length) {
        return -1
    }

    for ($i = 0; $i -le $Bytes.Length - $Sequence.Length; $i++) {
        $matched = $true
        for ($j = 0; $j -lt $Sequence.Length; $j++) {
            if ($Bytes[$i + $j] -ne $Sequence[$j]) {
                $matched = $false
                break
            }
        }

        if ($matched) {
            return $i
        }
    }

    return -1
}

function Read-PortableHttpRequest {
    param(
        [Parameter(Mandatory = $true)]
        [Net.Sockets.NetworkStream]$Stream,

        [int]$MaxBodyBytes = 12000000
    )

    $memory = New-Object IO.MemoryStream
    $buffer = New-Object byte[] 8192
    $headerEnd = -1
    $contentLength = 0
    $headerSeparator = [byte[]](13, 10, 13, 10)

    while ($true) {
        $read = $Stream.Read($buffer, 0, $buffer.Length)
        if ($read -le 0) {
            break
        }

        $memory.Write($buffer, 0, $read)

        if ($headerEnd -lt 0) {
            $bytes = $memory.ToArray()
            $headerEnd = Find-PortableByteSequence -Bytes $bytes -Sequence $headerSeparator
            if ($headerEnd -ge 0) {
                $headerText = [Text.Encoding]::ASCII.GetString($bytes, 0, $headerEnd)
                $lines = $headerText -split "\r\n"
                foreach ($line in $lines) {
                    $parts = $line.Split(":", 2)
                    if ($parts.Count -eq 2 -and $parts[0].Trim().ToLowerInvariant() -eq "content-length") {
                        $contentLength = [int]$parts[1].Trim()
                    }
                }

                if ($contentLength -lt 0 -or $contentLength -gt $MaxBodyBytes) {
                    throw "HTTP request body is too large."
                }
            }
        }

        if ($headerEnd -ge 0 -and $memory.Length -ge ($headerEnd + 4 + $contentLength)) {
            break
        }

        if ($memory.Length -gt ($MaxBodyBytes + 1048576)) {
            throw "HTTP request is too large."
        }
    }

    $allBytes = $memory.ToArray()
    if ($headerEnd -lt 0) {
        throw "Invalid HTTP request."
    }

    $headerRaw = [Text.Encoding]::ASCII.GetString($allBytes, 0, $headerEnd)
    $headerLines = $headerRaw -split "\r\n"
    $requestParts = $headerLines[0].Split(" ")
    if ($requestParts.Count -lt 2) {
        throw "Invalid HTTP request line."
    }

    $headers = @{}
    for ($i = 1; $i -lt $headerLines.Count; $i++) {
        $line = $headerLines[$i]
        $parts = $line.Split(":", 2)
        if ($parts.Count -eq 2) {
            $headers[$parts[0].Trim().ToLowerInvariant()] = $parts[1].Trim()
        }
    }

    $bodyStart = $headerEnd + 4
    $availableBodyBytes = [Math]::Max(0, $allBytes.Length - $bodyStart)
    $bodyLength = [Math]::Min($contentLength, $availableBodyBytes)
    $body = ""
    if ($bodyLength -gt 0) {
        $body = [Text.Encoding]::UTF8.GetString($allBytes, $bodyStart, $bodyLength)
    }

    $path = [string]$requestParts[1]
    $queryIndex = $path.IndexOf("?")
    if ($queryIndex -ge 0) {
        $path = $path.Substring(0, $queryIndex)
    }

    return [pscustomobject]@{
        Method = ([string]$requestParts[0]).ToUpperInvariant()
        Path = $path
        Headers = $headers
        Body = $body
    }
}

function Write-PortableHttpJsonResponse {
    param(
        [Parameter(Mandatory = $true)]
        [Net.Sockets.NetworkStream]$Stream,

        [int]$StatusCode = 200,

        [string]$Reason = "OK",

        [Parameter(Mandatory = $true)]
        [AllowNull()]
        [object]$Body,

        [string]$AllowedOrigin = "http://127.0.0.1:18080"
    )

    if ($null -eq $Body) {
        $json = ""
    }
    else {
        $json = $Body | ConvertTo-Json -Depth 8 -Compress
    }

    $bodyBytes = [Text.Encoding]::UTF8.GetBytes($json)
    $header = @(
        "HTTP/1.1 $StatusCode $Reason",
        "Content-Type: application/json; charset=utf-8",
        "Content-Length: $($bodyBytes.Length)",
        "Access-Control-Allow-Origin: $AllowedOrigin",
        "Access-Control-Allow-Methods: GET, POST, DELETE, OPTIONS",
        "Access-Control-Allow-Headers: Content-Type, X-Portable-Token",
        "Cache-Control: no-store",
        "Connection: close",
        "",
        ""
    ) -join "`r`n"

    $headerBytes = [Text.Encoding]::ASCII.GetBytes($header)
    $Stream.Write($headerBytes, 0, $headerBytes.Length)
    if ($bodyBytes.Length -gt 0) {
        $Stream.Write($bodyBytes, 0, $bodyBytes.Length)
    }
}

function Test-PortableLocalToolsRequestAuthorized {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Request,

        [AllowEmptyString()]
        [string]$ApiKey = ""
    )

    if ([string]::IsNullOrWhiteSpace($ApiKey)) {
        return $true
    }
    $provided = [string]$Request.Headers["x-portable-token"]
    return -not [string]::IsNullOrWhiteSpace($provided) -and $provided -ceq $ApiKey
}

function Invoke-PortableOcrHttpRequest {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Request,

        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot,

        [Parameter(Mandatory = $true)]
        [object]$Config,

        [AllowEmptyString()]
        [string]$ApiKey = ""
    )

    if ($Request.Method -eq "OPTIONS") {
        $requestOrigin = [string]$Request.Headers["origin"]
        $allowedOrigin = Get-PortableOcrAllowedOrigin -Config $Config
        if ($requestOrigin -ne $allowedOrigin) {
            return [pscustomobject]@{
                StatusCode = 403
                Reason = "Forbidden"
                Body = [ordered]@{ ok = $false; error = "Local tool requests are only accepted from the local chat page." }
            }
        }
        return [pscustomobject]@{
            StatusCode = 204
            Reason = "No Content"
            Body = $null
        }
    }

    if (-not (Test-PortableLocalToolsRequestAuthorized -Request $Request -ApiKey $ApiKey)) {
        return [pscustomobject]@{
            StatusCode = 401
            Reason = "Unauthorized"
            Body = [ordered]@{ ok = $false; error = "Local tool session authentication failed." }
        }
    }

    if ($Request.Method -eq "GET" -and $Request.Path -eq "/health") {
        $tools = Test-PortableOcrTools -ProjectRoot $ProjectRoot -RequirePdfTools:$false
        $documentReady = Test-PortableDocumentExtractionEnabled -Config $Config
        $ocrEnabled = [bool]$Config.ocr.enabled -and [bool]$Config.ocr.serviceEnabled
        $pdfTextTool = Get-KnowledgePdftotextPath -ProjectRoot $ProjectRoot
        return [pscustomobject]@{
            StatusCode = 200
            Reason = "OK"
            Body = [ordered]@{
                ok = $true
                ready = $true
                service = "portable-local-tools"
                protocolVersion = 2
                projectId = Get-PortableOcrProjectId -ProjectRoot $ProjectRoot
                documentReady = [bool]$documentReady
                knowledgeReady = [bool]($Config.knowledge.enabled -and $documentReady -and -not [string]::IsNullOrWhiteSpace($ApiKey))
                ocrReady = [bool]($ocrEnabled -and $tools.Ready)
                pdfTextReady = -not [string]::IsNullOrWhiteSpace($pdfTextTool)
                documentExtensions = @(Get-PortableDocumentAllowedExtensions -Config $Config)
                checks = @($tools.Checks)
            }
        }
    }

    $isKnowledgeRequest = $Request.Path -eq "/knowledge" -and $Request.Method -in @("GET", "POST", "DELETE")
    $isContextRequest = $Request.Path -eq "/settings/context" -and $Request.Method -in @("GET", "POST")
    if (-not $isKnowledgeRequest -and -not $isContextRequest -and
        ($Request.Method -ne "POST" -or $Request.Path -notin @("/ocr", "/extract"))) {
        return [pscustomobject]@{
            StatusCode = 404
            Reason = "Not Found"
            Body = [ordered]@{
                ok = $false
                error = "Not found."
            }
        }
    }

    $origin = [string]$Request.Headers["origin"]
    if ($origin -ne (Get-PortableOcrAllowedOrigin -Config $Config)) {
        return [pscustomobject]@{
            StatusCode = 403
            Reason = "Forbidden"
            Body = [ordered]@{
                ok = $false
                error = "Local tool requests are only accepted from the local chat page."
            }
        }
    }

    try {
        if ($isContextRequest) {
            if ([string]::IsNullOrWhiteSpace($ApiKey)) {
                return [pscustomobject]@{
                    StatusCode = 403; Reason = "Forbidden"
                    Body = [ordered]@{ ok = $false; error = "Window settings require local session protection." }
                }
            }
            $settings = Get-PortableConfig -ProjectRoot $ProjectRoot
            if ($Request.Method -eq "POST") {
                $payload = ConvertFrom-Json -InputObject $Request.Body -ErrorAction Stop
                $size = Get-PortableObjectPropertyValue -Object $payload -Name "ctxSize" -DefaultValue $null
                if (($size -isnot [int] -and $size -isnot [long]) -or $size -notin @(2048, 4096, 8192, 16384)) {
                    return [pscustomobject]@{
                        StatusCode = 400; Reason = "Bad Request"
                        Body = [ordered]@{ ok = $false; error = "Choose a supported context window." }
                    }
                }
                if ($settings.generation.ctxSize -ne $size) {
                    $settings.generation.ctxSize = [int]$size
                    $settings.generation.maxTokens = [Math]::Min([int]$settings.generation.maxTokens, [int]$size)
                    $settings.generation.promptReserveTokens = [Math]::Min([int]$settings.generation.promptReserveTokens, ([int]$size - 64))
                    Save-PortableConfig -ProjectRoot $ProjectRoot -Config $settings | Out-Null
                }
            }
            return [pscustomobject]@{
                StatusCode = 200; Reason = "OK"
                Body = [ordered]@{
                    ok = $true
                    ctxSize = [int]$settings.generation.ctxSize
                    requiresRestart = $settings.generation.ctxSize -ne $Config.generation.ctxSize
                }
            }
        }
        if ($isKnowledgeRequest) {
            if ([string]::IsNullOrWhiteSpace($ApiKey) -or -not $Config.knowledge.enabled -or
                -not (Test-PortableDocumentExtractionEnabled -Config $Config)) {
                return [pscustomobject]@{
                    StatusCode = 403
                    Reason = "Forbidden"
                    Body = [ordered]@{ ok = $false; error = "The knowledge library requires local session protection and document extraction." }
                }
            }
            $result = switch ($Request.Method) {
                "GET" {
                    Get-PortableKnowledgeLibrary -ProjectRoot $ProjectRoot -Config $Config
                }
                "POST" {
                    $payload = ConvertFrom-Json -InputObject $Request.Body
                    Add-PortableKnowledgeDocument -ProjectRoot $ProjectRoot -Config $Config -FileName ([string]$payload.fileName) -DataBase64 ([string]$payload.dataBase64)
                }
                "DELETE" {
                    $payload = ConvertFrom-Json -InputObject $Request.Body
                    Remove-PortableKnowledgeDocument -ProjectRoot $ProjectRoot -Config $Config -Path ([string]$payload.path)
                }
            }
            return [pscustomobject]@{ StatusCode = 200; Reason = "OK"; Body = $result }
        }

        $payload = $Request.Body | ConvertFrom-Json
        if ($Request.Path -eq "/extract") {
            $result = Invoke-PortableDocumentUpload `
                -ProjectRoot $ProjectRoot `
                -Config $Config `
                -FileName ([string]$payload.fileName) `
                -DataBase64 ([string]$payload.dataBase64)

            return [pscustomobject]@{
                StatusCode = 200
                Reason = "OK"
                Body = [ordered]@{
                    ok = $true
                    fileName = $result.FileName
                    extension = $result.Extension
                    text = $result.Text
                    length = $result.Length
                    originalLength = $result.OriginalLength
                    truncated = $result.Truncated
                    extractor = $result.Extractor
                    encoding = $result.Encoding
                    unitCount = $result.UnitCount
                    usedOcrFallback = $result.UsedOcrFallback
                }
            }
        }

        $result = Invoke-PortableOcrUpload `
            -ProjectRoot $ProjectRoot `
            -Config $Config `
            -FileName ([string]$payload.fileName) `
            -DataBase64 ([string]$payload.dataBase64)

        return [pscustomobject]@{
            StatusCode = 200
            Reason = "OK"
            Body = [ordered]@{
                ok = $true
                fileName = $result.FileName
                text = $result.Text
                length = $result.Length
            }
        }
    }
    catch {
        return [pscustomobject]@{
            StatusCode = 400
            Reason = "Bad Request"
            Body = [ordered]@{
                ok = $false
                error = $_.Exception.Message
            }
        }
    }
}
