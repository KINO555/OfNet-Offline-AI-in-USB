function ConvertTo-PortableSafeModelFileName {
    param(
        [Parameter(Mandatory = $true)]
        [string]$FileName
    )

    $name = [IO.Path]::GetFileName($FileName.Trim())
    $name = $name -replace "[:/\\]", "-"
    $name = $name -replace "[^A-Za-z0-9._-]", "-"
    $name = $name -replace "-+", "-"
    $name = $name.Trim("-")

    if ([string]::IsNullOrWhiteSpace($name)) {
        throw "Model file name is empty."
    }

    if (-not $name.EndsWith(".gguf", [StringComparison]::OrdinalIgnoreCase)) {
        throw "Model file must end with .gguf: $name"
    }

    return $name
}

function ConvertTo-PortableSafeDownloadFileName {
    param(
        [Parameter(Mandatory = $true)]
        [string]$FileName
    )

    $name = [IO.Path]::GetFileName($FileName.Trim())
    $name = $name -replace "[:/\\]", "-"
    $name = $name -replace "[^A-Za-z0-9._-]", "-"
    $name = $name -replace "-+", "-"
    $name = $name.Trim("-")

    if ([string]::IsNullOrWhiteSpace($name)) {
        throw "Download file name is empty."
    }

    return $name
}

function Get-PortableFileNameFromUrl {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Url
    )

    try {
        $uri = [Uri]$Url
    }
    catch {
        throw "Invalid URL: $Url"
    }

    if (-not $uri.IsAbsoluteUri) {
        throw "URL must be absolute: $Url"
    }

    $fileName = [IO.Path]::GetFileName($uri.AbsolutePath)
    $fileName = [Uri]::UnescapeDataString($fileName)

    return ConvertTo-PortableSafeModelFileName -FileName $fileName
}

function Get-PortableDownloadFileNameFromUrl {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Url
    )

    try {
        $uri = [Uri]$Url
    }
    catch {
        throw "Invalid URL: $Url"
    }

    if (-not $uri.IsAbsoluteUri) {
        throw "URL must be absolute: $Url"
    }

    $fileName = [IO.Path]::GetFileName($uri.AbsolutePath)
    $fileName = [Uri]::UnescapeDataString($fileName)

    return ConvertTo-PortableSafeDownloadFileName -FileName $fileName
}

function Get-PortableChinaFriendlyDownloadUrls {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Url
    )

    $urls = New-Object Collections.Generic.List[string]
    $value = $Url.Trim()
    if ([string]::IsNullOrWhiteSpace($value)) {
        return @()
    }

    if ($value -like "https://github.com/*" -or $value -like "https://raw.githubusercontent.com/*") {
        foreach ($prefix in @(
            "https://gh-proxy.com/",
            "https://gh.llkk.cc/",
            "https://ghproxy.net/",
            "https://ghproxy.cc/",
            "https://ghfast.top/"
        )) {
            $urls.Add($prefix + $value)
        }
    }
    elseif ($value -like "https://huggingface.co/*") {
        $urls.Add(($value -replace "^https://huggingface\.co/", "https://hf-mirror.com/"))
    }

    $urls.Add($value)

    $unique = @()
    foreach ($item in $urls) {
        if ($unique -notcontains $item) {
            $unique += $item
        }
    }

    return $unique
}

function Resolve-PortableDownloadFileName {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Url,

        [string]$OutputFile = ""
    )

    if ([string]::IsNullOrWhiteSpace($OutputFile)) {
        return Get-PortableFileNameFromUrl -Url $Url
    }

    return ConvertTo-PortableSafeModelFileName -FileName $OutputFile
}

function Set-PortableConfigModelFile {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot,

        [Parameter(Mandatory = $true)]
        [string]$ModelFile
    )

    $configPath = Join-Path $ProjectRoot "config.json"
    if (-not (Test-Path -LiteralPath $configPath)) {
        throw "Config file not found: $configPath"
    }

    $config = Get-PortableConfig -ProjectRoot $ProjectRoot
    if ($null -eq $config.model) {
        $config | Add-Member -MemberType NoteProperty -Name "model" -Value ([pscustomobject]@{}) -Force
    }

    if ($null -eq ($config.model.PSObject.Properties | Where-Object { $_.Name -eq "file" })) {
        $config.model | Add-Member -MemberType NoteProperty -Name "file" -Value $ModelFile -Force
    }
    else {
        $config.model.file = $ModelFile
    }

    $saveCommand = Get-Command Save-PortableConfig -ErrorAction SilentlyContinue
    if ($null -ne $saveCommand) {
        Save-PortableConfig -ProjectRoot $ProjectRoot -Config $config | Out-Null
    }
    else {
        $json = $config | ConvertTo-Json -Depth 10
        Set-Content -LiteralPath $configPath -Value $json -Encoding UTF8
    }
}

function Save-PortableModelFromUrl {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Url,

        [Parameter(Mandatory = $true)]
        [string]$DestinationPath
    )

    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $DestinationPath) | Out-Null

    $bitsAvailable = $null -ne (Get-Command Start-BitsTransfer -ErrorAction SilentlyContinue)
    if ($bitsAvailable) {
        try {
            Start-BitsTransfer -Source $Url -Destination $DestinationPath -ErrorAction Stop
            return
        }
        catch {
            Write-Host "BITS download failed, falling back to Invoke-WebRequest..."
            Write-Host $_.Exception.Message
        }
    }

    Invoke-WebRequest -Uri $Url -OutFile $DestinationPath -UseBasicParsing
}

function Save-PortableModelFromUrls {
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$Urls,

        [Parameter(Mandatory = $true)]
        [string]$DestinationPath,

        [string]$ExpectedSha256 = ""
    )

    $errors = @()
    $partialPath = "$DestinationPath.part"
    foreach ($url in $Urls) {
        if ([string]::IsNullOrWhiteSpace($url)) {
            continue
        }

        try {
            Write-Host "Trying download URL:"
            Write-Host $url
            Remove-Item -LiteralPath $partialPath -Force -ErrorAction SilentlyContinue
            Save-PortableModelFromUrl -Url $url -DestinationPath $partialPath
            if (-not (Test-Path -LiteralPath $partialPath -PathType Leaf) -or (Get-Item -LiteralPath $partialPath).Length -le 0) {
                throw "Download produced an empty file."
            }

            if (-not [string]::IsNullOrWhiteSpace($ExpectedSha256)) {
                $expected = ($ExpectedSha256 -replace "\s", "").ToLowerInvariant()
                if ($expected -notmatch "^[a-f0-9]{64}$") {
                    throw "ExpectedSha256 must contain exactly 64 hexadecimal characters."
                }
                $actual = (Get-FileHash -LiteralPath $partialPath -Algorithm SHA256).Hash.ToLowerInvariant()
                if ($actual -ne $expected) {
                    throw "Downloaded file SHA-256 mismatch. Expected: $expected; actual: $actual"
                }
            }

            Move-Item -LiteralPath $partialPath -Destination $DestinationPath -Force
            return $url
        }
        catch {
            $errors += ("{0} -> {1}" -f $url, $_.Exception.Message)
            Remove-Item -LiteralPath $partialPath -Force -ErrorAction SilentlyContinue
            Write-Host "Download URL failed, trying the next one if available..." -ForegroundColor Yellow
        }
    }

    if ($errors.Count -eq 0) {
        throw "No download URL was provided."
    }

    throw ("All download URLs failed:`n" + ($errors -join "`n"))
}
