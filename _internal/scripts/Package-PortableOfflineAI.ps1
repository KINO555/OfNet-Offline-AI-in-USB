param(
    [ValidateSet("source", "setup", "portable")]
    [string]$Mode = "source",

    [string]$Version = "",

    [string]$ModelFile = ""
)

$ErrorActionPreference = "Stop"

try {
    [Console]::OutputEncoding = New-Object Text.UTF8Encoding($false)
}
catch {
}

function Test-PackageRelativePathExcluded {
    param(
        [Parameter(Mandatory = $true)]
        [string]$RelativePath,

        [Parameter(Mandatory = $true)]
        [string]$Mode
    )

    $path = ($RelativePath -replace "\\", "/")
    if ($Mode -ne "source" -and $path -notlike "_internal/*") {
        return $path -ne "Ofnet.exe"
    }
    $innerPath = $path
    if ($innerPath -like "_internal/*") {
        $innerPath = $innerPath.Substring("_internal/".Length)
    }

    $fileName = [IO.Path]::GetFileName($innerPath)

    if ($path -like ".git/*" -or $path -like "_internal/.git/*") { return $true }
    if ($path -like ".agents/*" -or $path -like ".codex/*" -or $path -like ".aws/*") { return $true }
    if ($innerPath -like "dist/*") { return $true }
    if ($innerPath -like "diagnostics/*") { return $true }
    if ($innerPath -like "docs/superpowers/*") { return $true }
    if ($Mode -ne "source" -and $innerPath -like "tests/*") { return $true }
    if ($innerPath -like "downloads/*") { return $true }
    if ($innerPath -like "logs/*" -and $fileName -ne ".gitkeep") { return $true }
    if ($innerPath -like "chats/*" -and $fileName -ne ".gitkeep" -and $fileName -ne "README.md") { return $true }
    if ($innerPath -like "ocr/input/*" -and $fileName -ne "README-put-images-or-scanned-pdfs-here.txt") { return $true }
    if ($innerPath -like "ocr/text/*" -and $fileName -ne ".gitkeep") { return $true }
    if ($innerPath -like "knowledge/raw/*" -and $fileName -ne "README-put-documents-here.txt") { return $true }
    if ($innerPath -like "knowledge/text/*" -and $fileName -ne ".gitkeep") { return $true }
    if ($innerPath -like "knowledge/index/*" -and $fileName -ne ".gitkeep") { return $true }
    if ($innerPath -like "web/knowledge/*.json") { return $true }
    if ($innerPath -like "*.part" -or $innerPath -like "*.partial-*") { return $true }
    if ($path -eq "Ofnet.exe") { return $Mode -eq "source" }
    if ($path -eq "AI USB.exe" -or $path -eq "debug.log") { return $true }
    if ($Mode -eq "setup" -and $innerPath -like "models/*" -and
        ($fileName -like "*.gguf" -or $fileName -like "*.portable-gguf.json")) { return $true }
    if ($Mode -eq "portable" -and $ModelFile -and $innerPath -like "models/*" -and
        ($fileName -like "*.gguf" -or $fileName -like "*.portable-gguf.json")) {
        if ($innerPath -notin @("models/$ModelFile", "models/$ModelFile.portable-gguf.json")) { return $true }
    }

    if ($fileName -like "*.zip" -or $fileName -like "*.exe" -or $fileName -like "*.traineddata") {
        if ($innerPath -notlike "runtime/*" -and $innerPath -notlike "tools/*") {
            return $true
        }
    }

    if ($Mode -eq "source") {
        if ($innerPath -like "models/*.gguf") { return $true }
        if ($innerPath -like "models/*.portable-gguf.json") { return $true }
        if ($innerPath -like "runtime/llama.cpp/win-*/*" -and $fileName -ne ".gitkeep") { return $true }
        if ($innerPath -like "tools/poppler/*" -and $fileName -ne "README.md" -and $fileName -ne ".gitkeep") { return $true }
        if ($innerPath -like "tools/tesseract/*") {
            if ($fileName -eq "README.md") { return $false }
            if ($innerPath -eq "tools/tesseract/tessdata/.gitkeep") { return $false }
            return $true
        }
    }

    return $false
}

