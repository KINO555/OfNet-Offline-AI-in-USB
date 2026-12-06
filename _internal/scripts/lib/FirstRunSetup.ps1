function Get-PortableFirstRunCatalog {
    param([Parameter(Mandatory = $true)][string]$Path)

    $catalog = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
    foreach ($entry in $catalog) {
        $fileName = [string]$entry.file
        if ($fileName -notmatch '^[a-zA-Z0-9._-]+\.gguf$' -or
            $entry.downloadUrl -notmatch '^https://huggingface\.co/[^/]+/[^/]+/resolve/[a-f0-9]{40}/[^/]+\.gguf$' -or
            $entry.sha256 -notmatch '^[a-f0-9]{64}$' -or
            [int64]$entry.sizeBytes -le 0 -or
            [IO.Path]::GetFileName(([Uri]$entry.downloadUrl).AbsolutePath) -cne $fileName) {
            throw "Invalid setup catalog entry: $($entry.id)"
        }
        $entry
    }
}

function Get-PortableSetupPartialPath {
    param([string]$Destination, [string]$Sha256)
    Join-Path (Split-Path -Parent $Destination) (".model-" + $Sha256.Substring(0, 16).ToLowerInvariant() + ".part")
}

function Get-PortableSetupAttemptPath {
    param([Parameter(Mandatory = $true)][ValidatePattern('^[a-f0-9]{32}$')][string]$AttemptId)
    Join-Path ([IO.Path]::GetTempPath()) "OfnetSetup\$AttemptId"
}

function Write-PortableSetupSnapshot {
    param([string]$Path, [string]$Stage, [int]$Percent = -1, [string]$Detail = "")
    $json = @{ stage = $Stage; percent = $Percent; detail = $Detail } | ConvertTo-Json -Compress
    Set-PortableAtomicTextFile -Path $Path -Value $json
}

function Read-PortableSetupSnapshot {
    param([string]$Path)
    $reader = $stream = $null
    try {
        $share = [IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete
        $stream = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, $share)
        $reader = [IO.StreamReader]::new($stream, [Text.Encoding]::UTF8, $true)
        $reader.ReadToEnd() | ConvertFrom-Json
    }
    catch { return $null }
    finally {
        if ($null -ne $reader) { $reader.Dispose() }
        elseif ($null -ne $stream) { $stream.Dispose() }
    }
}

function Send-PortableSetupHttpRequest {
    param([Uri]$Uri, [long]$Offset, [scriptblock]$StopRequested)
    $request = [Net.HttpWebRequest]::Create($Uri)
    $request.AllowAutoRedirect = $false
    $request.ReadWriteTimeout = 60000
    $request.UserAgent = "Ofnet Setup"
    $request.Headers["Cache-Control"] = "no-cache"
    if ($Offset -gt 0) { $request.AddRange($Offset) }
    try {
        $pending = $request.BeginGetResponse($null, $null)
        $clock = [Diagnostics.Stopwatch]::StartNew()
        while (!$pending.AsyncWaitHandle.WaitOne(250)) {
            if ($StopRequested -and (& $StopRequested)) {
                $request.Abort()
                throw [OperationCanceledException]::new()
            }
            if ($clock.Elapsed.TotalSeconds -ge 60) {
                $request.Abort()
                throw [Net.WebException]::new("Timed out waiting for the remote server.", [Net.WebExceptionStatus]::Timeout)
            }
        }
        $request.EndGetResponse($pending)
    }
    catch {
        $errorCause = Get-PortableSetupRootException -Exception $_.Exception
        if ($errorCause -is [Net.WebException] -and $null -ne $errorCause.Response) {
            if ([int]$errorCause.Response.StatusCode -in 301, 302, 303, 307, 308) {
                return $errorCause.Response
            }
            $errorCause.Response.Dispose()
        }
        throw
    }
}

