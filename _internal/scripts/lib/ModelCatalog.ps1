function Get-PortableModelOptions {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Config
    )

    if ($null -eq $Config.model) {
        return @()
    }

    $property = $Config.model.PSObject.Properties | Where-Object { $_.Name -eq "options" } | Select-Object -First 1
    if ($null -eq $property -or $null -eq $property.Value) {
        return @()
    }

    return @($property.Value)
}

function Find-PortableModelOption {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Config,

        [Parameter(Mandatory = $true)]
        [string]$Selection
    )

    $value = $Selection.Trim()
    foreach ($option in (Get-PortableModelOptions -Config $Config)) {
        $id = [string]$option.id
        $name = [string]$option.name
        $file = [string]$option.file

        if ($value -eq $id -or $value -eq $name -or $value -eq $file) {
            return $option
        }
    }

    return $null
}

function Set-PortableConfigNumericProperty {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Target,

        [Parameter(Mandatory = $true)]
        [object]$Source,

        [Parameter(Mandatory = $true)]
        [string]$Name
    )

    $property = $Source.PSObject.Properties | Where-Object { $_.Name -eq $Name } | Select-Object -First 1
    if ($null -eq $property -or $null -eq $property.Value) {
        return
    }

    if ($null -eq ($Target.PSObject.Properties | Where-Object { $_.Name -eq $Name })) {
        $Target | Add-Member -MemberType NoteProperty -Name $Name -Value $property.Value -Force
    }
    else {
        $Target.$Name = $property.Value
    }
}

function Set-PortableConfigModelSelection {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot,

        [Parameter(Mandatory = $true)]
        [string]$Selection
    )

    $configPath = Join-Path $ProjectRoot "config.json"
    if (-not (Test-Path -LiteralPath $configPath)) {
        throw "Config file not found: $configPath"
    }

    $config = Get-PortableConfig -ProjectRoot $ProjectRoot
    if ($null -eq $config.model) {
        $config | Add-Member -MemberType NoteProperty -Name "model" -Value ([pscustomobject]@{}) -Force
    }
    if ($null -eq $config.generation) {
        $config | Add-Member -MemberType NoteProperty -Name "generation" -Value ([pscustomobject]@{}) -Force
    }

    $option = Find-PortableModelOption -Config $config -Selection $Selection
    if ($null -eq $option) {
        $file = $Selection.Trim()
        if ([IO.Path]::GetFileName($file) -ne $file -or [IO.Path]::GetExtension($file) -ne ".gguf") {
            throw "Model option or installed GGUF file not found: $Selection"
        }

        $customPath = Join-Path (Join-Path $ProjectRoot "models") $file
        if (-not (Test-Path -LiteralPath $customPath -PathType Leaf)) {
            throw "Installed custom model was not found: $customPath"
        }
    }
    else {
        $file = [string]$option.file
        if ([string]::IsNullOrWhiteSpace($file)) {
            throw "Selected model option has no file value: $Selection"
        }
    }

    if ($null -eq ($config.model.PSObject.Properties | Where-Object { $_.Name -eq "file" })) {
        $config.model | Add-Member -MemberType NoteProperty -Name "file" -Value $file -Force
    }
    else {
        $config.model.file = $file
    }

    if ($null -ne $option -and $null -ne $option.generation) {
        Set-PortableConfigNumericProperty -Target $config.generation -Source $option.generation -Name "temperature"
        Set-PortableConfigNumericProperty -Target $config.generation -Source $option.generation -Name "topP"
        Set-PortableConfigNumericProperty -Target $config.generation -Source $option.generation -Name "maxTokens"
        Set-PortableConfigNumericProperty -Target $config.generation -Source $option.generation -Name "ctxSize"
    }

    $saveCommand = Get-Command Save-PortableConfig -ErrorAction SilentlyContinue
    if ($null -ne $saveCommand) {
        Save-PortableConfig -ProjectRoot $ProjectRoot -Config $config | Out-Null
    }
    else {
        $json = $config | ConvertTo-Json -Depth 20
        Set-Content -LiteralPath $configPath -Value $json -Encoding UTF8
    }

    return [pscustomobject]@{
        Id = $(if ($null -ne $option) { [string]$option.id } else { [IO.Path]::GetFileNameWithoutExtension($file) })
        Name = $(if ($null -ne $option) { [string]$option.name } else { [IO.Path]::GetFileNameWithoutExtension($file) })
        File = $file
    }
}

