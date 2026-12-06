function Get-PortableOcrTessdataDownloadUrls {
    $urls = @{}
    $urls["eng"] = Get-PortableChinaFriendlyDownloadUrls -Url "https://github.com/tesseract-ocr/tessdata_fast/raw/main/eng.traineddata"
    $urls["chi_sim"] = Get-PortableChinaFriendlyDownloadUrls -Url "https://github.com/tesseract-ocr/tessdata_fast/raw/main/chi_sim.traineddata"
    return $urls
}

function Get-PortableGithubRequestHeaders {
    $headers = @{}
    $headers["User-Agent"] = "PortableOfflineAI"
    $headers["Accept"] = "application/vnd.github+json"
    return $headers
}

function Find-PortableOcrExecutableDirectory {
    param(
        [Parameter(Mandatory = $true)]
        [string]$SearchRoot,

        [Parameter(Mandatory = $true)]
        [string]$ExecutableName
    )

    if (-not (Test-Path -LiteralPath $SearchRoot -PathType Container)) {
        throw "Search directory not found: $SearchRoot"
    }

    $match = Get-ChildItem -LiteralPath $SearchRoot -Recurse -File -Filter $ExecutableName |
        Sort-Object FullName |
        Select-Object -First 1

    if ($null -eq $match) {
        throw "Could not find $ExecutableName under $SearchRoot"
    }

    return $match.Directory.FullName
}

function Copy-PortableOcrDirectoryContents {
    param(
        [Parameter(Mandatory = $true)]
        [string]$SourceDir,

        [Parameter(Mandatory = $true)]
        [string]$TargetDir
    )

    if (-not (Test-Path -LiteralPath $SourceDir -PathType Container)) {
        throw "Source directory not found: $SourceDir"
    }

    New-Item -ItemType Directory -Force -Path $TargetDir | Out-Null

    Get-ChildItem -LiteralPath $SourceDir -Force | ForEach-Object {
        Copy-Item -LiteralPath $_.FullName -Destination $TargetDir -Recurse -Force
    }
}

function Install-PortableOcrZipRuntime {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ZipPath,

        [Parameter(Mandatory = $true)]
        [string]$TargetDir,

        [Parameter(Mandatory = $true)]
        [string]$ExecutableName
    )

    if (-not (Test-Path -LiteralPath $ZipPath -PathType Leaf)) {
        throw "Zip file not found: $ZipPath"
    }

    $extractRoot = Join-Path ([IO.Path]::GetTempPath()) ("portable-ai-ocr-runtime-" + [Guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Force -Path $extractRoot | Out-Null

    try {
        Expand-Archive -LiteralPath $ZipPath -DestinationPath $extractRoot -Force
        $sourceDir = Find-PortableOcrExecutableDirectory -SearchRoot $extractRoot -ExecutableName $ExecutableName
        Copy-PortableOcrDirectoryContents -SourceDir $sourceDir -TargetDir $TargetDir

        return [pscustomobject]@{
            SourceDir = $sourceDir
            TargetDir = $TargetDir
            Executable = Join-Path $TargetDir $ExecutableName
        }
    }
    finally {
        Remove-Item -LiteralPath $extractRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Select-PopplerWindowsReleaseAsset {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ReleaseJson
    )

    $release = $ReleaseJson | ConvertFrom-Json
    $asset = $release.assets |
        Where-Object {
            $assetName = [string]$_.name
            $assetName.EndsWith(".zip", [StringComparison]::OrdinalIgnoreCase) -and
            ($assetName -like "Release*")
        } |
        Sort-Object name |
        Select-Object -First 1

    if ($null -eq $asset) {
        throw "Could not find a Poppler Windows Release zip asset."
    }

    return [pscustomobject]@{
        Name = [string]$asset.name
        Url = [string]$asset.browser_download_url
    }
}

function Select-PopplerWindowsReleaseAssetFromHtml {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ReleasesHtml
    )

    $match = [regex]::Match($ReleasesHtml, "/oschwartz10612/poppler-windows/releases/tag/v(?<version>[0-9]+\.[0-9]+\.[0-9]+-[0-9]+)")
    if (-not $match.Success) {
        $match = [regex]::Match($ReleasesHtml, "Release\s+(?<version>[0-9]+\.[0-9]+\.[0-9]+-[0-9]+)")
    }

    if (-not $match.Success) {
        throw "Could not infer a Poppler Windows release version from the releases page."
    }

    $version = [string]$match.Groups["version"].Value
    $tag = "v$version"
    $assetName = "Release-$version.zip"

    return [pscustomobject]@{
        Name = $assetName
        Url = "https://github.com/oschwartz10612/poppler-windows/releases/download/$tag/$assetName"
    }
}

function Save-PortableOcrTessdata {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot,

        [string[]]$Languages = @("eng", "chi_sim"),

        [switch]$Force
    )

    $urls = Get-PortableOcrTessdataDownloadUrls
    $targetDir = Join-Path $ProjectRoot "tools\tesseract\tessdata"
    New-Item -ItemType Directory -Force -Path $targetDir | Out-Null

    $results = New-Object Collections.Generic.List[object]
    foreach ($language in $Languages) {
        if (-not $urls.ContainsKey($language)) {
            throw "No tessdata URL is configured for language: $language"
        }

        $destination = Join-Path $targetDir "$language.traineddata"
        if ((Test-Path -LiteralPath $destination -PathType Leaf) -and -not $Force) {
            $item = Get-Item -LiteralPath $destination
            $results.Add([pscustomobject]@{
                Language = $language
                Action = "Skipped"
                Path = $destination
                SizeBytes = $item.Length
            })
            continue
        }

        Save-PortableModelFromUrls -Urls @($urls[$language]) -DestinationPath $destination | Out-Null
        $downloaded = Get-Item -LiteralPath $destination
        if ($downloaded.Length -le 0) {
            throw "Downloaded tessdata file is empty: $destination"
        }

        $results.Add([pscustomobject]@{
            Language = $language
            Action = "Downloaded"
            Path = $destination
            SizeBytes = $downloaded.Length
        })
    }

    return $results.ToArray()
}
