function ConvertTo-PortableAsciiJavaScript {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Text
    )

    $builder = New-Object Text.StringBuilder
    foreach ($ch in $Text.ToCharArray()) {
        $code = [int][char]$ch
        if ($code -eq 60) {
            [void]$builder.Append("\u003c")
        }
        elseif ($code -eq 62) {
            [void]$builder.Append("\u003e")
        }
        elseif ($code -eq 38) {
            [void]$builder.Append("\u0026")
        }
        elseif ($code -gt 127) {
            [void]$builder.Append(("\u{0:x4}" -f $code))
        }
        else {
            [void]$builder.Append($ch)
        }
    }

    return $builder.ToString()
}

function Write-PortableWebRuntimeConfig {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Config,

        [Parameter(Mandatory = $true)]
        [string]$WebPath,

        [string]$ProjectRoot = "",

        [string]$ApiKey = "",

        [bool]$SecurityEnabled = $false,

        [AllowNull()]
        [object]$HardwareProfile = $null,

        [AllowNull()]
        [object]$RecommendedHardwareProfile = $null,
        [string]$RuntimeMode = ""
    )

    if (-not (Test-Path -LiteralPath $WebPath)) {
        throw "Web directory not found: $WebPath"
    }

    $modelLabel = [string]$Config.model.file
    if ([string]::IsNullOrWhiteSpace($modelLabel)) {
        $modelLabel = "local-model"
    }

    $installedModelFiles = @()
    $installedInventory = @()
    if (-not [string]::IsNullOrWhiteSpace($ProjectRoot)) {
        $modelsDir = Join-Path $ProjectRoot "models"
        if (Test-Path -LiteralPath $modelsDir -PathType Container) {
            $inventoryCommand = Get-Command Get-PortableInstalledModelInventory -ErrorAction SilentlyContinue
            if ($null -ne $inventoryCommand) {
                $installedInventory = @(Get-PortableInstalledModelInventory -ProjectRoot $ProjectRoot -Config $Config -HardwareProfile $HardwareProfile)
                $installedModelFiles = @($installedInventory | Where-Object { $_.IntegrityStatus -ne "Fail" } | ForEach-Object { $_.File })
            }
            else {
                $installedModelFiles = @(
                    Get-ChildItem -LiteralPath $modelsDir -Filter "*.gguf" -File |
                        Where-Object {
                            $integrityCommand = Get-Command Test-PortableGgufIntegrity -ErrorAction SilentlyContinue
                            if ($null -eq $integrityCommand) {
                                $true
                            }
                            else {
                                $checkCommand = Get-Command Test-PortableGgufIntegrityCached -ErrorAction SilentlyContinue
                                $check = $(if ($null -ne $checkCommand) { Test-PortableGgufIntegrityCached -Path $_.FullName } else { Test-PortableGgufIntegrity -Path $_.FullName })
                                ($check.Status -ne "Fail")
                            }
                        } |
                        ForEach-Object { $_.Name }
                )
            }
        }
    }

    $installedLookup = @{}
    foreach ($file in $installedModelFiles) {
        $installedLookup[[string]$file] = $true
    }

    $allModelOptions = @()
    $optionsProperty = $Config.model.PSObject.Properties | Where-Object { $_.Name -eq "options" } | Select-Object -First 1
    if ($null -ne $optionsProperty -and $null -ne $optionsProperty.Value) {
        $allModelOptions = @(
            $optionsProperty.Value | ForEach-Object {
                [ordered]@{
                    id = [string]$_.id
                    name = [string]$_.name
                    file = [string]$_.file
                }
            }
        )
    }

    $modelOptions = @()
    foreach ($option in $allModelOptions) {
        $file = [string]$option.file
        if ([string]::IsNullOrWhiteSpace($ProjectRoot) -or $installedLookup.ContainsKey($file)) {
            $modelOptions += $option
        }
    }

    $knownOptionFiles = @{}
    foreach ($option in $allModelOptions) {
        if (-not [string]::IsNullOrWhiteSpace([string]$option.file)) {
            $knownOptionFiles[[string]$option.file] = $true
        }
    }

    foreach ($file in $installedModelFiles) {
        if (-not $knownOptionFiles.ContainsKey($file)) {
            $modelOptions += [ordered]@{
                id = [IO.Path]::GetFileNameWithoutExtension($file)
                name = [IO.Path]::GetFileNameWithoutExtension($file)
                file = [string]$file
            }
        }
    }

    foreach ($option in $modelOptions) {
        $inventoryItem = $installedInventory | Where-Object { $_.File -eq [string]$option.file } | Select-Object -First 1
        if ($null -ne $inventoryItem) {
            $option["sizeGB"] = [double]$inventoryItem.SizeGB
            $option["estimatedMemoryGB"] = [double]$inventoryItem.EstimatedMemoryGB
            $option["fitStatus"] = [string]$inventoryItem.FitStatus
            $option["fitLabel"] = [string]$inventoryItem.FitLabel
        }
    }

    if ($modelOptions.Count -eq 0 -and -not [string]::IsNullOrWhiteSpace($modelLabel)) {
        $modelOptions = @(
            [ordered]@{
                id = [IO.Path]::GetFileNameWithoutExtension($modelLabel)
                name = $modelLabel
                file = $modelLabel
            }
        )
    }

    $activeModelName = $modelLabel
    foreach ($option in $modelOptions) {
        if ($option.file -eq $modelLabel) {
            $activeModelName = $option.name
            break
        }
    }

    $hardwareSummary = $null
    if ($null -ne $HardwareProfile) {
        $hardwareSummary = [ordered]@{
            is64BitOS = [bool]$HardwareProfile.Is64BitOS
            totalMemoryGB = [double]$HardwareProfile.TotalMemoryGB
            logicalProcessors = [int]$HardwareProfile.LogicalProcessors
            profileId = $(if ($null -ne $RecommendedHardwareProfile) { [string]$RecommendedHardwareProfile.Id } else { "" })
            profileName = $(if ($null -ne $RecommendedHardwareProfile) { [string]$RecommendedHardwareProfile.Name } else { "" })
        }
    }

    $runtimeConfig = [ordered]@{
        apiPath = "/v1/chat/completions"
        apiKey = $ApiKey
        securityEnabled = ($SecurityEnabled -and -not [string]::IsNullOrWhiteSpace($ApiKey))
        model = $modelLabel
        activeModelName = $activeModelName
        modelOptions = $modelOptions
        systemPrompt = [string]$Config.generation.systemPrompt
        temperature = [double]$Config.generation.temperature
        topP = [double]$Config.generation.topP
        maxTokens = [int]$Config.generation.maxTokens
        ctxSize = [int]$Config.generation.ctxSize
        parallel = [int]$Config.generation.parallel
        runtimeMode = $RuntimeMode
        maxHistoryMessages = [int]$Config.generation.maxHistoryMessages
        promptReserveTokens = [int]$Config.generation.promptReserveTokens
        knowledgeEnabled = [bool]$Config.knowledge.enabled
        knowledgeMaxChunks = [int]$Config.knowledge.maxChunks
        knowledgeMaxChars = [int]$Config.knowledge.maxChars
        knowledgeMinScore = [int]$Config.knowledge.minScore
        hardware = $hardwareSummary
        temporaryFiles = [ordered]@{
            enabled = [bool]$Config.temporaryFiles.enabled
            maxFiles = [int]$Config.temporaryFiles.maxFiles
            maxBytes = [int]$Config.temporaryFiles.maxBytes
            maxChars = [int]$Config.temporaryFiles.maxChars
            allowedExtensions = @($Config.temporaryFiles.allowedExtensions)
        }
        documentExtraction = [ordered]@{
            enabled = [bool]$Config.documentExtraction.enabled
            serviceUrl = ("http://{0}:{1}" -f ([string]$Config.ocr.serviceHost), ([int]$Config.ocr.servicePort))
            maxUploadBytes = [int]$Config.documentExtraction.maxUploadBytes
            maxExtractedChars = [int]$Config.documentExtraction.maxExtractedChars
            chunkChars = [int]$Config.documentExtraction.chunkChars
            overlapChars = [int]$Config.documentExtraction.overlapChars
            maxChunks = [int]$Config.documentExtraction.maxChunks
            ocrFallbackForPdf = [bool]$Config.documentExtraction.ocrFallbackForPdf
            allowedExtensions = @($Config.documentExtraction.allowedExtensions)
        }
        chatHistory = [ordered]@{
            enabled = [bool]$Config.chatHistory.enabled
            defaultSave = [bool]$Config.chatHistory.defaultSave
            directory = [string]$Config.chatHistory.directory
            formats = @($Config.chatHistory.formats)
        }
        ocr = [ordered]@{
            enabled = [bool]$Config.ocr.enabled
            language = [string]$Config.ocr.language
            dpi = [int]$Config.ocr.dpi
            maxPdfPages = [int]$Config.ocr.maxPdfPages
            processTimeoutSeconds = [int]$Config.ocr.processTimeoutSeconds
            inputPath = [string]$Config.ocr.inputPath
            outputPath = [string]$Config.ocr.outputPath
            serviceEnabled = [bool]$Config.ocr.serviceEnabled
            serviceHost = [string]$Config.ocr.serviceHost
            servicePort = [int]$Config.ocr.servicePort
            serviceUrl = ("http://{0}:{1}" -f ([string]$Config.ocr.serviceHost), ([int]$Config.ocr.servicePort))
            maxUploadBytes = [int]$Config.ocr.maxUploadBytes
            maxChars = [int]$Config.ocr.maxChars
            allowedExtensions = @($Config.ocr.allowedExtensions)
        }
    }

    $json = $runtimeConfig | ConvertTo-Json -Depth 4 -Compress
    $safeJson = ConvertTo-PortableAsciiJavaScript -Text $json
    $content = "window.PORTABLE_OFFLINE_AI_CONFIG = $safeJson;`r`n"
    $path = Join-Path $WebPath "runtime-config.js"

    $atomicWriter = Get-Command Set-PortableAtomicTextFile -ErrorAction SilentlyContinue
    if ($null -ne $atomicWriter) {
        Set-PortableAtomicTextFile -Path $path -Value $content
    }
    else {
        Set-Content -LiteralPath $path -Value $content -Encoding ASCII
    }

    $indexPath = Join-Path $WebPath "index.html"
    if (-not (Test-Path -LiteralPath $indexPath -PathType Leaf)) {
        throw "Web index file not found: $indexPath"
    }
    $indexContent = [IO.File]::ReadAllText($indexPath, [Text.Encoding]::UTF8)
    $startMarker = "/* PORTABLE_RUNTIME_CONFIG_BEGIN */"
    $endMarker = "/* PORTABLE_RUNTIME_CONFIG_END */"
    $startIndex = $indexContent.IndexOf($startMarker, [StringComparison]::Ordinal)
    $endIndex = $indexContent.IndexOf($endMarker, [StringComparison]::Ordinal)
    if ($startIndex -lt 0 -or $endIndex -le $startIndex) {
        throw "Web index runtime config markers are missing."
    }
    $replacement = $startMarker + "`r`n    window.PORTABLE_OFFLINE_AI_CONFIG = $safeJson;`r`n    " + $endMarker
    $indexContent = $indexContent.Substring(0, $startIndex) + $replacement + $indexContent.Substring($endIndex + $endMarker.Length)
    if ($null -ne $atomicWriter) {
        Set-PortableAtomicTextFile -Path $indexPath -Value $indexContent
    }
    else {
        Set-Content -LiteralPath $indexPath -Value $indexContent -Encoding UTF8
    }

    return [pscustomobject]@{
        Path = $path
        IndexPath = $indexPath
        Model = $modelLabel
    }
}

function Clear-PortableWebRuntimeApiKey {
    param(
        [Parameter(Mandatory = $true)]
        [string]$WebPath
    )

    foreach ($fileName in @("runtime-config.js", "index.html")) {
        $path = Join-Path $WebPath $fileName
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
        $atomicWriter = Get-Command Set-PortableAtomicTextFile -ErrorAction SilentlyContinue
        if ($null -ne $atomicWriter) {
            Set-PortableAtomicTextFile -Path $path -Value $content
        }
        else {
            Set-Content -LiteralPath $path -Value $content -Encoding ASCII
        }
    }
}