function Get-PortableModelDownloadOptions {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Config
    )

    return @(
        Get-PortableModelOptions -Config $Config |
            Where-Object {
                -not [string]::IsNullOrWhiteSpace([string]$_.file) -and
                (
                    -not [string]::IsNullOrWhiteSpace([string]$_.downloadUrl) -or
                    -not [string]::IsNullOrWhiteSpace([string]$_.downloadUrlChina)
                )
            }
    )
}

function Get-PortableModelDownloadUrls {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Option,

        [switch]$PreferChinaMirror
    )

    $urls = @()

    if ($PreferChinaMirror -and -not [string]::IsNullOrWhiteSpace([string]$Option.downloadUrlChina)) {
        $urls += [string]$Option.downloadUrlChina
    }

    $mirrorsProperty = $Option.PSObject.Properties | Where-Object { $_.Name -eq "downloadMirrors" } | Select-Object -First 1
    if ($null -ne $mirrorsProperty -and $null -ne $mirrorsProperty.Value) {
        foreach ($mirror in @($mirrorsProperty.Value)) {
            if (-not [string]::IsNullOrWhiteSpace([string]$mirror)) {
                $urls += [string]$mirror
            }
        }
    }

    if (-not [string]::IsNullOrWhiteSpace([string]$Option.downloadUrl)) {
        $urls += [string]$Option.downloadUrl
    }

    if (-not $PreferChinaMirror -and -not [string]::IsNullOrWhiteSpace([string]$Option.downloadUrlChina)) {
        $urls += [string]$Option.downloadUrlChina
    }

    $uniqueUrls = @()
    foreach ($url in $urls) {
        if ($uniqueUrls -notcontains $url) {
            $uniqueUrls += $url
        }
    }

    return $uniqueUrls
}

function Get-PortableEstimatedModelMemoryBytes {
    param(
        [Parameter(Mandatory = $true)] [int64]$FileSizeBytes,
        [int]$ContextSize = 2048
    )

    $modelWorkingSet = [double]$FileSizeBytes * 1.18
    $contextWorkingSet = [double][Math]::Max(512, $ContextSize) * 131072
    $fixedOverhead = [double](384MB)
    return [int64][Math]::Ceiling($modelWorkingSet + $contextWorkingSet + $fixedOverhead)
}

function Get-PortableModelFitAssessment {
    param(
        [Parameter(Mandatory = $true)] [int64]$EstimatedMemoryBytes,
        [Parameter(Mandatory = $true)] [object]$HardwareProfile
    )

    if (-not [bool]$HardwareProfile.Is64BitOS -and $EstimatedMemoryBytes -gt 2400MB) {
        return [pscustomobject]@{
            Status = "TooLarge"
            Label = "不适合 32 位"
            Detail = "估算内存超过 32 位进程的实用地址空间。"
        }
    }

    $totalMemoryBytes = [int64]$HardwareProfile.TotalMemoryBytes
    if ($totalMemoryBytes -le 0) {
        return [pscustomobject]@{
            Status = "Unknown"
            Label = "内存未知"
            Detail = "Windows 没有返回物理内存容量。"
        }
    }

    if ($EstimatedMemoryBytes -le ([double]$totalMemoryBytes * 0.65)) {
        return [pscustomobject]@{
            Status = "Good"
            Label = "适合本机"
            Detail = "估算占用不超过总内存的 65%。"
        }
    }
    if ($EstimatedMemoryBytes -le ([double]$totalMemoryBytes * 0.82)) {
        return [pscustomobject]@{
            Status = "Tight"
            Label = "可能偏紧"
            Detail = "建议关闭大型软件并减小上下文。"
        }
    }

    return [pscustomobject]@{
        Status = "TooLarge"
        Label = "不建议本机运行"
        Detail = "模型和上下文的估算占用接近或超过可安全使用的内存。"
    }
}

function Get-PortableModelOptionForFile {
    param(
        [Parameter(Mandatory = $true)] [object]$Config,
        [Parameter(Mandatory = $true)] [string]$FileName
    )

    return Get-PortableModelOptions -Config $Config |
        Where-Object { [string]$_.file -eq $FileName } |
        Select-Object -First 1
}

