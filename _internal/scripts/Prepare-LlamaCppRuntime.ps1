param(
    [string]$Profile = "win-x64-cpu",
    [string]$RuntimeZipUrl = "",
    [switch]$NoPrompt
)

$ErrorActionPreference = "Stop"

try {
    [Console]::OutputEncoding = New-Object Text.UTF8Encoding($false)
}
catch {
}

try {
    $ScriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
    $ProjectRoot = Split-Path -Parent $ScriptRoot
    $LibRoot = Join-Path $ScriptRoot "lib"

    . (Join-Path $LibRoot "Download.ps1")
    . (Join-Path $LibRoot "RuntimePackage.ps1")

    if ([string]::IsNullOrWhiteSpace($Profile)) {
        $Profile = "win-x64-cpu"
    }

    $targetDir = Get-LlamaCppRuntimeTargetDir -ProjectRoot $ProjectRoot -Profile $Profile

    Write-Host ""
    Write-Host "llama.cpp runtime preparation helper"
    Write-Host "------------------------------------"
    Write-Host "Profile: $Profile"
    Write-Host "Target:  $targetDir"
    Write-Host ""

    $localRuntimeZipPath = ""
    if ([string]::IsNullOrWhiteSpace($RuntimeZipUrl)) {
        try {
            Write-Host "Fetching latest llama.cpp release metadata from GitHub..."
            $releaseJson = Get-LlamaCppLatestReleaseJson
            $asset = Select-LlamaCppReleaseAsset -ReleaseJson $releaseJson -Profile $Profile
            $RuntimeZipUrl = $asset.Url
            $zipName = $asset.Name
        }
        catch {
            if ($Profile -ne "win-x64-cpu") {
                throw
            }

            Write-Host ("GitHub latest lookup failed: {0}" -f $_.Exception.Message) -ForegroundColor Yellow
            Write-Host "Using pinned x64 CPU runtime URL with China-friendly mirror fallback..." -ForegroundColor Yellow
            $RuntimeZipUrl = "https://github.com/ggml-org/llama.cpp/releases/download/b9518/llama-b9518-bin-win-cpu-x64.zip"
            $zipName = Get-PortableDownloadFileNameFromUrl -Url $RuntimeZipUrl
        }
    }
    elseif (Test-Path -LiteralPath $RuntimeZipUrl -PathType Leaf) {
        $localRuntimeZipPath = (Resolve-Path -LiteralPath $RuntimeZipUrl).Path
        $zipName = [IO.Path]::GetFileName($localRuntimeZipPath)
    }
    else {
        $zipName = Get-PortableDownloadFileNameFromUrl -Url $RuntimeZipUrl
    }

    Write-Host "Runtime zip:"
    Write-Host $RuntimeZipUrl
    Write-Host ""

    $existingServer = Join-Path $targetDir "llama-server.exe"
    if ((Test-Path -LiteralPath $existingServer) -and (-not $NoPrompt)) {
        $answer = Read-Host "Runtime already exists. Type YES to overwrite files in target directory"
        if ($answer -ne "YES") {
            throw "Runtime preparation cancelled by user."
        }
    }

    $downloadDir = Join-Path $ProjectRoot "downloads\runtime"
    New-Item -ItemType Directory -Force -Path $downloadDir | Out-Null

    if (-not [string]::IsNullOrWhiteSpace($localRuntimeZipPath)) {
        $zipPath = $localRuntimeZipPath
        Write-Host "Using local runtime package..."
    }
    else {
        $zipPath = Join-Path $downloadDir $zipName
        Write-Host "Downloading runtime package..."
        $runtimeUrls = Get-PortableChinaFriendlyDownloadUrls -Url $RuntimeZipUrl
        Save-PortableModelFromUrls -Urls $runtimeUrls -DestinationPath $zipPath | Out-Null
    }

    $extractRoot = Join-Path $downloadDir ("extract-" + [Guid]::NewGuid().ToString("N"))
    Write-Host "Extracting runtime package..."
    Expand-LlamaCppRuntimeZip -ZipPath $zipPath -ExtractRoot $extractRoot

    $sourceDir = Find-LlamaCppServerDirectory -ExtractRoot $extractRoot
    Write-Host "Installing files from:"
    Write-Host $sourceDir
    $serverPath = Install-LlamaCppRuntimeFiles -SourceDir $sourceDir -TargetDir $targetDir

    Write-Host ""
    Write-Host "llama.cpp runtime installed:" -ForegroundColor Green
    Write-Host $serverPath
    Write-Host ""
    Write-Host "Next step: run check.bat."
    exit 0
}
catch {
    Write-Host ""
    Write-Host "[ERROR] $($_.Exception.Message)" -ForegroundColor Red
    Write-Host ""
    Write-Host "Fallback: download a llama.cpp Windows zip manually and extract llama-server.exe plus DLLs into runtime\llama.cpp\<profile>\."
    exit 1
}