function Copy-PackageFileTree {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot,

        [Parameter(Mandatory = $true)]
        [string]$StageRoot,

        [Parameter(Mandatory = $true)]
        [string]$Mode
    )

    $files = Get-ChildItem -LiteralPath $ProjectRoot -Recurse -Force -File
    foreach ($file in $files) {
        $relative = $file.FullName.Substring($ProjectRoot.Length).TrimStart("\", "/")
        if (Test-PackageRelativePathExcluded -RelativePath $relative -Mode $Mode) {
            continue
        }

        $innerPath = ($relative -replace "\\", "/")
        if ($innerPath -like "_internal/*") {
            $innerPath = $innerPath.Substring("_internal/".Length)
        }
        if ($Mode -eq "portable" -and $innerPath -like "models/*.gguf") {
            $integrityCommand = Get-Command Test-PortableGgufIntegrity -ErrorAction SilentlyContinue
            if ($null -ne $integrityCommand) {
                $integrity = Test-PortableGgufIntegrityCached -Path $file.FullName
                if ($integrity.Status -eq "Fail") {
                    Write-Host "Skipping invalid GGUF model in portable package:" -ForegroundColor Yellow
                    Write-Host $file.FullName
                    Write-Host $integrity.Detail
                    continue
                }
            }
        }
        if ($Mode -eq "portable" -and $innerPath -like "models/*.portable-gguf.json") {
            $modelPath = $file.FullName.Substring(0, $file.FullName.Length - ".portable-gguf.json".Length)
            if (-not (Test-Path -LiteralPath $modelPath -PathType Leaf)) {
                continue
            }
            $integrity = Test-PortableGgufIntegrityCached -Path $modelPath
            if ($integrity.Status -eq "Fail") {
                continue
            }
        }

        $destination = Join-Path $StageRoot $relative
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $destination) | Out-Null
        Copy-Item -LiteralPath $file.FullName -Destination $destination -Force
    }
}

function Write-EmptyPackagedKnowledgeIndexes {
    param(
        [Parameter(Mandatory = $true)]
        [string]$StageRoot,

        [string]$InternalPrefix = ""
    )

    $emptyIndex = [ordered]@{
        version = 3
        createdAt = (Get-Date -Format "s")
        chunkChars = 0
        overlapChars = 0
        sourceFiles = @()
        documents = @()
        chunks = @()
        invertedIndex = [ordered]@{}
        errors = @()
    } | ConvertTo-Json -Depth 6

    foreach ($relativePath in @("knowledge\index\knowledge.json", "web\knowledge\index.json")) {
        if (-not [string]::IsNullOrWhiteSpace($InternalPrefix)) {
            $relativePath = Join-Path $InternalPrefix $relativePath
        }
        $path = Join-Path $StageRoot $relativePath
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $path) | Out-Null
        Set-Content -LiteralPath $path -Value $emptyIndex -Encoding UTF8
    }
}

function Clear-PackagedSessionSecrets {
    param(
        [Parameter(Mandatory = $true)] [string]$StageRoot,
        [string]$InternalPrefix = ""
    )

    foreach ($webFile in @("web\runtime-config.js", "web\index.html")) {
        $relativePath = $webFile
        if (-not [string]::IsNullOrWhiteSpace($InternalPrefix)) {
            $relativePath = Join-Path $InternalPrefix $relativePath
        }
        $path = Join-Path $StageRoot $relativePath
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
            continue
        }

        $content = [IO.File]::ReadAllText($path, [Text.Encoding]::UTF8)
        $content = [regex]::Replace($content, '"apiKey":"[^"]*"', '"apiKey":""')
        $content = [regex]::Replace($content, '"securityEnabled":true', '"securityEnabled":false')
        $content = [regex]::Replace($content, '"hardware":\{[^\{\}]*\}', '"hardware":null')
        $content = [regex]::Replace($content, ',"estimatedMemoryGB":[0-9.]+', '')
        $content = [regex]::Replace($content, ',"fitStatus":"[^"]*"', '')
        $content = [regex]::Replace($content, ',"fitLabel":"[^"]*"', '')
        Set-PortableAtomicTextFile -Path $path -Value $content
    }
}

