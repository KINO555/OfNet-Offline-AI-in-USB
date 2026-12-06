function Get-PortableSessionProjectId {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot
    )

    $fullPath = [IO.Path]::GetFullPath($ProjectRoot).ToLowerInvariant()
    $fingerprintCommand = Get-Command Get-PortableTextFingerprint -ErrorAction SilentlyContinue
    if ($null -ne $fingerprintCommand) {
        return (Get-PortableTextFingerprint -Text $fullPath).Substring(0, 16)
    }

    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $hash = $sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($fullPath))
        return (([BitConverter]::ToString($hash) -replace "-", "").ToLowerInvariant()).Substring(0, 16)
    }
    finally {
        $sha.Dispose()
    }
}

function Get-PortableSessionApiKeyPath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot
    )

    $sessionRoot = Join-Path ([IO.Path]::GetTempPath()) "PortableOfflineAI"
    $projectId = Get-PortableSessionProjectId -ProjectRoot $ProjectRoot
    return Join-Path $sessionRoot ("$projectId.api-key")
}

function New-PortableSessionApiKey {
    $bytes = New-Object byte[] 32
    $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
    try {
        $rng.GetBytes($bytes)
    }
    finally {
        $rng.Dispose()
    }

    return ([BitConverter]::ToString($bytes) -replace "-", "").ToLowerInvariant()
}

function New-PortableSessionSecurityContext {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot,

        [bool]$Enabled = $true
    )

    $sessionId = [Guid]::NewGuid().ToString("N")
    if (-not $Enabled) {
        return [pscustomobject]@{
            Enabled = $false
            ApiKey = ""
            ApiKeyFile = ""
            SessionId = $sessionId
        }
    }

    $apiKey = New-PortableSessionApiKey
    $apiKeyFile = Get-PortableSessionApiKeyPath -ProjectRoot $ProjectRoot
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $apiKeyFile) | Out-Null

    $atomicWriter = Get-Command Set-PortableAtomicTextFile -ErrorAction SilentlyContinue
    if ($null -ne $atomicWriter) {
        Set-PortableAtomicTextFile -Path $apiKeyFile -Value ($apiKey + "`r`n")
    }
    else {
        [IO.File]::WriteAllText($apiKeyFile, ($apiKey + "`r`n"), [Text.Encoding]::ASCII)
    }

    return [pscustomobject]@{
        Enabled = $true
        ApiKey = $apiKey
        ApiKeyFile = $apiKeyFile
        SessionId = $sessionId
    }
}

function Clear-PortableSessionSecurityContext {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot
    )

    $apiKeyFile = Get-PortableSessionApiKeyPath -ProjectRoot $ProjectRoot
    Remove-Item -LiteralPath $apiKeyFile -Force -ErrorAction SilentlyContinue
}
