function Test-PortableProperty {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Object,

        [Parameter(Mandatory = $true)]
        [string]$Name
    )

    return $null -ne ($Object.PSObject.Properties | Where-Object { $_.Name -eq $Name })
}

function Add-PortableDefaultProperty {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Object,

        [Parameter(Mandatory = $true)]
        [string]$Name,

        [Parameter(Mandatory = $true)]
        [AllowNull()]
        [object]$Value
    )

    if (-not (Test-PortableProperty -Object $Object -Name $Name) -or $null -eq $Object.$Name) {
        $Object | Add-Member -MemberType NoteProperty -Name $Name -Value $Value -Force
    }
}

function Add-PortableDefaultSection {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Object,

        [Parameter(Mandatory = $true)]
        [string]$Name
    )

    if (-not (Test-PortableProperty -Object $Object -Name $Name) -or $null -eq $Object.$Name) {
        $Object | Add-Member -MemberType NoteProperty -Name $Name -Value ([pscustomobject]@{}) -Force
    }
}

function Expand-PortableEnvironmentPath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    return [regex]::Replace($Path, "%([^%]+)%", {
        param($Match)

        $value = [Environment]::GetEnvironmentVariable($Match.Groups[1].Value)
        if ([string]::IsNullOrWhiteSpace($value)) {
            return $Match.Value
        }

        return $value
    })
}

function Assert-PortableIntegerRange {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Name,

        [Parameter(Mandatory = $true)]
        [object]$Value,

        [Parameter(Mandatory = $true)]
        [int64]$Minimum,

        [Parameter(Mandatory = $true)]
        [int64]$Maximum
    )

    $number = 0L
    if (-not [int64]::TryParse([string]$Value, [ref]$number) -or $number -lt $Minimum -or $number -gt $Maximum) {
        throw "Invalid config value '$Name': $Value. Expected an integer from $Minimum to $Maximum."
    }
}

function Assert-PortableNumberRange {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Name,

        [Parameter(Mandatory = $true)]
        [object]$Value,

        [Parameter(Mandatory = $true)]
        [double]$Minimum,

        [Parameter(Mandatory = $true)]
        [double]$Maximum
    )

    $number = 0.0
    if (-not [double]::TryParse([string]$Value, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$number) -or
        $number -lt $Minimum -or $number -gt $Maximum) {
        throw "Invalid config value '$Name': $Value. Expected a number from $Minimum to $Maximum."
    }
}