function Compress-PortablePackage {
    param(
        [Parameter(Mandatory = $true)]
        [string]$StageRoot,

        [Parameter(Mandatory = $true)]
        [string]$ZipPath,

        [Parameter(Mandatory = $true)]
        [string]$Mode
    )

    Add-Type -AssemblyName System.IO.Compression -ErrorAction SilentlyContinue
    Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
    $archiveRoot = if ($Mode -eq "source") { Split-Path -Parent $StageRoot } else { $StageRoot }
    $archive = [IO.Compression.ZipFile]::Open($ZipPath, [IO.Compression.ZipArchiveMode]::Create)
    try {
        $files = @(Get-ChildItem -LiteralPath $StageRoot -Recurse -File)
        $index = 0
        foreach ($file in $files) {
            $index++
            $relative = $file.FullName.Substring($archiveRoot.Length).TrimStart("\", "/").Replace("\", "/")
            $extension = $file.Extension.ToLowerInvariant()
            $compression = [IO.Compression.CompressionLevel]::Optimal
            if ($Mode -eq "portable" -and $extension -in @(".gguf", ".zip", ".traineddata")) {
                $compression = [IO.Compression.CompressionLevel]::NoCompression
            }

            Write-Progress -Activity "Creating PortableOfflineAI package" -Status $relative -PercentComplete (($index / [Math]::Max(1, $files.Count)) * 100)
            [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $file.FullName, $relative, $compression) | Out-Null
        }
    }
    finally {
        Write-Progress -Activity "Creating PortableOfflineAI package" -Completed
        $archive.Dispose()
    }
}

function Get-PackageIncludedSizeBytes {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot,

        [Parameter(Mandatory = $true)]
        [string]$Mode
    )

    $total = 0L
    Get-ChildItem -LiteralPath $ProjectRoot -Recurse -Force -File | ForEach-Object {
        $relative = $_.FullName.Substring($ProjectRoot.Length).TrimStart("\", "/")
        if (-not (Test-PackageRelativePathExcluded -RelativePath $relative -Mode $Mode)) {
            $total += [int64]$_.Length
        }
    }
    return $total
}

function Write-PackageIntegrityManifest {
    param(
        [Parameter(Mandatory = $true)]
        [string]$StageRoot,

        [Parameter(Mandatory = $true)]
        [string]$Version,

        [Parameter(Mandatory = $true)]
        [string]$Mode,

        [string]$InternalPrefix = ""
    )

    $entries = New-Object Collections.Generic.List[object]
    $sumLines = New-Object Collections.Generic.List[string]
    foreach ($file in @(Get-ChildItem -LiteralPath $StageRoot -Recurse -File | Sort-Object FullName)) {
        $relative = $file.FullName.Substring($StageRoot.Length).TrimStart("\", "/").Replace("\", "/")
        $hash = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
        $entries.Add([pscustomobject][ordered]@{
            path = $relative
            sizeBytes = [int64]$file.Length
            sha256 = $hash
        })
        $sumLines.Add("$hash  $relative")
    }

    $manifestDirectory = $StageRoot
    if (-not [string]::IsNullOrWhiteSpace($InternalPrefix)) {
        $manifestDirectory = Join-Path $StageRoot $InternalPrefix
    }
    New-Item -ItemType Directory -Force -Path $manifestDirectory | Out-Null
    $manifest = [ordered]@{
        schemaVersion = 1
        packageVersion = $Version
        mode = $Mode
        createdAtUtc = (Get-Date).ToUniversalTime().ToString("o")
        files = $entries.ToArray()
    } | ConvertTo-Json -Depth 8
    Set-Content -LiteralPath (Join-Path $manifestDirectory "package-manifest.json") -Value $manifest -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $manifestDirectory "SHA256SUMS.txt") -Value $sumLines.ToArray() -Encoding ASCII
}

$stageContainer = $null
$partialZip = $null
function Remove-PortablePackageStage {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -LiteralPath $Path -PathType Container)) { return }
    $tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd("\", "/")
    $resolved = (Resolve-Path -LiteralPath $Path).ProviderPath
    if ((Split-Path -Parent $resolved) -ne $tempRoot -or (Split-Path -Leaf $resolved) -notmatch '^portable-ai-package-[a-f0-9]{32}$') {
        throw "Unexpected package staging path."
    }
    Remove-Item -LiteralPath $resolved -Recurse -Force
}

