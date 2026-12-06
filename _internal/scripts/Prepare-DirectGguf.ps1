param(
    [string]$Url = "",
    [string]$OutputFile = "",
    [switch]$NoConfigUpdate,
    [switch]$PreferOfficial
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

    . (Join-Path $LibRoot "Config.ps1")
    . (Join-Path $LibRoot "Download.ps1")
    . (Join-Path $LibRoot "Gguf.ps1")
    . (Join-Path $LibRoot "ModelCatalog.ps1")

    $config = Get-PortableConfig -ProjectRoot $ProjectRoot
    $selectedOption = $null
    $downloadUrls = @()

    if (-not [string]::IsNullOrWhiteSpace($Url)) {
        $downloadUrls = @($Url)
    }
    else {
        Write-Host ""
        Write-Host "Direct GGUF preparation helper"
        Write-Host "------------------------------"
        Write-Host "Choose a recommended model, or choose C to paste any GGUF URL."
        Write-Host "China-friendly mirror URLs are tried before official URLs by default."
        Write-Host ""

        $options = Get-PortableModelDownloadOptions -Config $config
        for ($i = 0; $i -lt $options.Count; $i++) {
            $option = $options[$i]
            Write-Host ("[{0}] {1}" -f ($i + 1), $option.name)
            Write-Host ("    File: {0}" -f $option.file)
        }

        Write-Host "[C] Custom GGUF URL"
        Write-Host ""

        $answer = Read-Host "Choose a model number, or C for custom URL"
        if ([string]::IsNullOrWhiteSpace($answer) -and $options.Count -gt 0) {
            $answer = "1"
        }

        $number = 0
        if ([int]::TryParse($answer, [ref]$number) -and $number -ge 1 -and $number -le $options.Count) {
            $selectedOption = $options[$number - 1]
            if ([string]::IsNullOrWhiteSpace($OutputFile)) {
                $OutputFile = [string]$selectedOption.file
            }

            $downloadUrls = Get-PortableModelDownloadUrls -Option $selectedOption -PreferChinaMirror:([bool](-not $PreferOfficial))
        }
        else {
            $Url = Read-Host "GGUF URL"
            if ([string]::IsNullOrWhiteSpace($OutputFile)) {
                $typedName = Read-Host "Output file name (optional, press Enter to infer from URL)"
                if (-not [string]::IsNullOrWhiteSpace($typedName)) {
                    $OutputFile = $typedName
                }
            }

            $downloadUrls = @($Url)
        }
    }

    $downloadUrls = @($downloadUrls | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) })
    if ($downloadUrls.Count -eq 0) {
        throw "No URL was provided."
    }

    $fileName = Resolve-PortableDownloadFileName -Url $downloadUrls[0] -OutputFile $OutputFile
    $modelsDir = Join-Path $ProjectRoot "models"
    $destination = Join-Path $modelsDir $fileName
    New-Item -ItemType Directory -Force -Path $modelsDir | Out-Null

    Write-Host ""
    Write-Host "Direct GGUF preparation helper"
    Write-Host "------------------------------"
    Write-Host "This step requires internet access only while downloading."
    Write-Host "Output: $destination"
    Write-Host ""

    if (Test-Path -LiteralPath $destination) {
        $answer = Read-Host "File already exists. Overwrite? Type YES to continue"
        if ($answer -ne "YES") {
            throw "Download cancelled by user."
        }
    }

    $usedUrl = Save-PortableModelFromUrls -Urls $downloadUrls -DestinationPath $destination

    $item = Get-Item -LiteralPath $destination
    if ($item.Length -le 0) {
        throw "Downloaded file is empty: $destination"
    }
    Assert-PortableGgufIntegrity -Path $destination -Label "Downloaded model" | Out-Null

    if (-not $NoConfigUpdate) {
        if ($null -ne $selectedOption -and -not [string]::IsNullOrWhiteSpace([string]$selectedOption.id)) {
            Set-PortableConfigModelSelection -ProjectRoot $ProjectRoot -Selection ([string]$selectedOption.id) | Out-Null
        }
        else {
            Set-PortableConfigModelFile -ProjectRoot $ProjectRoot -ModelFile $fileName
        }
    }

    Write-Host ""
    Write-Host "Model downloaded:" -ForegroundColor Green
    Write-Host $destination
    Write-Host "URL used:"
    Write-Host $usedUrl
    Write-Host ""

    if (-not $NoConfigUpdate) {
        Write-Host "config.json model.file updated to:" -ForegroundColor Green
        Write-Host $fileName
    }
    else {
        Write-Host "config.json was not changed."
    }

    Write-Host ""
    Write-Host "Next step: run check.bat."
    exit 0
}
catch {
    Write-Host ""
    Write-Host "[ERROR] $($_.Exception.Message)" -ForegroundColor Red
    Write-Host ""
    Write-Host "You can also download a GGUF file manually and put it into models\."
    exit 1
}