function Assert-PortableConfigValid {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Config
    )

    $loopbackHosts = @("127.0.0.1", "localhost")
    if ($loopbackHosts -notcontains ([string]$Config.app.host).Trim().ToLowerInvariant()) {
        throw "app.host must be a local-only address: 127.0.0.1 or localhost."
    }
    if ($loopbackHosts -notcontains ([string]$Config.ocr.serviceHost).Trim().ToLowerInvariant()) {
        throw "ocr.serviceHost must be a local-only address: 127.0.0.1 or localhost."
    }

    Assert-PortableIntegerRange -Name "app.port" -Value $Config.app.port -Minimum 1 -Maximum 65535
    Assert-PortableIntegerRange -Name "app.healthTimeoutSeconds" -Value $Config.app.healthTimeoutSeconds -Minimum 5 -Maximum 900
    Assert-PortableIntegerRange -Name "app.healthIntervalMilliseconds" -Value $Config.app.healthIntervalMilliseconds -Minimum 100 -Maximum 10000
    Assert-PortableIntegerRange -Name "runtime.nGpuLayers" -Value $Config.runtime.nGpuLayers -Minimum 0 -Maximum 999
    Assert-PortableIntegerRange -Name "generation.ctxSize" -Value $Config.generation.ctxSize -Minimum 512 -Maximum 131072
    Assert-PortableIntegerRange -Name "generation.threads" -Value $Config.generation.threads -Minimum 0 -Maximum 256
    Assert-PortableIntegerRange -Name "generation.parallel" -Value $Config.generation.parallel -Minimum 1 -Maximum 16
    Assert-PortableNumberRange -Name "generation.temperature" -Value $Config.generation.temperature -Minimum 0 -Maximum 2
    Assert-PortableNumberRange -Name "generation.topP" -Value $Config.generation.topP -Minimum 0.01 -Maximum 1
    Assert-PortableIntegerRange -Name "generation.maxTokens" -Value $Config.generation.maxTokens -Minimum 1 -Maximum ([int64]$Config.generation.ctxSize)
    Assert-PortableIntegerRange -Name "generation.maxHistoryMessages" -Value $Config.generation.maxHistoryMessages -Minimum 0 -Maximum 100
    Assert-PortableIntegerRange -Name "generation.promptReserveTokens" -Value $Config.generation.promptReserveTokens -Minimum 32 -Maximum ([Math]::Max(32, ([int64]$Config.generation.ctxSize - 64)))
    Assert-PortableIntegerRange -Name "knowledge.maxChunks" -Value $Config.knowledge.maxChunks -Minimum 1 -Maximum 50
    Assert-PortableIntegerRange -Name "knowledge.maxChars" -Value $Config.knowledge.maxChars -Minimum 200 -Maximum 100000
    Assert-PortableIntegerRange -Name "knowledge.minScore" -Value $Config.knowledge.minScore -Minimum 0 -Maximum 100000
    Assert-PortableIntegerRange -Name "temporaryFiles.maxFiles" -Value $Config.temporaryFiles.maxFiles -Minimum 1 -Maximum 50
    Assert-PortableIntegerRange -Name "temporaryFiles.maxBytes" -Value $Config.temporaryFiles.maxBytes -Minimum 1024 -Maximum 104857600
    Assert-PortableIntegerRange -Name "temporaryFiles.maxChars" -Value $Config.temporaryFiles.maxChars -Minimum 200 -Maximum 500000
    Assert-PortableIntegerRange -Name "documentExtraction.maxUploadBytes" -Value $Config.documentExtraction.maxUploadBytes -Minimum 1024 -Maximum 104857600
    Assert-PortableIntegerRange -Name "documentExtraction.maxExtractedChars" -Value $Config.documentExtraction.maxExtractedChars -Minimum 1000 -Maximum 500000
    Assert-PortableIntegerRange -Name "documentExtraction.chunkChars" -Value $Config.documentExtraction.chunkChars -Minimum 200 -Maximum 10000
    Assert-PortableIntegerRange -Name "documentExtraction.overlapChars" -Value $Config.documentExtraction.overlapChars -Minimum 0 -Maximum 5000
    Assert-PortableIntegerRange -Name "documentExtraction.maxChunks" -Value $Config.documentExtraction.maxChunks -Minimum 1 -Maximum 50
    Assert-PortableIntegerRange -Name "ocr.dpi" -Value $Config.ocr.dpi -Minimum 72 -Maximum 600
    Assert-PortableIntegerRange -Name "ocr.maxPdfPages" -Value $Config.ocr.maxPdfPages -Minimum 1 -Maximum 200
    Assert-PortableIntegerRange -Name "ocr.processTimeoutSeconds" -Value $Config.ocr.processTimeoutSeconds -Minimum 10 -Maximum 1800
    Assert-PortableIntegerRange -Name "ocr.servicePort" -Value $Config.ocr.servicePort -Minimum 1 -Maximum 65535
    Assert-PortableIntegerRange -Name "ocr.maxUploadBytes" -Value $Config.ocr.maxUploadBytes -Minimum 1024 -Maximum 104857600
    Assert-PortableIntegerRange -Name "ocr.maxChars" -Value $Config.ocr.maxChars -Minimum 200 -Maximum 500000

    if ([int]$Config.documentExtraction.overlapChars -ge [int]$Config.documentExtraction.chunkChars) {
        throw "documentExtraction.overlapChars must be smaller than documentExtraction.chunkChars."
    }

    if ([bool]$Config.ocr.enabled -and [bool]$Config.ocr.serviceEnabled -and [int]$Config.app.port -eq [int]$Config.ocr.servicePort) {
        throw "app.port and ocr.servicePort must use different ports."
    }

    $runtimeMode = ([string]$Config.runtime.mode).Trim().ToLowerInvariant()
    if ($runtimeMode -notin @("auto", "cpu", "cuda", "vulkan")) {
        throw "runtime.mode must be one of: auto, cpu, cuda, vulkan."
    }

    foreach ($pathSetting in @(
        @{ Name = "model.cacheRoot"; Value = [string]$Config.model.cacheRoot },
        @{ Name = "web.path"; Value = [string]$Config.web.path },
        @{ Name = "ocr.inputPath"; Value = [string]$Config.ocr.inputPath },
        @{ Name = "ocr.outputPath"; Value = [string]$Config.ocr.outputPath }
    )) {
        if ([string]::IsNullOrWhiteSpace($pathSetting.Value)) {
            throw "Config value '$($pathSetting.Name)' cannot be empty."
        }
    }
}