function Open-PortableSetupAssetResponse {
    param([Parameter(Mandatory = $true)][Uri]$Uri, [long]$Offset, [scriptblock]$StopRequested)
    for ($hop = 0; $hop -lt 10; $hop++) {
        if (-not $Uri.IsAbsoluteUri -or $Uri.Scheme -ne "https" -or $Uri.UserInfo) {
            throw "The download redirected to an invalid or non-HTTPS address."
        }
        $response = Send-PortableSetupHttpRequest -Uri $Uri -Offset $Offset -StopRequested $StopRequested
        $status = [int]$response.StatusCode
        if ($status -in 200, 206) { return $response }
        try {
            $destination = [string]$response.Headers["Location"]
            if ($status -notin 301, 302, 303, 307, 308 -or [string]::IsNullOrWhiteSpace($destination)) {
                throw "Model download returned HTTP $status without a usable redirect."
            }
            $Uri = [Uri]::new($Uri, $destination)
        }
        finally { $response.Dispose() }
    }
    throw "The model download redirected too many times."
}

function Get-PortableSetupRootException {
    param([Exception]$Exception)

    # PowerShell wraps .NET method failures in MethodInvocationException.
    while ($Exception -is [Management.Automation.MethodInvocationException] -and $Exception.InnerException) {
        $Exception = $Exception.InnerException
    }
    return $Exception
}

function Test-PortableSetupContentRange {
    param([string]$ContentRange, [long]$Offset, [long]$ExpectedBytes)
    if ($ContentRange -notmatch '^bytes (\d+)-(\d+)/(\d+)$') { return $false }
    ([long]$Matches[1] -eq $Offset) -and
        ([long]$Matches[2] -ge $Offset) -and
        ([long]$Matches[2] -lt $ExpectedBytes) -and
        ([long]$Matches[3] -eq $ExpectedBytes)
}

function Get-PortableFirstRunRecommendation {
    param(
        [Parameter(Mandatory = $true)][object[]]$Catalog,
        [double]$MemoryGiB
    )

    $id = if ($MemoryGiB -ge 14) { "qwen3.5-4b" } elseif ($MemoryGiB -ge 7) { "qwen3.5-2b" } else { "qwen2.5-1.5b" }
    return $Catalog | Where-Object id -eq $id | Select-Object -First 1
}

function Save-PortableFirstRunSelection {
    param(
        [Parameter(Mandatory = $true)][string]$ProjectRoot,
        [Parameter(Mandatory = $true)][string]$FileName,
        [AllowNull()][object]$CatalogEntry
    )

    $config = Get-PortableConfig -ProjectRoot $ProjectRoot
    if ($null -ne $CatalogEntry) {
        $Mirror = $CatalogEntry.downloadUrl -replace '^https://huggingface\.co/', 'https://hf-mirror.com/'
        $option = [pscustomobject]@{
            id = [string]$CatalogEntry.id
            name = "$($CatalogEntry.name) Q4_K_M"
            file = $FileName
            downloadUrl = [string]$CatalogEntry.downloadUrl
            downloadUrlChina = $Mirror
            sha256 = [string]$CatalogEntry.sha256
            generation = $CatalogEntry.generation
        }
        $options = @(Get-PortableModelOptions -Config $config | Where-Object {
            $_.id -ne $option.id -and $_.file -ne $FileName
        })
        $config.model | Add-Member -MemberType NoteProperty -Name "options" -Value @($options + $option) -Force
    }
    else {
        $option = Find-PortableModelOption -Config $config -Selection $FileName
    }
    if ([string]$config.model.file -ne $FileName -and $null -ne $option.generation) {
        foreach ($field in "temperature", "topP", "maxTokens", "ctxSize") {
            Set-PortableConfigNumericProperty -Target $config.generation -Source $option.generation -Name $field
        }
    }
    $config.model.file = $FileName
    Save-PortableConfig -ProjectRoot $ProjectRoot -Config $config | Out-Null
}
