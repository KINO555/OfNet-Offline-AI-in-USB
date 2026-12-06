function ConvertTo-PortableOllamaModelFileName {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ModelName
    )

    $name = $ModelName.Trim()
    if ([string]::IsNullOrWhiteSpace($name)) {
        throw "Ollama model name is empty."
    }

    $name = $name -replace "[:/\\]", "-"
    $name = $name -replace "[^A-Za-z0-9._-]", "-"
    $name = $name -replace "-+", "-"
    $name = $name.Trim("-")

    if (-not $name.EndsWith(".gguf", [StringComparison]::OrdinalIgnoreCase)) {
        $name = "$name.gguf"
    }

    return $name
}

function Get-OllamaBlobPathFromModelfile {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ModelfileText
    )

    $lines = $ModelfileText -split "\r?\n"
    foreach ($line in $lines) {
        $trimmed = $line.Trim()
        if ($trimmed -notmatch "^FROM\s+(.+)$") {
            continue
        }

        $fromValue = $Matches[1].Trim()
        $fromValue = $fromValue.Trim('"')

        if ($fromValue -match "\\.ollama\\models\\blobs\\sha256-" -or $fromValue -match "/\.ollama/models/blobs/sha256-") {
            return $fromValue
        }
    }

    throw "Could not find a local Ollama blob path in Modelfile output."
}

function Get-PortableOllamaCommand {
    $command = Get-Command "ollama.exe" -ErrorAction SilentlyContinue
    if ($null -eq $command) {
        $command = Get-Command "ollama" -ErrorAction SilentlyContinue
    }

    if ($null -eq $command) {
        throw "Ollama command not found. Install Ollama first, or place a GGUF model directly into models\."
    }

    return $command.Source
}

function Invoke-OllamaCli {
    param(
        [Parameter(Mandatory = $true)]
        [string]$OllamaExe,

        [Parameter(Mandatory = $true)]
        [string[]]$Arguments
    )

    $output = & $OllamaExe @Arguments 2>&1
    $exitCode = $LASTEXITCODE
    if ($exitCode -ne 0) {
        throw "ollama $($Arguments -join ' ') failed with exit code $exitCode.`n$output"
    }

    return ($output -join [Environment]::NewLine)
}

function Copy-OllamaModelBlobToPortableModels {
    param(
        [Parameter(Mandatory = $true)]
        [string]$BlobPath,

        [Parameter(Mandatory = $true)]
        [string]$ModelsDir,

        [Parameter(Mandatory = $true)]
        [string]$FileName
    )

    if (-not (Test-Path -LiteralPath $BlobPath -PathType Leaf)) {
        throw "Ollama blob file not found: $BlobPath"
    }

    New-Item -ItemType Directory -Force -Path $ModelsDir | Out-Null
    $destination = Join-Path $ModelsDir $FileName
    Copy-Item -LiteralPath $BlobPath -Destination $destination -Force

    $sourceItem = Get-Item -LiteralPath $BlobPath
    $destItem = Get-Item -LiteralPath $destination
    if ($sourceItem.Length -ne $destItem.Length) {
        throw "Copied model size mismatch. Source: $($sourceItem.Length), destination: $($destItem.Length)."
    }

    return $destItem.FullName
}