function Get-PortableInstalledModelInventory {
    param(
        [Parameter(Mandatory = $true)] [string]$ProjectRoot,
        [Parameter(Mandatory = $true)] [object]$Config,
        [AllowNull()] [object]$HardwareProfile = $null
    )

    $modelsDir = Join-Path $ProjectRoot "models"
    if (-not (Test-Path -LiteralPath $modelsDir -PathType Container)) {
        return @()
    }

    if ($null -eq $HardwareProfile) {
        $hardwareCommand = Get-Command Get-PortableHardwareProfile -ErrorAction SilentlyContinue
        if ($null -ne $hardwareCommand) {
            $HardwareProfile = Get-PortableHardwareProfile -ProjectRoot $ProjectRoot
        }
        else {
            $HardwareProfile = [pscustomobject]@{
                Is64BitOS = [Environment]::Is64BitOperatingSystem
                TotalMemoryBytes = [int64]0
            }
        }
    }

    $cacheRoot = ""
    try {
        $cacheRoot = Expand-PortableEnvironmentPath -Path ([string]$Config.model.cacheRoot)
    }
    catch {
    }

    $inventory = New-Object Collections.Generic.List[object]
    foreach ($file in @(Get-ChildItem -LiteralPath $modelsDir -Filter "*.gguf" -File -ErrorAction SilentlyContinue)) {
        $option = Get-PortableModelOptionForFile -Config $Config -FileName $file.Name
        $displayName = [IO.Path]::GetFileNameWithoutExtension($file.Name)
        $id = $displayName
        $contextSize = [int]$Config.generation.ctxSize
        if ($null -ne $option) {
            if (-not [string]::IsNullOrWhiteSpace([string]$option.name)) { $displayName = [string]$option.name }
            if (-not [string]::IsNullOrWhiteSpace([string]$option.id)) { $id = [string]$option.id }
            if ($null -ne $option.generation -and $null -ne ($option.generation.PSObject.Properties | Where-Object { $_.Name -eq "ctxSize" } | Select-Object -First 1)) {
                $contextSize = [int]$option.generation.ctxSize
            }
        }

        $integrityStatus = "NotChecked"
        $integrityDetail = "GGUF checker is unavailable."
        $integrityCommand = Get-Command Test-PortableGgufIntegrity -ErrorAction SilentlyContinue
        if ($null -ne $integrityCommand) {
            $cachedIntegrityCommand = Get-Command Test-PortableGgufIntegrityCached -ErrorAction SilentlyContinue
            $integrity = $(if ($null -ne $cachedIntegrityCommand) { Test-PortableGgufIntegrityCached -Path $file.FullName } else { Test-PortableGgufIntegrity -Path $file.FullName })
            $integrityStatus = [string]$integrity.Status
            $integrityDetail = [string]$integrity.Detail
        }

        $estimatedBytes = Get-PortableEstimatedModelMemoryBytes -FileSizeBytes ([int64]$file.Length) -ContextSize $contextSize
        $fit = Get-PortableModelFitAssessment -EstimatedMemoryBytes $estimatedBytes -HardwareProfile $HardwareProfile
        $cacheStatus = "未缓存"
        if (-not [string]::IsNullOrWhiteSpace($cacheRoot)) {
            $cachedPath = Join-Path $cacheRoot $file.Name
            if (Test-Path -LiteralPath $cachedPath -PathType Leaf) {
                $cachedFile = Get-Item -LiteralPath $cachedPath
                $cacheStatus = $(if ($cachedFile.Length -eq $file.Length) { "已缓存" } else { "缓存需更新" })
            }
        }

        $inventory.Add([pscustomobject]@{
            Id = $id
            Name = $displayName
            File = $file.Name
            Path = $file.FullName
            SizeBytes = [int64]$file.Length
            SizeGB = [Math]::Round($file.Length / 1GB, 2)
            ContextSize = $contextSize
            EstimatedMemoryBytes = $estimatedBytes
            EstimatedMemoryGB = [Math]::Round($estimatedBytes / 1GB, 1)
            IntegrityStatus = $integrityStatus
            IntegrityDetail = $integrityDetail
            FitStatus = [string]$fit.Status
            FitLabel = [string]$fit.Label
            FitDetail = [string]$fit.Detail
            CacheStatus = $cacheStatus
            Configured = ([string]$Config.model.file -eq $file.Name)
            IsCatalogModel = ($null -ne $option)
        })
    }

    return @($inventory.ToArray() | Sort-Object @{ Expression = "Configured"; Descending = $true }, Name)
}
