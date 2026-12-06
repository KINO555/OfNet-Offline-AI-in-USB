function Get-PortableKnowledgeLibrary {
    param([string]$ProjectRoot, [object]$Config)

    $path = Join-Path $ProjectRoot "knowledge\index\knowledge.json"
    $index = $null
    if (Test-Path -LiteralPath $path -PathType Leaf) {
        $index = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
    }
    $extensions = @(Get-PortableKnowledgeExtensions)
    return [ordered]@{
        ok = $true
        documents = @($index.documents | Where-Object { $null -ne $_ })
        errors = @($index.errors | Where-Object { $null -ne $_ })
        allowedExtensions = @(Get-PortableDocumentAllowedExtensions -Config $Config | Where-Object { $_ -in $extensions })
        maxUploadBytes = Get-PortableDocumentMaxUploadBytes -Config $Config
    }
}

function Get-PortableKnowledgeStorageRoot {
    param([string]$ProjectRoot, [switch]$Create)

    $root = [IO.Path]::GetFullPath($ProjectRoot)
    foreach ($part in @("knowledge", "raw")) {
        $root = Join-Path $root $part
        if ($Create -and -not (Test-Path -LiteralPath $root)) {
            New-Item -ItemType Directory -Path $root -ErrorAction Stop | Out-Null
        }
        $directory = Get-Item -LiteralPath $root -ErrorAction Stop
        if (-not $directory.PSIsContainer -or ($directory.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "The knowledge folder must be a regular directory inside the app folder."
        }
    }
    return $root
}

function Add-PortableKnowledgeDocument {
    param(
        [string]$ProjectRoot,
        [object]$Config,
        [string]$FileName,
        [string]$DataBase64
    )

    if ([string]::IsNullOrWhiteSpace($FileName) -or $FileName.IndexOfAny([IO.Path]::GetInvalidFileNameChars()) -ge 0) {
        throw "Choose a file with a valid Windows file name."
    }
    $baseName = [IO.Path]::GetFileNameWithoutExtension($FileName).Trim()
    $extension = [IO.Path]::GetExtension($FileName).ToLowerInvariant()
    if ($extension -notin (Get-PortableKnowledgeExtensions)) {
        throw "This document type is not supported in the knowledge library."
    }
    if ($baseName -match '^(README|(?:CON|PRN|AUX|NUL|COM[0-9\u00b9\u00b2\u00b3]|LPT[0-9\u00b9\u00b2\u00b3])(?:\.|$))') {
        $baseName = "Document $baseName"
    }

    $rawRoot = Get-PortableKnowledgeStorageRoot -ProjectRoot $ProjectRoot -Create
    # Keep room for a collision suffix on systems still using the Win32 path limit.
    $nameLimit = [Math]::Min(120, 245 - $rawRoot.Length - $extension.Length - 12)
    if ($nameLimit -lt 8) {
        throw "The app folder path is too long for uploads. Move the app to a shorter folder path."
    }
    if ($baseName.Length -gt $nameLimit) {
        if ([char]::IsHighSurrogate($baseName[$nameLimit - 1])) { $nameLimit-- }
        $baseName = $baseName.Substring(0, $nameLimit).TrimEnd('.', ' ')
    }
    if ([string]::IsNullOrWhiteSpace($baseName)) { $baseName = "Document" }

    # Validate readability and reuse the same extraction result in the persistent index.
    $extraction = Invoke-PortableDocumentUpload -ProjectRoot $ProjectRoot -Config $Config -FileName $FileName -DataBase64 $DataBase64 -ForKnowledge
    $hasher = [Security.Cryptography.SHA256]::Create()
    try {
        $fingerprint = ([BitConverter]::ToString($hasher.ComputeHash([byte[]]$extraction.SourceBytes))).Replace("-", "")
    }
    finally { $hasher.Dispose() }

    Invoke-WithPortableKnowledgeLock -ProjectRoot $ProjectRoot -Action {
        $suffix = ""
        for ($counter = 2; $true; $counter++) {
            $savedName = "$baseName$suffix$extension"
            $destination = Join-Path $rawRoot $savedName
            if (-not (Test-Path -LiteralPath $destination)) { break }

            $existing = Get-Item -LiteralPath $destination -Force
            if (-not $existing.PSIsContainer -and -not ($existing.Attributes -band [IO.FileAttributes]::ReparsePoint) -and
                $existing.Length -eq $extraction.SourceBytes.Length -and
                (Get-PortableFileSha256 -Path $destination) -eq $fingerprint) {
                Update-PortableKnowledgeIndexIfNeeded -ProjectRoot $ProjectRoot | Out-Null
                $response = Get-PortableKnowledgeLibrary -ProjectRoot $ProjectRoot -Config $Config
                $response.fileName = $savedName
                $response.duplicate = $true
                return $response
            }
            $suffix = " ($counter)"
        }

        $temporary = Join-Path $rawRoot ([IO.Path]::GetRandomFileName() + ".upload")
        $published = $false
        try {
            [IO.File]::WriteAllBytes($temporary, $extraction.SourceBytes)
            [IO.File]::Move($temporary, $destination)
            $published = $true
            $manifestEntry = Get-PortableKnowledgeSourceManifest -ProjectRoot $ProjectRoot -Files @((Get-Item -LiteralPath $destination))
            Set-PortableKnowledgeExtractionCache -ProjectRoot $ProjectRoot -SourceManifestEntry $manifestEntry -Text $extraction.Text
            Build-PortableKnowledgeIndexCore -ProjectRoot $ProjectRoot | Out-Null
            $response = Get-PortableKnowledgeLibrary -ProjectRoot $ProjectRoot -Config $Config
            if ($savedName -notin @($response.documents | ForEach-Object { $_.path })) {
                throw "The document could not be added to the search index."
            }
            $response.fileName = $savedName
            $response.duplicate = $false
            $response.usedOcrFallback = $extraction.UsedOcrFallback
            return $response
        }
        catch {
            if ($published) {
                Remove-Item -LiteralPath $destination -Force -ErrorAction Stop
                Build-PortableKnowledgeIndexCore -ProjectRoot $ProjectRoot | Out-Null
            }
            throw
        }
        finally {
            Remove-Item -LiteralPath $temporary -Force -ErrorAction SilentlyContinue
        }
    }
}

function Remove-PortableKnowledgeDocument {
    param([string]$ProjectRoot, [object]$Config, [string]$Path)

    $rawRoot = Get-PortableKnowledgeStorageRoot -ProjectRoot $ProjectRoot
    $prefix = $rawRoot.TrimEnd('\') + '\'
    $destination = [IO.Path]::GetFullPath((Join-Path $rawRoot $Path))
    if ([IO.Path]::IsPathRooted($Path) -or -not $destination.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase) -or
        $destination.Substring($prefix.Length) -cne $Path.Replace('/', '\')) {
        throw "Choose a document inside the knowledge folder."
    }
    if ([IO.Path]::GetExtension($destination).ToLowerInvariant() -notin (Get-PortableKnowledgeExtensions) -or
        (Split-Path -Leaf $destination) -like "README*") {
        throw "This file cannot be removed through the knowledge library."
    }

    Invoke-WithPortableKnowledgeLock -ProjectRoot $ProjectRoot -Action {
        $entry = Get-Item -LiteralPath $destination -Force -ErrorAction Stop
        if ($entry.PSIsContainer) { throw "Choose a document, not a folder." }
        $current = $entry
        while ($null -ne $current -and $current.FullName -ne $rawRoot) {
            if ($current.Attributes -band [IO.FileAttributes]::ReparsePoint) {
                throw "Linked files cannot be removed through the knowledge library."
            }
            $current = Get-Item -LiteralPath (Split-Path -Parent $current.FullName) -Force -ErrorAction Stop
        }

        $temporary = Join-Path (Split-Path -Parent $destination) ([IO.Path]::GetRandomFileName() + ".removed")
        [IO.File]::Move($destination, $temporary)
        try {
            Build-PortableKnowledgeIndexCore -ProjectRoot $ProjectRoot | Out-Null
            $response = Get-PortableKnowledgeLibrary -ProjectRoot $ProjectRoot -Config $Config
            Remove-Item -LiteralPath $temporary -Force -ErrorAction Stop
            return $response
        }
        catch {
            [IO.File]::Move($temporary, $destination)
            Build-PortableKnowledgeIndexCore -ProjectRoot $ProjectRoot | Out-Null
            throw
        }
    }
}
