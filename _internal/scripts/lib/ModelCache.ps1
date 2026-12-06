function Resolve-PortableModelSource {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot,

        [Parameter(Mandatory = $true)]
        [object]$Config
    )

    $modelsDir = Join-Path $ProjectRoot "models"
    $configuredFile = ([string]$Config.model.file).Trim()

    if (-not [string]::IsNullOrWhiteSpace($configuredFile)) {
        if ([IO.Path]::IsPathRooted($configuredFile)) {
            $modelPath = $configuredFile
        }
        else {
            $modelPath = Join-Path $modelsDir $configuredFile
        }

        if (-not (Test-Path -LiteralPath $modelPath)) {
            throw "Model file not found: $modelPath`nCheck model.file in config.json or put a GGUF model into models\."
        }

        return $modelPath
    }

    if (-not [bool]$Config.model.allowAutoDetect) {
        throw "model.file is empty and model.allowAutoDetect is false."
    }

    if (-not (Test-Path -LiteralPath $modelsDir)) {
        throw "Models directory not found: $modelsDir"
    }

    $model = Get-ChildItem -LiteralPath $modelsDir -Filter "*.gguf" -File |
        Sort-Object Name |
        Select-Object -First 1

    if ($null -eq $model) {
        throw "No GGUF model was found in models directory: $modelsDir"
    }

    return $model.FullName
}

function Get-PortableModelCacheRoot {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot,

        [Parameter(Mandatory = $true)]
        [object]$Config
    )

    $cacheRoot = Expand-PortableEnvironmentPath -Path ([string]$Config.model.cacheRoot)
    if ([IO.Path]::IsPathRooted($cacheRoot)) {
        return $cacheRoot
    }

    return Join-Path $ProjectRoot $cacheRoot
}

function Ensure-PortableModelCached {
    param(
        [Parameter(Mandatory = $true)]
        [string]$SourcePath,

        [Parameter(Mandatory = $true)]
        [string]$CacheRoot,

        [scriptblock]$OnProgress,

        [scriptblock]$StopRequested
    )

    if (-not (Test-Path -LiteralPath $SourcePath)) {
        throw "Model source file not found: $SourcePath"
    }

    New-Item -ItemType Directory -Force -Path $CacheRoot | Out-Null

    $sourceItem = Get-Item -LiteralPath $SourcePath
    $cachedPath = Join-Path $CacheRoot $sourceItem.Name
    $metadataPath = "$cachedPath.portable-cache.json"
    $sourceFingerprint = Get-PortableFileQuickFingerprint -Path $sourceItem.FullName
    $hadCachedFile = Test-Path -LiteralPath $cachedPath -PathType Leaf

    if ($hadCachedFile) {
        $cachedItem = Get-Item -LiteralPath $cachedPath
        if ($cachedItem.Length -eq $sourceItem.Length) {
            $cachedFingerprint = Get-PortableFileQuickFingerprint -Path $cachedItem.FullName
            if ($cachedFingerprint -eq $sourceFingerprint) {
                $metadata = [ordered]@{
                    version = 1
                    sourceName = $sourceItem.Name
                    sizeBytes = [int64]$sourceItem.Length
                    fingerprint = $sourceFingerprint
                    verifiedAt = (Get-Date).ToUniversalTime().ToString("o")
                } | ConvertTo-Json -Depth 4
                if (-not (Test-Path -LiteralPath $metadataPath -PathType Leaf)) {
                    Set-PortableAtomicTextFile -Path $metadataPath -Value $metadata
                }

                return [pscustomobject]@{
                    Action = "Skipped"
                    SourcePath = $sourceItem.FullName
                    CachedPath = $cachedItem.FullName
                    SizeBytes = $sourceItem.Length
                    Fingerprint = $sourceFingerprint
                }
            }
        }
    }

    $requiredBytes = [int64]$sourceItem.Length + 67108864
    $availableBytes = Get-PortableAvailableFreeSpace -Path $CacheRoot
    if ($null -ne $availableBytes -and $availableBytes -lt $requiredBytes) {
        $requiredGb = [Math]::Ceiling(($requiredBytes / 1GB) * 10) / 10
        $availableGb = [Math]::Floor(($availableBytes / 1GB) * 10) / 10
        throw "Not enough free space for the local model cache. Required: about $requiredGb GB; available: $availableGb GB in $CacheRoot."
    }

    $temporaryPath = Join-Path $CacheRoot ($sourceItem.Name + ".partial-$PID-" + [Guid]::NewGuid().ToString("N"))
    try {
        if ($null -eq $OnProgress -and $null -eq $StopRequested) {
            [IO.File]::Copy($sourceItem.FullName, $temporaryPath, $false)
        }
        else {
            $buffer = New-Object byte[] (4MB)
            $sourceStream = $null
            $targetStream = $null
            try {
                $sourceStream = [IO.File]::OpenRead($sourceItem.FullName)
                $targetStream = [IO.File]::Open($temporaryPath, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
                $reported = -1
                while (($read = $sourceStream.Read($buffer, 0, $buffer.Length)) -gt 0) {
                    if ($null -ne $StopRequested -and (& $StopRequested)) {
                        throw [OperationCanceledException]::new("Model copy cancelled.")
                    }
                    $targetStream.Write($buffer, 0, $read)
                    $percentage = [int][Math]::Floor(100.0 * $targetStream.Position / $sourceItem.Length)
                    if ($null -ne $OnProgress -and $reported -ne $percentage) {
                        & $OnProgress $percentage | Out-Null
                        $reported = $percentage
                    }
                }
            }
            finally {
                if ($null -ne $targetStream) { $targetStream.Dispose() }
                if ($null -ne $sourceStream) { $sourceStream.Dispose() }
            }
        }
        $temporaryItem = Get-Item -LiteralPath $temporaryPath
        if ($temporaryItem.Length -ne $sourceItem.Length) {
            throw "Cached model size mismatch. Source: $($sourceItem.Length) bytes, temporary cache: $($temporaryItem.Length) bytes."
        }

        $temporaryFingerprint = Get-PortableFileQuickFingerprint -Path $temporaryPath
        if ($temporaryFingerprint -ne $sourceFingerprint) {
            throw "Cached model fingerprint mismatch. The copy may be incomplete or corrupted."
        }

        Publish-PortableFileAtomically -TemporaryPath $temporaryPath -DestinationPath $cachedPath
        $newCachedItem = Get-Item -LiteralPath $cachedPath
        $metadata = [ordered]@{
            version = 1
            sourceName = $sourceItem.Name
            sizeBytes = [int64]$sourceItem.Length
            fingerprint = $sourceFingerprint
            verifiedAt = (Get-Date).ToUniversalTime().ToString("o")
        } | ConvertTo-Json -Depth 4
        Set-PortableAtomicTextFile -Path $metadataPath -Value $metadata

        return [pscustomobject]@{
            Action = $(if ($hadCachedFile) { "Updated" } else { "Copied" })
            SourcePath = $sourceItem.FullName
            CachedPath = $newCachedItem.FullName
            SizeBytes = $sourceItem.Length
            Fingerprint = $sourceFingerprint
        }
    }
    finally {
        Remove-Item -LiteralPath $temporaryPath -Force -ErrorAction SilentlyContinue
    }
}
