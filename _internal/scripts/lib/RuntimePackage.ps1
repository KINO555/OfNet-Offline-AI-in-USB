function Get-LlamaCppRuntimeTargetDir {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot,

        [Parameter(Mandatory = $true)]
        [string]$Profile
    )

    $validProfiles = @("win-x64-cpu", "win-x86-cpu", "win-x64-vulkan", "win-x64-cuda")
    if ($validProfiles -notcontains $Profile) {
        throw "Unsupported runtime profile: $Profile. Valid values: $($validProfiles -join ', ')."
    }

    return Join-Path $ProjectRoot (Join-Path "runtime\llama.cpp" $Profile)
}

function Select-LlamaCppReleaseAsset {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ReleaseJson,

        [Parameter(Mandatory = $true)]
        [string]$Profile
    )

    $release = $ReleaseJson | ConvertFrom-Json
    $assets = @($release.assets)

    $patterns = @()
    switch ($Profile) {
        "win-x64-cpu" {
            $patterns = @(
                "^llama-.*bin-win-cpu-x64\.zip$",
                "^llama-.*bin-win-avx2-x64\.zip$",
                "^llama-.*bin-win-x64\.zip$"
            )
        }
        "win-x64-vulkan" {
            $patterns = @("^llama-.*bin-win-vulkan-x64\.zip$")
        }
        "win-x64-cuda" {
            $patterns = @(
                "^llama-.*bin-win-cuda-12.*-x64\.zip$",
                "^llama-.*bin-win-cuda-13.*-x64\.zip$",
                "^llama-.*bin-win-cuda-.*x64\.zip$"
            )
        }
        "win-x86-cpu" {
            throw "Automatic latest download is not supported for win-x86-cpu. Use a direct zip URL if you have a 32-bit build."
        }
        default {
            throw "Unsupported runtime profile: $Profile."
        }
    }

    foreach ($pattern in $patterns) {
        $match = $assets |
            Where-Object {
                $_.name -match $pattern -and
                $_.name -notmatch "cudart" -and
                $_.browser_download_url
            } |
            Select-Object -First 1

        if ($null -ne $match) {
            return [pscustomobject]@{
                Name = [string]$match.name
                Url = [string]$match.browser_download_url
            }
        }
    }

    throw "Could not find a llama.cpp release asset for profile: $Profile."
}

function Get-LlamaCppLatestReleaseJson {
    $url = "https://api.github.com/repos/ggml-org/llama.cpp/releases/latest"
    return Invoke-RestMethod -Uri $url -UseBasicParsing | ConvertTo-Json -Depth 20
}

function Find-LlamaCppServerDirectory {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ExtractRoot
    )

    if (-not (Test-Path -LiteralPath $ExtractRoot -PathType Container)) {
        throw "Extract directory not found: $ExtractRoot"
    }

    $server = Get-ChildItem -LiteralPath $ExtractRoot -Recurse -Filter "llama-server.exe" -File |
        Sort-Object FullName |
        Select-Object -First 1

    if ($null -eq $server) {
        throw "llama-server.exe was not found in extracted runtime package: $ExtractRoot"
    }

    return $server.Directory.FullName
}

function Install-LlamaCppRuntimeFiles {
    param(
        [Parameter(Mandatory = $true)]
        [string]$SourceDir,

        [Parameter(Mandatory = $true)]
        [string]$TargetDir
    )

    if (-not (Test-Path -LiteralPath (Join-Path $SourceDir "llama-server.exe") -PathType Leaf)) {
        throw "Source directory does not contain llama-server.exe: $SourceDir"
    }

    New-Item -ItemType Directory -Force -Path $TargetDir | Out-Null

    Get-ChildItem -LiteralPath $SourceDir | ForEach-Object {
        Copy-Item -LiteralPath $_.FullName -Destination $TargetDir -Recurse -Force
    }

    $serverPath = Join-Path $TargetDir "llama-server.exe"
    if (-not (Test-Path -LiteralPath $serverPath -PathType Leaf)) {
        throw "Installed runtime is missing llama-server.exe: $serverPath"
    }

    return $serverPath
}

function Expand-LlamaCppRuntimeZip {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ZipPath,

        [Parameter(Mandatory = $true)]
        [string]$ExtractRoot
    )

    if (-not (Test-Path -LiteralPath $ZipPath -PathType Leaf)) {
        throw "Runtime zip not found: $ZipPath"
    }

    New-Item -ItemType Directory -Force -Path $ExtractRoot | Out-Null
    Expand-Archive -LiteralPath $ZipPath -DestinationPath $ExtractRoot -Force
}

