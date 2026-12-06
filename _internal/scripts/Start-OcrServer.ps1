param(
    [string]$ProjectRoot = "",

    [string]$ApiKeyFile = ""
)

$ErrorActionPreference = "Stop"

try {
    [Console]::OutputEncoding = New-Object Text.UTF8Encoding($false)
}
catch {
}

function Write-OcrServerLog {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Message
    )

    Write-Host ("[{0}] {1}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $Message)
}

$listener = $null

try {
    $ScriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
    if ([string]::IsNullOrWhiteSpace($ProjectRoot)) {
        $ProjectRoot = Split-Path -Parent $ScriptRoot
    }

    $LibRoot = Join-Path $ScriptRoot "lib"
    . (Join-Path $LibRoot "Config.ps1")
    . (Join-Path $LibRoot "FileIntegrity.ps1")
    . (Join-Path $LibRoot "Knowledge.ps1")
    . (Join-Path $LibRoot "Ocr.ps1")
    . (Join-Path $LibRoot "DocumentExtraction.ps1")
    . (Join-Path $LibRoot "KnowledgeLibrary.ps1")
    . (Join-Path $LibRoot "OcrHttp.ps1")

    $config = Get-PortableConfig -ProjectRoot $ProjectRoot
    $ocrEnabled = [bool]$config.ocr.enabled -and [bool]$config.ocr.serviceEnabled
    $documentEnabled = Test-PortableDocumentExtractionEnabled -Config $config
    if (-not $ocrEnabled -and -not $documentEnabled) {
        Write-OcrServerLog "Local OCR and document extraction services are disabled in config.json."
        exit 0
    }

    $apiKey = ""
    if (-not [string]::IsNullOrWhiteSpace($ApiKeyFile)) {
        if (-not (Test-Path -LiteralPath $ApiKeyFile -PathType Leaf)) {
            throw "Local tool API key file was not found."
        }
        $apiKey = (Get-Content -Raw -LiteralPath $ApiKeyFile -Encoding ASCII).Trim()
        if ([string]::IsNullOrWhiteSpace($apiKey)) {
            throw "Local tool API key file is empty."
        }
    }

    $staleCount = Remove-PortableStaleDocumentTempDirectories -MinimumAgeHours 12
    if ($staleCount -gt 0) {
        Write-OcrServerLog "Removed $staleCount stale temporary document directorie(s)."
    }

    $hostName = Get-PortableOcrServiceHost -Config $config
    $port = Get-PortableOcrServicePort -Config $config
    $allowedOrigin = Get-PortableOcrAllowedOrigin -Config $config
    $address = [Net.IPAddress]::Parse($hostName)
    $listener = New-Object Net.Sockets.TcpListener($address, $port)
    $listener.Start()

    Write-OcrServerLog "Portable local document/OCR service listening on http://$hostName`:$port"

    while ($true) {
        $client = $listener.AcceptTcpClient()
        $stream = $null
        try {
            $client.ReceiveTimeout = 30000
            $client.SendTimeout = 30000
            $stream = $client.GetStream()

            $maxUploadBytes = [Math]::Max(
                (Get-PortableOcrMaxUploadBytes -Config $config),
                (Get-PortableDocumentMaxUploadBytes -Config $config)
            )
            $maxRequestBytes = $maxUploadBytes * 2 + 1048576
            $request = Read-PortableHttpRequest -Stream $stream -MaxBodyBytes $maxRequestBytes
            $response = Invoke-PortableOcrHttpRequest -Request $request -ProjectRoot $ProjectRoot -Config $config -ApiKey $apiKey
            Write-PortableHttpJsonResponse `
                -Stream $stream `
                -StatusCode ([int]$response.StatusCode) `
                -Reason ([string]$response.Reason) `
                -Body $response.Body `
                -AllowedOrigin $allowedOrigin

            Write-OcrServerLog "$($request.Method) $($request.Path) -> $($response.StatusCode)"
        }
        catch {
            if ($null -ne $stream) {
                try {
                    Write-PortableHttpJsonResponse `
                        -Stream $stream `
                        -StatusCode 500 `
                        -Reason "Internal Server Error" `
                        -Body ([ordered]@{
                            ok = $false
                            error = $_.Exception.Message
                        }) `
                        -AllowedOrigin $allowedOrigin
                }
                catch {
                }
            }
            Write-OcrServerLog "Request failed: $($_.Exception.Message)"
        }
        finally {
            if ($null -ne $client) {
                $client.Close()
            }
        }
    }
}
catch {
    Write-OcrServerLog "OCR service failed: $($_.Exception.Message)"
    exit 1
}
finally {
    if ($null -ne $listener) {
        $listener.Stop()
    }
}