function Get-PortableConfig {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot
    )

    $configPath = Join-Path $ProjectRoot "config.json"
    if (-not (Test-Path -LiteralPath $configPath)) {
        throw "Config file not found: $configPath"
    }

    try {
        $raw = Get-Content -Raw -LiteralPath $configPath -Encoding UTF8
        $config = $raw | ConvertFrom-Json
    }
    catch {
        throw "Invalid JSON config file: $configPath`n$($_.Exception.Message)"
    }

    if ($null -eq $config) {
        $config = [pscustomobject]@{}
    }

    Add-PortableDefaultSection -Object $config -Name "app"
    Add-PortableDefaultSection -Object $config -Name "hardware"
    Add-PortableDefaultSection -Object $config -Name "security"
    Add-PortableDefaultSection -Object $config -Name "runtime"
    Add-PortableDefaultSection -Object $config -Name "model"
    Add-PortableDefaultSection -Object $config -Name "generation"
    Add-PortableDefaultSection -Object $config -Name "web"
    Add-PortableDefaultSection -Object $config -Name "knowledge"
    Add-PortableDefaultSection -Object $config -Name "temporaryFiles"
    Add-PortableDefaultSection -Object $config -Name "documentExtraction"
    Add-PortableDefaultSection -Object $config -Name "chatHistory"
    Add-PortableDefaultSection -Object $config -Name "ocr"

    Add-PortableDefaultProperty -Object $config.app -Name "name" -Value "PortableOfflineAI"
    Add-PortableDefaultProperty -Object $config.app -Name "host" -Value "127.0.0.1"
    Add-PortableDefaultProperty -Object $config.app -Name "port" -Value 18080
    Add-PortableDefaultProperty -Object $config.app -Name "openBrowser" -Value $true
    Add-PortableDefaultProperty -Object $config.app -Name "healthTimeoutSeconds" -Value 180
    Add-PortableDefaultProperty -Object $config.app -Name "healthIntervalMilliseconds" -Value 1000

    Add-PortableDefaultProperty -Object $config.hardware -Name "profile" -Value "manual"
    Add-PortableDefaultProperty -Object $config.hardware -Name "warnWhenOversized" -Value $true

    Add-PortableDefaultProperty -Object $config.security -Name "apiKeyEnabled" -Value $true

    Add-PortableDefaultProperty -Object $config.runtime -Name "mode" -Value "auto"
    Add-PortableDefaultProperty -Object $config.runtime -Name "nGpuLayers" -Value 35

    Add-PortableDefaultProperty -Object $config.model -Name "file" -Value ""
    Add-PortableDefaultProperty -Object $config.model -Name "allowAutoDetect" -Value $true
    Add-PortableDefaultProperty -Object $config.model -Name "copyToLocalCache" -Value $true
    Add-PortableDefaultProperty -Object $config.model -Name "cacheRoot" -Value "%LOCALAPPDATA%\PortableOfflineAI\models"
    Add-PortableDefaultProperty -Object $config.model -Name "options" -Value @()

    Add-PortableDefaultProperty -Object $config.generation -Name "ctxSize" -Value 2048
    Add-PortableDefaultProperty -Object $config.generation -Name "threads" -Value 0
    Add-PortableDefaultProperty -Object $config.generation -Name "parallel" -Value 1
    Add-PortableDefaultProperty -Object $config.generation -Name "temperature" -Value 0.2
    Add-PortableDefaultProperty -Object $config.generation -Name "topP" -Value 0.9
    Add-PortableDefaultProperty -Object $config.generation -Name "maxTokens" -Value 1024
    Add-PortableDefaultProperty -Object $config.generation -Name "maxHistoryMessages" -Value 20
    Add-PortableDefaultProperty -Object $config.generation -Name "promptReserveTokens" -Value 384
    Add-PortableDefaultProperty -Object $config.generation -Name "systemPrompt" -Value "Answer directly and concisely. Use Chinese by default or the language requested by the user. Put code in language-tagged Markdown code blocks so it can be copied."

    Add-PortableDefaultProperty -Object $config.web -Name "path" -Value "web"

    Add-PortableDefaultProperty -Object $config.knowledge -Name "enabled" -Value $true
    Add-PortableDefaultProperty -Object $config.knowledge -Name "autoUpdateOnStart" -Value $true
    Add-PortableDefaultProperty -Object $config.knowledge -Name "maxChunks" -Value 4
    Add-PortableDefaultProperty -Object $config.knowledge -Name "maxChars" -Value 1600
    Add-PortableDefaultProperty -Object $config.knowledge -Name "minScore" -Value 2

    Add-PortableDefaultProperty -Object $config.temporaryFiles -Name "enabled" -Value $true
    Add-PortableDefaultProperty -Object $config.temporaryFiles -Name "maxFiles" -Value 4
    Add-PortableDefaultProperty -Object $config.temporaryFiles -Name "maxBytes" -Value 15728640
    Add-PortableDefaultProperty -Object $config.temporaryFiles -Name "maxChars" -Value 12000
    Add-PortableDefaultProperty -Object $config.temporaryFiles -Name "allowedExtensions" -Value @(".txt", ".md", ".markdown", ".csv", ".log", ".json", ".pdf", ".docx", ".pptx", ".xlsx")

    Add-PortableDefaultProperty -Object $config.documentExtraction -Name "enabled" -Value $true
    Add-PortableDefaultProperty -Object $config.documentExtraction -Name "maxUploadBytes" -Value 15728640
    Add-PortableDefaultProperty -Object $config.documentExtraction -Name "maxExtractedChars" -Value 120000
    Add-PortableDefaultProperty -Object $config.documentExtraction -Name "chunkChars" -Value 900
    Add-PortableDefaultProperty -Object $config.documentExtraction -Name "overlapChars" -Value 120
    Add-PortableDefaultProperty -Object $config.documentExtraction -Name "maxChunks" -Value 6
    Add-PortableDefaultProperty -Object $config.documentExtraction -Name "ocrFallbackForPdf" -Value $true
    Add-PortableDefaultProperty -Object $config.documentExtraction -Name "allowedExtensions" -Value @(".txt", ".md", ".markdown", ".csv", ".log", ".json", ".pdf", ".docx", ".pptx", ".xlsx")

    Add-PortableDefaultProperty -Object $config.chatHistory -Name "enabled" -Value $true
    Add-PortableDefaultProperty -Object $config.chatHistory -Name "defaultSave" -Value $false
    Add-PortableDefaultProperty -Object $config.chatHistory -Name "directory" -Value "chats"
    Add-PortableDefaultProperty -Object $config.chatHistory -Name "formats" -Value @("md", "json")

    Add-PortableDefaultProperty -Object $config.ocr -Name "enabled" -Value $true
    Add-PortableDefaultProperty -Object $config.ocr -Name "language" -Value "chi_sim+eng"
    Add-PortableDefaultProperty -Object $config.ocr -Name "dpi" -Value 200
    Add-PortableDefaultProperty -Object $config.ocr -Name "maxPdfPages" -Value 20
    Add-PortableDefaultProperty -Object $config.ocr -Name "processTimeoutSeconds" -Value 120
    Add-PortableDefaultProperty -Object $config.ocr -Name "inputPath" -Value "ocr\input"
    Add-PortableDefaultProperty -Object $config.ocr -Name "outputPath" -Value "knowledge\raw\ocr"
    Add-PortableDefaultProperty -Object $config.ocr -Name "serviceEnabled" -Value $true
    Add-PortableDefaultProperty -Object $config.ocr -Name "serviceHost" -Value "127.0.0.1"
    Add-PortableDefaultProperty -Object $config.ocr -Name "servicePort" -Value 18081
    Add-PortableDefaultProperty -Object $config.ocr -Name "maxUploadBytes" -Value 5242880
    Add-PortableDefaultProperty -Object $config.ocr -Name "maxChars" -Value 5000
    Add-PortableDefaultProperty -Object $config.ocr -Name "allowedExtensions" -Value @(".png", ".jpg", ".jpeg", ".bmp", ".tif", ".tiff", ".pdf")

    Assert-PortableConfigValid -Config $config
    return $config
}

function Save-PortableConfig {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot,

        [Parameter(Mandatory = $true)]
        [object]$Config
    )

    Assert-PortableConfigValid -Config $Config
    $configPath = Join-Path $ProjectRoot "config.json"
    $json = $Config | ConvertTo-Json -Depth 30
    $atomicWriter = Get-Command Set-PortableAtomicTextFile -ErrorAction SilentlyContinue
    if ($null -ne $atomicWriter) {
        Set-PortableAtomicTextFile -Path $configPath -Value $json
    }
    else {
        $utf8 = New-Object Text.UTF8Encoding $false
        [IO.File]::WriteAllText($configPath, $json, $utf8)
    }

    return $configPath
}

function Resolve-PortablePath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot,

        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    $expanded = Expand-PortableEnvironmentPath -Path $Path
    if ([IO.Path]::IsPathRooted($expanded)) {
        return $expanded
    }

    return Join-Path $ProjectRoot $expanded
}