try {
    $ScriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
    $InternalRoot = Split-Path -Parent $ScriptRoot
    $LibRoot = Join-Path $ScriptRoot "lib"
    . (Join-Path $LibRoot "FileIntegrity.ps1")
    . (Join-Path $LibRoot "Gguf.ps1")

    $ProjectRoot = $InternalRoot
    $internalPrefix = ""
    if ((Split-Path -Leaf $InternalRoot) -eq "_internal") {
        $ProjectRoot = Split-Path -Parent $InternalRoot
        $internalPrefix = "_internal"
    }

    if ([string]::IsNullOrWhiteSpace($Version)) {
        $versionPath = Join-Path $InternalRoot "VERSION"
        $Version = $(if (Test-Path -LiteralPath $versionPath -PathType Leaf) { (Get-Content -Raw -LiteralPath $versionPath).Trim() } else { "v0.4.0" })
    }
    if ($Version -notmatch '^v?\d+\.\d+\.\d+(?:-[A-Za-z0-9.-]+)?$') { throw "Invalid release version." }
    if ($ModelFile) {
        if ($Mode -ne "portable" -or [IO.Path]::GetFileName($ModelFile) -ne $ModelFile -or $ModelFile -notlike "*.gguf") {
            throw "ModelFile must be a GGUF file name for a portable release."
        }
        $modelPath = Join-Path (Join-Path $InternalRoot "models") $ModelFile
        if (-not (Test-Path -LiteralPath $modelPath -PathType Leaf)) { throw "Selected package model is missing." }
        if ((Test-PortableGgufIntegrityCached -Path $modelPath).Status -eq "Fail") { throw "Selected package model failed GGUF validation." }
    }

    $distRoot = Join-Path $InternalRoot "dist"
    $packageName = "Ofnet-$Version-$Mode"
    $stageContainer = Join-Path ([IO.Path]::GetTempPath()) ("portable-ai-package-" + [Guid]::NewGuid().ToString("N"))
    $stageRoot = Join-Path $stageContainer $packageName
    $zipPath = Join-Path $distRoot "$packageName.zip"
    $partialZip = "$zipPath.partial-$PID"

    New-Item -ItemType Directory -Force -Path $distRoot | Out-Null
    if ($Mode -ne "source") {
        & (Join-Path $ScriptRoot "Build-PortableLauncher.ps1") | Out-Null
    }

    $includedBytes = Get-PackageIncludedSizeBytes -ProjectRoot $ProjectRoot -Mode $Mode
    $requiredBytes = $includedBytes + 134217728
    $tempFree = Get-PortableAvailableFreeSpace -Path $stageContainer
    $distFree = Get-PortableAvailableFreeSpace -Path $distRoot
    if ($null -ne $tempFree -and $tempFree -lt $requiredBytes) {
        throw ("Not enough free space in the local TEMP folder. Need about {0:N1} GB." -f ($requiredBytes / 1GB))
    }
    if ($null -ne $distFree -and $distFree -lt $requiredBytes) {
        throw ("Not enough free space for the release zip in {0}. Need about {1:N1} GB." -f $distRoot, ($requiredBytes / 1GB))
    }

    New-Item -ItemType Directory -Force -Path $stageRoot | Out-Null
    Copy-PackageFileTree -ProjectRoot $ProjectRoot -StageRoot $stageRoot -Mode $Mode
    if ($Mode -ne "source") {
        $readme = [IO.File]::ReadAllText((Join-Path $ProjectRoot "README.md"), [Text.Encoding]::UTF8)
        $plain = $readme -replace '(?m)^#{1,6} +', '' -replace '\*\*|`', ''
        [IO.File]::WriteAllText((Join-Path $stageRoot "README.txt"), $plain, [Text.UTF8Encoding]::new($true))
    }
    if ($ModelFile) {
        . (Join-Path $LibRoot "Config.ps1")
        $stagedConfigRoot = Join-Path $stageRoot $internalPrefix
        $stagedConfig = Get-PortableConfig -ProjectRoot $stagedConfigRoot
        $stagedConfig.model.file = $ModelFile
        $stagedConfig.runtime.mode = "auto"
        Save-PortableConfig -ProjectRoot $stagedConfigRoot -Config $stagedConfig
    }
    Write-EmptyPackagedKnowledgeIndexes -StageRoot $stageRoot -InternalPrefix $internalPrefix
    Clear-PackagedSessionSecrets -StageRoot $stageRoot -InternalPrefix $internalPrefix
    Write-PackageIntegrityManifest -StageRoot $stageRoot -Version $Version -Mode $Mode -InternalPrefix $internalPrefix

    Compress-PortablePackage -StageRoot $stageRoot -ZipPath $partialZip -Mode $Mode
    Publish-PortableFileAtomically -TemporaryPath $partialZip -DestinationPath $zipPath
    $partialZip = $null
    Remove-PortablePackageStage -Path $stageContainer
    $stageContainer = $null
    $zip = Get-Item -LiteralPath $zipPath

    Write-Host "Package created:" -ForegroundColor Green
    Write-Host $zip.FullName
    Write-Host ("Size: {0:N1} MB" -f ($zip.Length / 1MB))

    if ($Mode -eq "source") {
        Write-Host ""
        Write-Host "Source package excludes GGUF models, downloaded runtime binaries, OCR binaries, knowledge contents, logs, chats, and download caches."
        Write-Host "After cloning/downloading it, users should run the preparation scripts listed in README.md."
    }
    elseif ($Mode -eq "setup") {
        Write-Host "Setup package includes the Windows launcher, local CPU runtime and available document tools. Users choose and download a model at first run."
    }
    else {
        Write-Host ""
        Write-Host "Portable package keeps prepared runtime/tool/model files but still excludes knowledge contents, download caches, chats, and logs."
        Write-Host "If the zip is very large, publish it as a GitHub Release asset instead of committing it to the repository."
    }
}
catch {
    if (-not [string]::IsNullOrWhiteSpace($stageContainer) -and (Test-Path -LiteralPath $stageContainer)) {
        try { Remove-PortablePackageStage -Path $stageContainer } catch { }
    }
    if ($partialZip -and (Test-Path -LiteralPath $partialZip -PathType Leaf)) {
        Remove-Item -LiteralPath $partialZip -Force -ErrorAction SilentlyContinue
    }
    Write-Host "[ERROR] $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
