$ErrorActionPreference = "Stop"

$ProjectRoot = Split-Path -Parent $PSScriptRoot
$LibRoot = Join-Path $ProjectRoot "scripts\lib"

try {
    Add-Type -AssemblyName System.IO.Compression -ErrorAction SilentlyContinue
    Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
}
catch {
}

. (Join-Path $LibRoot "Config.ps1")
. (Join-Path $LibRoot "Runtime.ps1")
. (Join-Path $LibRoot "FileIntegrity.ps1")
. (Join-Path $LibRoot "Hardware.ps1")
. (Join-Path $LibRoot "Security.ps1")
. (Join-Path $LibRoot "ModelCache.ps1")
. (Join-Path $LibRoot "Gguf.ps1")
. (Join-Path $LibRoot "PortCheck.ps1")
. (Join-Path $LibRoot "ProcessManager.ps1")
. (Join-Path $LibRoot "WebConfig.ps1")
. (Join-Path $LibRoot "Preflight.ps1")
. (Join-Path $LibRoot "Ollama.ps1")
. (Join-Path $LibRoot "Download.ps1")
. (Join-Path $LibRoot "ModelCatalog.ps1")
. (Join-Path $LibRoot "RuntimePackage.ps1")
. (Join-Path $LibRoot "Knowledge.ps1")
. (Join-Path $LibRoot "Ocr.ps1")
. (Join-Path $LibRoot "DocumentExtraction.ps1")
. (Join-Path $LibRoot "OcrHttp.ps1")
. (Join-Path $LibRoot "OcrRuntime.ps1")
. (Join-Path $LibRoot "Diagnostics.ps1")

$script:Failures = 0

function Assert-Equal {
    param(
        [object]$Expected,
        [object]$Actual,
        [string]$Message
    )

    if ($Expected -ne $Actual) {
        $script:Failures++
        Write-Host "[FAIL] $Message" -ForegroundColor Red
        Write-Host "       Expected: $Expected"
        Write-Host "       Actual:   $Actual"
        return
    }

    Write-Host "[PASS] $Message" -ForegroundColor Green
}

function Assert-True {
    param(
        [bool]$Condition,
        [string]$Message
    )

    if (-not $Condition) {
        $script:Failures++
        Write-Host "[FAIL] $Message" -ForegroundColor Red
        return
    }

    Write-Host "[PASS] $Message" -ForegroundColor Green
}

function Assert-Contains {
    param(
        [object[]]$Collection,
        [object]$ExpectedItem,
        [string]$Message
    )

    if ($Collection -notcontains $ExpectedItem) {
        $script:Failures++
        Write-Host "[FAIL] $Message" -ForegroundColor Red
        Write-Host "       Missing item: $ExpectedItem"
        Write-Host "       Collection: $($Collection -join ' ')"
        return
    }

    Write-Host "[PASS] $Message" -ForegroundColor Green
}

function New-TestRoot {
    $root = Join-Path ([IO.Path]::GetTempPath()) ("portable-ai-test-" + [Guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Force -Path $root | Out-Null
    return $root
}

function Write-TestConfig {
    param(
        [string]$Root,
        [string]$Json
    )

    Set-Content -LiteralPath (Join-Path $Root "config.json") -Value $Json -Encoding UTF8
}

function New-TestWebDirectory {
    param([Parameter(Mandatory = $true)] [string]$Root)

    $webDir = Join-Path $Root "web"
    New-Item -ItemType Directory -Force -Path $webDir | Out-Null
    $index = @'
<script>
/* PORTABLE_RUNTIME_CONFIG_BEGIN */
window.PORTABLE_OFFLINE_AI_CONFIG = {};
/* PORTABLE_RUNTIME_CONFIG_END */
</script>
'@
    Set-Content -LiteralPath (Join-Path $webDir "index.html") -Value $index -Encoding ASCII
    return $webDir
}

function New-TestZipPackage {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,

        [Parameter(Mandatory = $true)]
        [hashtable]$Entries
    )

    $encoding = New-Object System.Text.UTF8Encoding $false
    $zip = [IO.Compression.ZipFile]::Open($Path, [IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($name in $Entries.Keys) {
            $entry = $zip.CreateEntry($name)
            $stream = $entry.Open()
            try {
                $writer = New-Object IO.StreamWriter($stream, $encoding)
                try {
                    $writer.Write([string]$Entries[$name])
                }
                finally {
                    $writer.Dispose()
                }
            }
            finally {
                $stream.Dispose()
            }
        }
    }
    finally {
        $zip.Dispose()
    }
}

function Test-ConfigDefaults {
    $root = New-TestRoot
    try {
        Write-TestConfig $root @'
{
  "model": {
    "file": "qwen-test.gguf"
  }
}
'@

        $config = Get-PortableConfig -ProjectRoot $root

        Assert-Equal "127.0.0.1" $config.app.host "config defaults host to localhost"
        Assert-Equal 18080 $config.app.port "config defaults port to 18080"
        Assert-Equal "auto" $config.runtime.mode "config defaults runtime mode to auto"
        Assert-Equal "manual" $config.hardware.profile "config defaults hardware profile to manual"
        Assert-Equal $true $config.security.apiKeyEnabled "config enables per-start API authentication by default"
        Assert-Equal 2048 $config.generation.ctxSize "config defaults context size for 8 GB machines"
        Assert-Equal 20 $config.generation.maxHistoryMessages "config limits chat history sent to the model"
        Assert-Equal 384 $config.generation.promptReserveTokens "config reserves context room for safe prompting"
        Assert-Equal $true $config.knowledge.autoUpdateOnStart "config auto-updates knowledge index by default"
        Assert-Equal 1600 $config.knowledge.maxChars "config keeps knowledge injection conservative by default"
        Assert-Equal 2 $config.knowledge.minScore "config filters weak knowledge matches by default"
        Assert-Equal $true $config.model.copyToLocalCache "config defaults to local model cache"
        Assert-Equal 15728640 $config.temporaryFiles.maxBytes "config allows practical offline document uploads"
        Assert-Contains @($config.temporaryFiles.allowedExtensions) ".pptx" "config allows temporary PowerPoint documents"
        Assert-Equal $true $config.documentExtraction.enabled "config enables offline document extraction"
        Assert-Equal 120000 $config.documentExtraction.maxExtractedChars "config bounds extracted document text"
        Assert-Equal 6 $config.documentExtraction.maxChunks "config limits temporary document retrieval chunks"
        Assert-Equal $true $config.documentExtraction.ocrFallbackForPdf "config enables scanned PDF OCR fallback"
        Assert-Equal $true $config.chatHistory.enabled "config enables chat history controls by default"
        Assert-Equal $false $config.chatHistory.defaultSave "config does not save chats by default"
        Assert-Equal "chats" $config.chatHistory.directory "config defaults chat history directory"
        Assert-Equal $true $config.ocr.enabled "config enables optional OCR by default"
        Assert-Equal "chi_sim+eng" $config.ocr.language "config defaults OCR language"
        Assert-Equal 20 $config.ocr.maxPdfPages "config limits PDF OCR pages by default"
        Assert-Equal 120 $config.ocr.processTimeoutSeconds "config limits OCR tool runtime by default"
        Assert-Equal "ocr\input" $config.ocr.inputPath "config defaults OCR input path"
        Assert-Equal $true $config.ocr.serviceEnabled "config enables OCR web service by default"
        Assert-Equal "127.0.0.1" $config.ocr.serviceHost "config defaults OCR service host"
        Assert-Equal 18081 $config.ocr.servicePort "config defaults OCR service port"
        Assert-Equal 5242880 $config.ocr.maxUploadBytes "config defaults OCR upload size limit"
        Assert-Contains @($config.ocr.allowedExtensions) ".png" "config allows PNG OCR uploads"
    }
    finally {
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Test-ConfigRejectsUnsafeNetworkSettings {
    $root = New-TestRoot
    try {
        Write-TestConfig $root @'
{
  "app": {
    "host": "0.0.0.0"
  },
  "model": {
    "file": "qwen-test.gguf"
  }
}
'@

        $rejected = $false
        try {
            Get-PortableConfig -ProjectRoot $root | Out-Null
        }
        catch {
            $rejected = $_.Exception.Message -like "*local-only*"
        }

        Assert-Equal $true $rejected "config rejects network-exposed app host"
    }
    finally {
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Test-RuntimeSelection {
    $root = New-TestRoot
    try {
        Write-TestConfig $root @'
{
  "runtime": {
    "mode": "auto"
  },
  "model": {
    "file": "qwen-test.gguf"
  }
}
'@

        $config = Get-PortableConfig -ProjectRoot $root
        $x64 = Resolve-PortableRuntime -ProjectRoot $root -Config $config -Is64BitOS $true
        $x86 = Resolve-PortableRuntime -ProjectRoot $root -Config $config -Is64BitOS $false

        Assert-Equal "win-x64-cpu" $x64.Name "auto runtime chooses x64 CPU on 64-bit Windows"
        Assert-Equal "win-x86-cpu" $x86.Name "auto runtime chooses x86 CPU on 32-bit Windows"
        Assert-Equal 0 $x64.GpuLayers "CPU runtime uses zero GPU layers"
    }
    finally {
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Test-RuntimeExitHints {
    $missingDllHint = Get-PortableRuntimeExitHint -ExitCode -1073741515
    $cpuHint = Get-PortableRuntimeExitHint -ExitCode -1073741795

    Assert-True ($missingDllHint -like "*Visual C++*") "runtime hint explains missing VC runtime"
    Assert-True ($cpuHint -like "*CPU*") "runtime hint explains unsupported CPU instructions"
}

function Test-RuntimeLaunchProbeAvoidsEnvironmentDictionaryCollision {
    $currentExecutable = (Get-Process -Id $PID).Path
    $runtime = [pscustomobject]@{
        ServerExe = $currentExecutable
        Directory = Split-Path -Parent $currentExecutable
    }

    $result = Test-PortableRuntimeLaunch -Runtime $runtime -TimeoutSeconds 10

    Assert-True ($null -ne $result.ExitCode) "runtime launch probe starts an absolute executable"
    Assert-True ($result.Detail -notlike "*Key in dictionary*") "runtime launch probe avoids Path and PATH collisions"
}

function Test-ModelCacheCopyAndSkip {
    $root = New-TestRoot
    try {
        $sourceDir = Join-Path $root "models"
        $cacheDir = Join-Path $root "cache"
        New-Item -ItemType Directory -Force -Path $sourceDir | Out-Null
        $source = Join-Path $sourceDir "qwen-test.gguf"
        Set-Content -LiteralPath $source -Value "model-v1" -Encoding ASCII

        $first = Ensure-PortableModelCached -SourcePath $source -CacheRoot $cacheDir
        $second = Ensure-PortableModelCached -SourcePath $source -CacheRoot $cacheDir

        Set-Content -LiteralPath $second.CachedPath -Value "model-v2" -Encoding ASCII
        $third = Ensure-PortableModelCached -SourcePath $source -CacheRoot $cacheDir

        Assert-Equal "Copied" $first.Action "missing cached model is copied"
        Assert-Equal "Skipped" $second.Action "matching cached model fingerprint is skipped"
        Assert-True (Test-Path -LiteralPath $second.CachedPath) "cached model file exists"
        Assert-Equal "Updated" $third.Action "same-size cached model with different content is replaced"
        Assert-Equal (Get-Content -Raw -LiteralPath $source) (Get-Content -Raw -LiteralPath $third.CachedPath) "replaced model cache matches source content"
        Assert-True (Test-Path -LiteralPath ($third.CachedPath + ".portable-cache.json")) "model cache fingerprint metadata is written"
    }
    finally {
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Write-TestGgufFile {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,

        [switch]$TruncateTensorData
    )

    $stream = [IO.File]::Open($Path, [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::None)
    $writer = New-Object IO.BinaryWriter($stream, [Text.Encoding]::UTF8)
    try {
        $writer.Write([Text.Encoding]::ASCII.GetBytes("GGUF"))
        $writer.Write([UInt32]3)
        $writer.Write([UInt64]1)
        $writer.Write([UInt64]0)

        $nameBytes = [Text.Encoding]::UTF8.GetBytes("test.weight")
        $writer.Write([UInt64]$nameBytes.Length)
        $writer.Write($nameBytes)
        $writer.Write([UInt32]1)
        $writer.Write([UInt64]4)
        $writer.Write([UInt32]0)
        $writer.Write([UInt64]0)

        while (($stream.Position % 32) -ne 0) {
            $writer.Write([byte]0)
        }

        if (-not $TruncateTensorData) {
            for ($i = 0; $i -lt 16; $i++) {
                $writer.Write([byte]0)
            }
        }
    }
    finally {
        $writer.Close()
    }
}

function Test-GgufIntegrityDetectsValidAndTruncatedFiles {
    $root = New-TestRoot
    try {
        $valid = Join-Path $root "valid.gguf"
        $truncated = Join-Path $root "truncated.gguf"
        Write-TestGgufFile -Path $valid
        Write-TestGgufFile -Path $truncated -TruncateTensorData

        $validResult = Test-PortableGgufIntegrity -Path $valid
        $truncatedResult = Test-PortableGgufIntegrity -Path $truncated

        Assert-Equal "Pass" $validResult.Status "valid minimal GGUF passes integrity check"
        Assert-Equal "Fail" $truncatedResult.Status "truncated GGUF fails integrity check"
        Assert-True ($truncatedResult.Detail -like "*corrupted or incomplete*") "truncated GGUF explains corruption clearly"
    }
    finally {
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Test-ServerArgumentConstruction {
    $root = New-TestRoot
    try {
        Write-TestConfig $root @'
{
  "app": {
    "host": "127.0.0.1",
    "port": 18080
  },
  "runtime": {
    "mode": "cpu"
  },
  "model": {
    "file": "qwen-test.gguf"
  },
  "generation": {
    "ctxSize": 2048,
    "threads": 4,
    "parallel": 1
  }
}
'@

        $config = Get-PortableConfig -ProjectRoot $root
        $runtime = Resolve-PortableRuntime -ProjectRoot $root -Config $config -Is64BitOS $true
        $args = Build-LlamaServerArgs -Config $config -Runtime $runtime -ModelPath "C:\Model Cache\qwen-test.gguf" -WebPath "G:\USB\web" -ApiKeyFile "C:\Temp\portable.key"

        Assert-Contains $args "--model" "server args include model flag"
        Assert-Contains $args "C:\Model Cache\qwen-test.gguf" "server args include model path with spaces"
        Assert-Contains $args "--host" "server args include host flag"
        Assert-Contains $args "18080" "server args include configured port"
        Assert-Contains $args "--path" "server args include static web path"
        Assert-Contains $args "--n-gpu-layers" "server args include GPU layer flag"
        Assert-Contains $args "0" "server args force zero GPU layers in CPU mode"
        Assert-Contains $args "--api-key-file" "server args enable per-start API authentication"
        Assert-Contains $args "C:\Temp\portable.key" "server args reference the temporary API key file"
    }
    finally {
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Test-WebRuntimeConfigGeneration {
    $root = New-TestRoot
    try {
        $webDir = New-TestWebDirectory -Root $root
        Write-TestConfig $root @'
{
  "generation": {
    "temperature": 0.25,
    "topP": 0.75,
    "maxTokens": 256,
    "ctxSize": 4096,
    "systemPrompt": "Answer in Chinese."
  },
  "model": {
    "file": "qwen-test.gguf"
  }
}
'@

        $config = Get-PortableConfig -ProjectRoot $root
        $result = Write-PortableWebRuntimeConfig -Config $config -WebPath $webDir
        $content = Get-Content -Raw -LiteralPath $result.Path -Encoding UTF8

        Assert-True (Test-Path -LiteralPath $result.Path) "web runtime config file is created"
        Assert-True ($content -like "*window.PORTABLE_OFFLINE_AI_CONFIG*") "web runtime config defines browser global"
        Assert-True ($content -like "*0.25*") "web runtime config includes temperature"
        Assert-True ($content -like "*4096*") "web runtime config includes context size"
        Assert-True ($content -like "*Answer in Chinese.*") "web runtime config includes system prompt"
        Assert-True ($content -like "*knowledgeMinScore*") "web runtime config includes knowledge score threshold"
    }
    finally {
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Test-WebRuntimeConfigIncludesModelOptionsAndTemporaryFiles {
    $root = New-TestRoot
    try {
        $webDir = New-TestWebDirectory -Root $root
        Write-TestConfig $root @'
{
  "model": {
    "file": "qwen.gguf",
    "options": [
      {
        "id": "qwen",
        "name": "Qwen test",
        "file": "qwen.gguf"
      },
      {
        "id": "deepseek",
        "name": "DeepSeek test",
        "file": "deepseek.gguf"
      }
    ]
  },
  "temporaryFiles": {
    "enabled": true,
    "maxFiles": 3,
    "maxBytes": 2048,
    "maxChars": 4096
  },
  "chatHistory": {
    "enabled": true,
    "defaultSave": true,
    "directory": "chats",
    "formats": [ "md", "json" ]
  },
  "ocr": {
    "enabled": true,
    "language": "chi_sim+eng",
    "dpi": 200,
    "inputPath": "ocr\\input",
    "outputPath": "knowledge\\raw\\ocr"
  }
}
'@

        $config = Get-PortableConfig -ProjectRoot $root
        $result = Write-PortableWebRuntimeConfig -Config $config -WebPath $webDir
        $content = Get-Content -Raw -LiteralPath $result.Path -Encoding UTF8

        Assert-True ($content -like "*modelOptions*") "web runtime config includes model options"
        Assert-True ($content -like "*DeepSeek test*") "web runtime config includes model option names"
        Assert-True ($content -like "*temporaryFiles*") "web runtime config includes temporary file settings"
        Assert-True ($content -like "*4096*") "web runtime config includes temporary max chars"
        Assert-True ($content -like "*documentExtraction*") "web runtime config includes document extraction settings"
        Assert-True ($content -like "*maxExtractedChars*") "web runtime config includes document extraction limits"
        Assert-True ($content -like "*chatHistory*") "web runtime config includes chat history settings"
        Assert-True ($content -like "*defaultSave*") "web runtime config includes chat save default"
        Assert-True ($content -like "*ocr*") "web runtime config includes OCR settings"
        Assert-True ($content -like "*chi_sim+eng*") "web runtime config includes OCR language"
        Assert-True ($content -like "*serviceUrl*") "web runtime config includes OCR service URL"
        Assert-True ($content -like "*18081*") "web runtime config includes OCR service port"
    }
    finally {
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Test-WebRuntimeConfigFiltersMissingModelOptions {
    $root = New-TestRoot
    try {
        $webDir = New-TestWebDirectory -Root $root
        $modelsDir = Join-Path $root "models"
        New-Item -ItemType Directory -Force -Path $modelsDir | Out-Null
        Write-TestGgufFile -Path (Join-Path $modelsDir "qwen.gguf")
        Write-TestGgufFile -Path (Join-Path $modelsDir "custom-7b.gguf")
        Write-TestConfig $root @'
{
  "model": {
    "file": "qwen.gguf",
    "options": [
      {
        "id": "qwen",
        "name": "Qwen test",
        "file": "qwen.gguf"
      },
      {
        "id": "deepseek",
        "name": "DeepSeek test",
        "file": "deepseek.gguf"
      }
    ]
  }
}
'@

        $config = Get-PortableConfig -ProjectRoot $root
        $result = Write-PortableWebRuntimeConfig -Config $config -WebPath $webDir -ProjectRoot $root
        $content = Get-Content -Raw -LiteralPath $result.Path -Encoding UTF8

        Assert-True ($content -like "*Qwen test*") "web runtime config keeps installed configured model"
        Assert-True ($content -notlike "*DeepSeek test*") "web runtime config hides missing configured model"
        Assert-True ($content -like "*custom-7b.gguf*") "web runtime config includes installed custom GGUF model"
    }
    finally {
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Test-PreflightReportsMissingRuntimeAndModel {
    $root = New-TestRoot
    try {
        New-Item -ItemType Directory -Force -Path (Join-Path $root "web") | Out-Null
        Write-TestConfig $root @'
{
  "model": {
    "file": "missing.gguf"
  }
}
'@

        $report = Test-PortablePreflight -ProjectRoot $root -CheckPort:$false -Is64BitOS $true
        $runtimeCheck = $report.Checks | Where-Object { $_.Name -eq "Runtime" }
        $modelCheck = $report.Checks | Where-Object { $_.Name -eq "Model" }

        Assert-Equal $false $report.Ready "preflight is not ready when required files are missing"
        Assert-Equal "Fail" $runtimeCheck.Status "preflight reports missing runtime as fail"
        Assert-Equal "Fail" $modelCheck.Status "preflight reports missing model as fail"
    }
    finally {
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Test-PortCheckAvoidsReservedHostVariable {
    $available = Test-PortablePortAvailable -HostName "127.0.0.1" -Port 0
    Assert-Equal $true $available "port check works without colliding with PowerShell Host variable"
}

function Test-OllamaModelfileBlobParsing {
    $modelfile = @'
# Modelfile generated by "ollama show"
FROM C:\Users\Student\.ollama\models\blobs\sha256-abcdef123456
TEMPLATE """{{ .Prompt }}"""
'@

    $path = Get-OllamaBlobPathFromModelfile -ModelfileText $modelfile
    Assert-Equal "C:\Users\Student\.ollama\models\blobs\sha256-abcdef123456" $path "Ollama Modelfile FROM blob path is parsed"
}

function Test-OllamaModelNameToFileName {
    $fileName = ConvertTo-PortableOllamaModelFileName -ModelName "qwen2.5:3b-instruct"
    Assert-Equal "qwen2.5-3b-instruct.gguf" $fileName "Ollama model name becomes safe GGUF file name"
}

function Test-DownloadUrlToFileName {
    $url = "https://huggingface.co/Qwen/Qwen2.5-3B-Instruct-GGUF/resolve/main/qwen2.5-3b-instruct-q4_k_m.gguf?download=true"
    $fileName = Get-PortableFileNameFromUrl -Url $url
    Assert-Equal "qwen2.5-3b-instruct-q4_k_m.gguf" $fileName "GGUF URL becomes model file name"
}

function Test-DownloadFileNameCanBeOverridden {
    $fileName = Resolve-PortableDownloadFileName -Url "https://example.test/model.gguf" -OutputFile "custom.gguf"
    Assert-Equal "custom.gguf" $fileName "explicit output file name is used"
}

function Test-GenericDownloadFileNameAllowsZip {
    $fileName = Get-PortableDownloadFileNameFromUrl -Url "https://github.com/ggml-org/llama.cpp/releases/download/b9518/llama-b9518-bin-win-cpu-x64.zip"
    Assert-Equal "llama-b9518-bin-win-cpu-x64.zip" $fileName "generic download URL allows runtime zip file name"
}

function Test-ChinaFriendlyUrlsMirrorHuggingFace {
    $urls = Get-PortableChinaFriendlyDownloadUrls -Url "https://huggingface.co/Qwen/model/resolve/main/test.gguf"
    Assert-Equal "https://hf-mirror.com/Qwen/model/resolve/main/test.gguf" $urls[0] "Hugging Face URL is mirrored first"
    Assert-Equal "https://huggingface.co/Qwen/model/resolve/main/test.gguf" $urls[1] "official Hugging Face URL remains fallback"
}

function Test-ChinaFriendlyUrlsMirrorGithub {
    $urls = Get-PortableChinaFriendlyDownloadUrls -Url "https://github.com/example/project/releases/download/v1/file.zip"
    Assert-True ($urls[0] -like "https://gh-proxy.com/*") "GitHub URL uses proxy mirror first"
    Assert-Equal "https://github.com/example/project/releases/download/v1/file.zip" $urls[-1] "official GitHub URL remains fallback"
}

function Test-ModelDownloadUrlsPreferChinaMirror {
    $option = [pscustomobject]@{
        downloadUrlChina = "https://mirror.example/model.gguf"
        downloadUrl = "https://official.example/model.gguf"
    }

    $urls = Get-PortableModelDownloadUrls -Option $option -PreferChinaMirror

    Assert-Equal "https://mirror.example/model.gguf" $urls[0] "China mirror URL is tried first"
    Assert-Equal "https://official.example/model.gguf" $urls[1] "official URL remains as fallback"
}

function Test-ConfigModelFileUpdate {
    $root = New-TestRoot
    try {
        Write-TestConfig $root @'
{
  "model": {
    "file": ""
  }
}
'@

        Set-PortableConfigModelFile -ProjectRoot $root -ModelFile "qwen-test.gguf"
        $config = Get-PortableConfig -ProjectRoot $root

        Assert-Equal "qwen-test.gguf" $config.model.file "config model.file is updated"
    }
    finally {
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Test-ModelSelectionUpdatesConfig {
    $root = New-TestRoot
    try {
        Write-TestConfig $root @'
{
  "model": {
    "file": "qwen.gguf",
    "options": [
      {
        "id": "qwen",
        "name": "Qwen test",
        "file": "qwen.gguf"
      },
      {
        "id": "deepseek",
        "name": "DeepSeek test",
        "file": "deepseek.gguf",
        "generation": {
          "temperature": 0.6,
          "topP": 0.95,
          "maxTokens": 1536
        }
      }
    ]
  },
  "generation": {
    "temperature": 0.7,
    "topP": 0.9,
    "maxTokens": 1024
  }
}
'@

        $selection = Set-PortableConfigModelSelection -ProjectRoot $root -Selection "deepseek"
        $config = Get-PortableConfig -ProjectRoot $root

        Assert-Equal "deepseek.gguf" $selection.File "model selection returns selected file"
        Assert-Equal "deepseek.gguf" $config.model.file "model selection updates config model file"
        Assert-Equal 0.6 $config.generation.temperature "model selection applies temperature"
        Assert-Equal 0.95 $config.generation.topP "model selection applies topP"
        Assert-Equal 1536 $config.generation.maxTokens "model selection applies max tokens"
    }
    finally {
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Test-LlamaCppReleaseAssetSelection {
    $json = @'
{
  "tag_name": "b9518",
  "assets": [
    {
      "name": "llama-b9518-bin-win-vulkan-x64.zip",
      "browser_download_url": "https://example.test/vulkan.zip"
    },
    {
      "name": "llama-b9518-bin-win-cpu-x64.zip",
      "browser_download_url": "https://example.test/cpu.zip"
    },
    {
      "name": "cudart-llama-bin-win-cuda-12.4-x64.zip",
      "browser_download_url": "https://example.test/cudart.zip"
    }
  ]
}
'@

    $asset = Select-LlamaCppReleaseAsset -ReleaseJson $json -Profile "win-x64-cpu"
    Assert-Equal "llama-b9518-bin-win-cpu-x64.zip" $asset.Name "latest llama.cpp CPU x64 asset is selected"
    Assert-Equal "https://example.test/cpu.zip" $asset.Url "selected asset exposes download URL"
}

function Test-LlamaCppExtractedDirectoryInstall {
    $root = New-TestRoot
    try {
        $extractRoot = Join-Path $root "extract"
        $sourceDir = Join-Path $extractRoot "package"
        $targetDir = Join-Path $root "target"
        New-Item -ItemType Directory -Force -Path $sourceDir | Out-Null
        Set-Content -LiteralPath (Join-Path $sourceDir "llama-server.exe") -Value "exe" -Encoding ASCII
        Set-Content -LiteralPath (Join-Path $sourceDir "ggml.dll") -Value "dll" -Encoding ASCII

        $found = Find-LlamaCppServerDirectory -ExtractRoot $extractRoot
        Install-LlamaCppRuntimeFiles -SourceDir $found -TargetDir $targetDir | Out-Null

        Assert-Equal $sourceDir $found "extracted llama-server.exe directory is found"
        Assert-True (Test-Path -LiteralPath (Join-Path $targetDir "llama-server.exe")) "llama-server.exe is installed"
        Assert-True (Test-Path -LiteralPath (Join-Path $targetDir "ggml.dll")) "runtime DLL is installed"
    }
    finally {
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Test-KnowledgeChineseTokenization {
    $text = (([char[]]@([char]0x77E5, [char]0x8BC6, [char]0x5E93)) -join "") + " AI PDF"
    $tokenA = ([char[]]@([char]0x77E5, [char]0x8BC6)) -join ""
    $tokenB = ([char[]]@([char]0x8BC6, [char]0x5E93)) -join ""

    $tokens = ConvertTo-KnowledgeTokens -Text $text

    Assert-Contains $tokens $tokenA "Chinese bigram token is generated"
    Assert-Contains $tokens $tokenB "Chinese overlapping bigram token is generated"
    Assert-Contains $tokens "ai" "ASCII word token is generated"
    Assert-Contains $tokens "pdf" "PDF word token is generated"
}

function Test-KnowledgeChunking {
    $text = "abcdefghijklmnopqrstuvwxyz"
    $chunks = Split-KnowledgeText -Text $text -ChunkChars 10 -OverlapChars 3

    Assert-Equal 4 $chunks.Count "knowledge text is split into overlapping chunks"
    Assert-Equal "abcdefghij" $chunks[0].Text "first chunk has expected text"
    Assert-Equal "hijklmnopq" $chunks[1].Text "second chunk starts with overlap"
}

function Test-KnowledgeIndexBuild {
    $root = New-TestRoot
    try {
        $rawDir = Join-Path $root "knowledge\raw"
        New-Item -ItemType Directory -Force -Path $rawDir | Out-Null
        New-Item -ItemType Directory -Force -Path (Join-Path $root "web") | Out-Null
        Set-Content -LiteralPath (Join-Path $rawDir "note.txt") -Value "portable offline ai knowledge base test content" -Encoding UTF8
        Set-Content -LiteralPath (Join-Path $rawDir "lesson.md") -Value "# Lesson`nChinese retrieval works with markdown content." -Encoding UTF8

        $result = Build-PortableKnowledgeIndex -ProjectRoot $root -ChunkChars 80 -OverlapChars 10
        $index = Get-Content -Raw -LiteralPath $result.IndexPath -Encoding UTF8 | ConvertFrom-Json

        Assert-True (Test-Path -LiteralPath $result.IndexPath) "root knowledge index is created"
        Assert-True (Test-Path -LiteralPath $result.WebIndexPath) "web knowledge index is created"
        Assert-Equal 2 $index.documents.Count "two knowledge documents are indexed"
        Assert-True ($index.chunks.Count -ge 2) "knowledge chunks are indexed"
        Assert-Equal 3 $index.version "knowledge index uses compact v3 format"
        Assert-True ($null -ne $index.invertedIndex) "knowledge index includes inverted search postings"
        Assert-True ($null -eq $index.chunks[0].PSObject.Properties["tokens"]) "knowledge chunks do not repeat token arrays"

        $cacheText = Get-ChildItem -LiteralPath (Join-Path $root "knowledge\text\cache") -Filter "*.txt" -File | Select-Object -First 1
        $fixedTime = (Get-Date).ToUniversalTime().AddDays(-1)
        $cacheText.LastWriteTimeUtc = $fixedTime
        Build-PortableKnowledgeIndex -ProjectRoot $root -ChunkChars 80 -OverlapChars 10 | Out-Null
        $cacheText = Get-Item -LiteralPath $cacheText.FullName
        Assert-Equal $fixedTime.ToString("o") $cacheText.LastWriteTimeUtc.ToString("o") "unchanged document extraction cache is reused"
    }
    finally {
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Test-KnowledgeIndexAutoUpdateDetection {
    $root = New-TestRoot
    try {
        $rawDir = Join-Path $root "knowledge\raw"
        New-Item -ItemType Directory -Force -Path $rawDir | Out-Null
        New-Item -ItemType Directory -Force -Path (Join-Path $root "web") | Out-Null
        $note = Join-Path $rawDir "note.txt"
        Set-Content -LiteralPath $note -Value "auto knowledge index test" -Encoding UTF8

        $missing = Test-PortableKnowledgeIndexStale -ProjectRoot $root
        $built = Update-PortableKnowledgeIndexIfNeeded -ProjectRoot $root -ChunkChars 80 -OverlapChars 10
        $fresh = Test-PortableKnowledgeIndexStale -ProjectRoot $root

        $newNote = Join-Path $rawDir "new-note.md"
        Set-Content -LiteralPath $newNote -Value "# new note" -Encoding UTF8
        (Get-Item -LiteralPath $newNote).LastWriteTimeUtc = (Get-Date).ToUniversalTime().AddMinutes(1)
        $changed = Test-PortableKnowledgeIndexStale -ProjectRoot $root

        Assert-Equal $true $missing.ShouldBuild "knowledge index is stale when index files are missing"
        Assert-Equal "Built" $built.Action "knowledge auto-update builds missing index"
        Assert-Equal $false $fresh.ShouldBuild "knowledge index is fresh immediately after build"
        Assert-Equal $true $changed.ShouldBuild "knowledge index is stale when raw files are newer"
    }
    finally {
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Test-KnowledgeIndexDetectsRemovedFiles {
    $root = New-TestRoot
    try {
        $rawDir = Join-Path $root "knowledge\raw"
        New-Item -ItemType Directory -Force -Path $rawDir | Out-Null
        New-Item -ItemType Directory -Force -Path (Join-Path $root "web") | Out-Null
        $note = Join-Path $rawDir "private-note.txt"
        Set-Content -LiteralPath $note -Value "private knowledge that must be removed" -Encoding UTF8

        $built = Build-PortableKnowledgeIndex -ProjectRoot $root -ChunkChars 80 -OverlapChars 10
        Remove-Item -LiteralPath $note -Force
        $stale = Test-PortableKnowledgeIndexStale -ProjectRoot $root
        $updated = Update-PortableKnowledgeIndexIfNeeded -ProjectRoot $root -ChunkChars 80 -OverlapChars 10
        $index = Get-Content -Raw -LiteralPath $built.IndexPath -Encoding UTF8 | ConvertFrom-Json

        Assert-Equal $true $stale.ShouldBuild "knowledge index is stale when a source file is removed"
        Assert-Equal "Built" $updated.Action "knowledge index rebuilds after source deletion"
        Assert-Equal 0 @($index.documents).Count "removed knowledge content is cleared from the index"
        Assert-Equal 0 @($index.sourceFiles).Count "removed knowledge source is cleared from the manifest"
    }
    finally {
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Test-KnowledgeStructuredDocumentExtraction {
    $root = New-TestRoot
    try {
        $rawDir = Join-Path $root "knowledge\raw"
        New-Item -ItemType Directory -Force -Path $rawDir | Out-Null
        New-Item -ItemType Directory -Force -Path (Join-Path $root "web") | Out-Null

        $docxPath = Join-Path $rawDir "class-note.docx"
        New-TestZipPackage -Path $docxPath -Entries @{
            "word/document.xml" = @'
<?xml version="1.0" encoding="UTF-8"?>
<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
  <w:body>
    <w:p><w:r><w:t>Word offline extraction works</w:t></w:r></w:p>
    <w:p><w:r><w:t>Student document content</w:t></w:r></w:p>
  </w:body>
</w:document>
'@
        }

        $pptxPath = Join-Path $rawDir "lesson-slide.pptx"
        New-TestZipPackage -Path $pptxPath -Entries @{
            "ppt/slides/slide1.xml" = @'
<?xml version="1.0" encoding="UTF-8"?>
<p:sld xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">
  <p:cSld><p:spTree><p:sp><p:txBody><a:p><a:r><a:t>Slide offline extraction works</a:t></a:r></a:p></p:txBody></p:sp></p:spTree></p:cSld>
</p:sld>
'@
            "ppt/notesSlides/notesSlide1.xml" = @'
<?xml version="1.0" encoding="UTF-8"?>
<p:notes xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">
  <a:p><a:r><a:t>Teacher speaker note</a:t></a:r></a:p>
</p:notes>
'@
        }

        $xlsxPath = Join-Path $rawDir "scores.xlsx"
        New-TestZipPackage -Path $xlsxPath -Entries @{
            "xl/sharedStrings.xml" = @'
<?xml version="1.0" encoding="UTF-8"?>
<sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
  <si><t>Student Name</t></si>
  <si><t>Score</t></si>
</sst>
'@
            "xl/worksheets/sheet1.xml" = @'
<?xml version="1.0" encoding="UTF-8"?>
<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
  <sheetData>
    <row><c t="s"><v>0</v></c><c t="s"><v>1</v></c></row>
    <row><c t="inlineStr"><is><t>Zhang San</t></is></c><c><v>95</v></c></row>
  </sheetData>
</worksheet>
'@
        }

        $csvPath = Join-Path $rawDir "table.csv"
        Set-Content -LiteralPath $csvPath -Value "name,topic`nLi Hua,portable csv extraction" -Encoding UTF8

        $docxText = Get-KnowledgeDocumentText -ProjectRoot $root -File (Get-Item -LiteralPath $docxPath)
        $pptxText = Get-KnowledgeDocumentText -ProjectRoot $root -File (Get-Item -LiteralPath $pptxPath)
        $xlsxText = Get-KnowledgeDocumentText -ProjectRoot $root -File (Get-Item -LiteralPath $xlsxPath)
        $csvText = Get-KnowledgeDocumentText -ProjectRoot $root -File (Get-Item -LiteralPath $csvPath)
        $result = Build-PortableKnowledgeIndex -ProjectRoot $root -ChunkChars 200 -OverlapChars 20
        $index = Get-Content -Raw -LiteralPath $result.IndexPath -Encoding UTF8 | ConvertFrom-Json

        Assert-True ($docxText -like "*Word offline extraction works*") "docx text is extracted without Office"
        Assert-True ($pptxText -like "*Slide offline extraction works*") "pptx text is extracted without Office"
        Assert-True ($pptxText -like "*[Slide 1]*" -and $pptxText -like "*Teacher speaker note*") "pptx extraction preserves slide numbers and speaker notes"
        Assert-True ($xlsxText -like "*Student Name*" -and $xlsxText -like "*95*") "xlsx text is extracted without Excel"
        Assert-True ($xlsxText -like "*[Sheet 1]*") "xlsx extraction preserves worksheet boundaries"
        Assert-True ($csvText -like "*portable csv extraction*") "csv text is extracted"
        Assert-Equal 4 $index.documents.Count "structured knowledge documents are indexed"
        Assert-Equal 0 $index.errors.Count "structured knowledge documents have no index errors"
    }
    finally {
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Test-OcrToolDetectionReportsMissingTools {
    $root = New-TestRoot
    try {
        $report = Test-PortableOcrTools -ProjectRoot $root -RequirePdfTools:$true
        $tesseract = $report.Checks | Where-Object { $_.Name -eq "Tesseract" }
        $tessdata = $report.Checks | Where-Object { $_.Name -eq "Tessdata" }
        $pdftoppm = $report.Checks | Where-Object { $_.Name -eq "Pdftoppm" }

        Assert-Equal $false $report.Ready "OCR report is not ready when tools are missing"
        Assert-Equal "Fail" $tesseract.Status "OCR report marks missing tesseract as fail"
        Assert-Equal "Fail" $tessdata.Status "OCR report marks missing tessdata as fail"
        Assert-Equal "Fail" $pdftoppm.Status "OCR report marks missing pdftoppm as fail"
    }
    finally {
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Test-OcrOutputPathGeneration {
    $root = New-TestRoot
    try {
        $inputRoot = Join-Path $root "ocr\input"
        $source = Join-Path $inputRoot "class-a\chapter.scan.png"
        $secondSource = Join-Path $inputRoot "class-b\chapter.scan.png"
        $outputRoot = Join-Path $root "knowledge\raw\ocr"
        $path = Resolve-PortableOcrOutputPath -SourcePath $source -OutputRoot $outputRoot -InputRoot $inputRoot
        $secondPath = Resolve-PortableOcrOutputPath -SourcePath $secondSource -OutputRoot $outputRoot -InputRoot $inputRoot

        Assert-True ((Split-Path -Leaf $path) -like "chapter.scan.png-*.ocr.txt") "OCR output path includes source type and identity"
        Assert-True ($path -ne $secondPath) "same-named OCR files in different folders do not overwrite each other"
    }
    finally {
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Test-OcrServiceUrlGeneration {
    $config = [pscustomobject]@{
        ocr = [pscustomobject]@{
            serviceHost = "127.0.0.1"
            servicePort = 19081
        }
    }

    $url = Get-PortableOcrServiceUrl -Config $config

    Assert-Equal "http://127.0.0.1:19081" $url "OCR service URL is generated from config"
}

function Test-TemporaryDocumentUploadValidationAndExtraction {
    $root = New-TestRoot
    try {
        Write-TestConfig $root '{ "model": { "file": "test.gguf" } }'
        $config = Get-PortableConfig -ProjectRoot $root
        $docxPath = Join-Path $root "temporary-note.docx"
        New-TestZipPackage -Path $docxPath -Entries @{
            "[Content_Types].xml" = '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types" />'
            "word/document.xml" = '<w:document xmlns:w="urn:test"><w:body><w:p><w:r><w:t>Offline Word attachment works</w:t></w:r></w:p></w:body></w:document>'
        }

        $docxBytes = [IO.File]::ReadAllBytes($docxPath)
        $beforeTemp = @(Get-ChildItem -LiteralPath ([IO.Path]::GetTempPath()) -Directory -Filter "portable-ai-document-*" -ErrorAction SilentlyContinue | ForEach-Object FullName)
        $result = Invoke-PortableDocumentUpload `
            -ProjectRoot $root `
            -Config $config `
            -FileName "temporary-note.docx" `
            -DataBase64 ([Convert]::ToBase64String($docxBytes))
        $afterTemp = @(Get-ChildItem -LiteralPath ([IO.Path]::GetTempPath()) -Directory -Filter "portable-ai-document-*" -ErrorAction SilentlyContinue | ForEach-Object FullName)

        Assert-Equal $true (Test-PortableDocumentUploadExtension -Config $config -FileName "slides.PPTX") "document upload accepts configured PowerPoint extension"
        Assert-Equal $false (Test-PortableDocumentUploadExtension -Config $config -FileName "legacy.doc") "document upload rejects unsupported legacy Office files"
        Assert-Equal $true (Test-PortableDocumentUploadSignature -FileName "temporary-note.docx" -Bytes $docxBytes) "document upload accepts a ZIP-based Office signature"
        Assert-Equal $false (Test-PortableDocumentUploadSignature -FileName "fake.docx" -Bytes ([Text.Encoding]::UTF8.GetBytes("not a zip"))) "document upload rejects a disguised Office file"
        Assert-Equal "docx" $result.Extractor "temporary Word document uses the offline DOCX extractor"
        Assert-True ($result.Text -like "*Offline Word attachment works*") "temporary Word document text is extracted"
        Assert-Equal $beforeTemp.Count $afterTemp.Count "temporary document extraction cleans its working directory"
    }
    finally {
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Test-TemporaryDocumentGb18030TextDetection {
    $root = New-TestRoot
    try {
        Write-TestConfig $root '{ "model": { "file": "test.gguf" } }'
        $config = Get-PortableConfig -ProjectRoot $root
        $sample = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String("5Lit5paH57yW56CB5rWL6K+V"))
        $bytes = [Text.Encoding]::GetEncoding(54936).GetBytes($sample)
        $result = Invoke-PortableDocumentUpload `
            -ProjectRoot $root `
            -Config $config `
            -FileName "gb18030-note.txt" `
            -DataBase64 ([Convert]::ToBase64String($bytes))

        Assert-Equal "GB18030" $result.Encoding "temporary text detects common Chinese GB18030 encoding"
        Assert-Equal $sample $result.Text "temporary GB18030 text is decoded without mojibake"
    }
    finally {
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Test-LocalToolsAuthenticationAndCapabilities {
    $root = New-TestRoot
    try {
        Write-TestConfig $root '{ "model": { "file": "test.gguf" } }'
        $config = Get-PortableConfig -ProjectRoot $root
        $request = [pscustomobject]@{
            Method = "GET"
            Path = "/health"
            Headers = @{}
            Body = ""
        }
        $unauthorized = Invoke-PortableOcrHttpRequest -Request $request -ProjectRoot $root -Config $config -ApiKey "session-secret"
        $request.Headers["x-portable-token"] = "session-secret"
        $authorized = Invoke-PortableOcrHttpRequest -Request $request -ProjectRoot $root -Config $config -ApiKey "session-secret"

        Assert-Equal 401 $unauthorized.StatusCode "local document service rejects a missing session token"
        Assert-Equal 200 $authorized.StatusCode "local document service accepts the current session token"
        Assert-Equal "portable-local-tools" $authorized.Body.service "local document service exposes the v0.4 service identity"
        Assert-Equal 2 $authorized.Body.protocolVersion "local document service exposes protocol version 2"
        Assert-Equal $true $authorized.Body.documentReady "structured document extraction works without OCR tools"
        Assert-Equal $false $authorized.Body.ocrReady "health separates missing OCR tools from document extraction"
    }
    finally {
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Test-OcrServerParamBlockIsFirstStatement {
    $scriptPath = Join-Path $ProjectRoot "scripts\Start-OcrServer.ps1"
    $firstStatement = Get-Content -LiteralPath $scriptPath |
        Where-Object { -not [string]::IsNullOrWhiteSpace($_) -and $_.TrimStart() -notlike "#*" } |
        Select-Object -First 1

    Assert-Equal "param(" $firstStatement.Trim() "OCR server script starts with a PowerShell param block"
}

function Test-OcrUploadExtensionValidation {
    $config = [pscustomobject]@{
        ocr = [pscustomobject]@{
            allowedExtensions = @(".png", ".jpg", ".pdf")
        }
    }

    Assert-Equal $true (Test-PortableOcrUploadExtension -Config $config -FileName "scan.PNG") "OCR upload validation accepts configured extension"
    Assert-Equal $false (Test-PortableOcrUploadExtension -Config $config -FileName "notes.txt") "OCR upload validation rejects unsupported extension"
}

function Test-OcrUploadSignatureValidation {
    $png = [byte[]](137, 80, 78, 71, 13, 10, 26, 10, 0)
    $fakePng = [Text.Encoding]::UTF8.GetBytes("not an image")
    $pdf = [Text.Encoding]::ASCII.GetBytes("%PDF-1.7")

    Assert-Equal $true (Test-PortableOcrUploadSignature -FileName "scan.png" -Bytes $png) "OCR signature validation accepts PNG data"
    Assert-Equal $false (Test-PortableOcrUploadSignature -FileName "scan.png" -Bytes $fakePng) "OCR signature validation rejects disguised image data"
    Assert-Equal $true (Test-PortableOcrUploadSignature -FileName "scan.pdf" -Bytes $pdf) "OCR signature validation accepts PDF data"
}

function Test-OcrRequestRejectsUnknownOrigin {
    $config = [pscustomobject]@{
        app = [pscustomobject]@{ host = "127.0.0.1"; port = 18080 }
    }
    $request = [pscustomobject]@{
        Method = "POST"
        Path = "/ocr"
        Headers = @{ origin = "https://example.test" }
        Body = "{}"
    }

    $response = Invoke-PortableOcrHttpRequest -Request $request -ProjectRoot "C:\portable-ai-test" -Config $config
    Assert-Equal 403 $response.StatusCode "OCR service rejects requests from another web origin"
}

function Test-OcrRuntimeExecutableDirectoryDiscovery {
    $root = New-TestRoot
    try {
        $binDir = Join-Path $root "package\Library\bin"
        New-Item -ItemType Directory -Force -Path $binDir | Out-Null
        Set-Content -LiteralPath (Join-Path $binDir "pdftoppm.exe") -Value "exe" -Encoding ASCII

        $found = Find-PortableOcrExecutableDirectory -SearchRoot $root -ExecutableName "pdftoppm.exe"

        Assert-Equal $binDir $found "OCR runtime executable directory is found recursively"
    }
    finally {
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Test-OcrRuntimeZipInstallCopiesExecutableDirectory {
    $root = New-TestRoot
    try {
        $zipPath = Join-Path $root "poppler.zip"
        $targetDir = Join-Path $root "tools\poppler"
        New-TestZipPackage -Path $zipPath -Entries @{
            "Release/Library/bin/pdftoppm.exe" = "pdftoppm"
            "Release/Library/bin/pdftotext.exe" = "pdftotext"
            "Release/Library/bin/poppler.dll" = "dll"
        }

        $result = Install-PortableOcrZipRuntime -ZipPath $zipPath -TargetDir $targetDir -ExecutableName "pdftoppm.exe"

        Assert-True (Test-Path -LiteralPath (Join-Path $targetDir "pdftoppm.exe") -PathType Leaf) "OCR zip install copies pdftoppm"
        Assert-True (Test-Path -LiteralPath (Join-Path $targetDir "pdftotext.exe") -PathType Leaf) "OCR zip install copies sibling pdftotext"
        Assert-Equal $targetDir $result.TargetDir "OCR zip install returns target directory"
    }
    finally {
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Test-OcrTessdataDownloadUrls {
    $urls = Get-PortableOcrTessdataDownloadUrls

    Assert-True ($urls.ContainsKey("eng")) "OCR tessdata URL list includes English"
    Assert-True ($urls.ContainsKey("chi_sim")) "OCR tessdata URL list includes simplified Chinese"
    Assert-True ((@($urls["chi_sim"]) -join " ") -like "*chi_sim.traineddata*") "OCR simplified Chinese URL points to traineddata"
}

function Test-PopplerWindowsReleaseAssetSelection {
    $json = @'
{
  "assets": [
    {
      "name": "notes.txt",
      "browser_download_url": "https://example.test/notes.txt"
    },
    {
      "name": "Release-24.08.0-0.zip",
      "browser_download_url": "https://example.test/poppler.zip"
    }
  ]
}
'@

    $asset = Select-PopplerWindowsReleaseAsset -ReleaseJson $json

    Assert-Equal "Release-24.08.0-0.zip" $asset.Name "Poppler release zip asset is selected"
    Assert-Equal "https://example.test/poppler.zip" $asset.Url "Poppler release zip URL is returned"
}

function Test-PopplerWindowsReleaseHtmlFallbackSelection {
    $html = @'
<html>
  <body>
    <a href="/oschwartz10612/poppler-windows/releases/tag/v26.02.0-0">Release 26.02.0-0</a>
    <a href="/oschwartz10612/poppler-windows/releases/tag/v25.12.0-0">Release 25.12.0-0</a>
  </body>
</html>
'@

    $asset = Select-PopplerWindowsReleaseAssetFromHtml -ReleasesHtml $html

    Assert-Equal "Release-26.02.0-0.zip" $asset.Name "Poppler release zip asset is inferred from releases HTML"
    Assert-Equal "https://github.com/oschwartz10612/poppler-windows/releases/download/v26.02.0-0/Release-26.02.0-0.zip" $asset.Url "Poppler release zip URL is inferred from releases HTML"
}

function New-TestHardwareProfile {
    param(
        [double]$MemoryGB,
        [bool]$Is64BitOS = $true,
        [int]$LogicalProcessors = 8
    )

    return [pscustomobject]@{
        TotalMemoryGB = $MemoryGB
        TotalMemoryBytes = [int64]($MemoryGB * 1GB)
        AvailableMemoryGB = [Math]::Max(0, $MemoryGB - 2)
        AvailableMemoryBytes = [int64]([Math]::Max(0, $MemoryGB - 2) * 1GB)
        Is64BitOS = $Is64BitOS
        LogicalProcessors = $LogicalProcessors
    }
}

function Test-HardwareProfileRecommendations {
    $x86 = Get-PortableRecommendedHardwareProfile -HardwareProfile (New-TestHardwareProfile -MemoryGB 4 -Is64BitOS:$false -LogicalProcessors 2)
    $small = Get-PortableRecommendedHardwareProfile -HardwareProfile (New-TestHardwareProfile -MemoryGB 8)
    $balanced = Get-PortableRecommendedHardwareProfile -HardwareProfile (New-TestHardwareProfile -MemoryGB 16)
    $large = Get-PortableRecommendedHardwareProfile -HardwareProfile (New-TestHardwareProfile -MemoryGB 32 -LogicalProcessors 16)

    Assert-Equal "legacy-32bit" $x86.Id "32-bit Windows receives the experimental small profile"
    Assert-Equal 1024 $x86.CtxSize "32-bit profile keeps context small"
    Assert-Equal "stable-8gb" $small.Id "8 GB Windows receives the stable profile"
    Assert-Equal 2048 $small.CtxSize "8 GB profile uses a conservative context"
    Assert-Equal "balanced-16gb" $balanced.Id "16 GB Windows receives the balanced profile"
    Assert-Equal 4096 $balanced.CtxSize "16 GB profile uses a medium context"
    Assert-Equal "large-32gb" $large.Id "32 GB Windows receives the long-context profile"
    Assert-Equal 8192 $large.CtxSize "32 GB profile uses a larger context"
}

function Test-HardwareProfileConfigApplication {
    $root = New-TestRoot
    try {
        Write-TestConfig $root '{ "model": { "file": "test.gguf" } }'
        $recommended = Get-PortableRecommendedHardwareProfile -HardwareProfile (New-TestHardwareProfile -MemoryGB 16)
        $updated = Set-PortableRecommendedHardwareProfile -ProjectRoot $root -RecommendedProfile $recommended -RuntimeMode "cpu"

        Assert-Equal "balanced-16gb" $updated.hardware.profile "hardware profile id is saved"
        Assert-Equal 4096 $updated.generation.ctxSize "hardware recommendation updates context"
        Assert-Equal 2000 $updated.knowledge.maxChars "hardware recommendation updates knowledge injection"
        Assert-Equal "cpu" $updated.runtime.mode "hardware recommendation can select compatibility runtime"
    }
    finally {
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Test-GgufIntegrityCacheAndModelInventory {
    $root = New-TestRoot
    try {
        $modelsDir = Join-Path $root "models"
        New-Item -ItemType Directory -Force -Path $modelsDir | Out-Null
        $modelPath = Join-Path $modelsDir "custom.gguf"
        Write-TestGgufFile -Path $modelPath
        Write-TestConfig $root '{ "model": { "file": "custom.gguf" } }'

        $first = Test-PortableGgufIntegrityCached -Path $modelPath
        $second = Test-PortableGgufIntegrityCached -Path $modelPath
        $config = Get-PortableConfig -ProjectRoot $root
        $inventory = @(Get-PortableInstalledModelInventory -ProjectRoot $root -Config $config -HardwareProfile (New-TestHardwareProfile -MemoryGB 8))
        $selection = Set-PortableConfigModelSelection -ProjectRoot $root -Selection "custom.gguf"

        Assert-Equal "Pass" $first.Status "first GGUF cached check validates the file"
        Assert-Equal "Pass" $second.Status "second GGUF cached check reuses a matching fingerprint"
        Assert-True (Test-Path -LiteralPath ($modelPath + ".portable-gguf.json")) "GGUF validation sidecar is written"
        Assert-Equal 1 $inventory.Count "model inventory scans installed custom GGUF files"
        Assert-Equal $true $inventory[0].Configured "model inventory marks the configured file"
        Assert-Equal "Pass" $inventory[0].IntegrityStatus "model inventory exposes GGUF integrity"
        Assert-Equal "custom.gguf" $selection.File "custom installed GGUF can be selected without a catalog entry"
    }
    finally {
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Test-SessionSecurityAndWebConfig {
    $root = New-TestRoot
    try {
        $webDir = New-TestWebDirectory -Root $root
        Write-TestConfig $root '{ "model": { "file": "test.gguf" } }'
        $security = New-PortableSessionSecurityContext -ProjectRoot $root -Enabled:$true
        $config = Get-PortableConfig -ProjectRoot $root
        $config.generation.systemPrompt = '</script><script>alert("test")</script>'
        $hardware = New-TestHardwareProfile -MemoryGB 16
        $recommended = Get-PortableRecommendedHardwareProfile -HardwareProfile $hardware
        $web = Write-PortableWebRuntimeConfig -Config $config -WebPath $webDir -ApiKey $security.ApiKey -SecurityEnabled:$true -HardwareProfile $hardware -RecommendedHardwareProfile $recommended
        $content = Get-Content -Raw -LiteralPath $web.Path -Encoding UTF8
        $indexContent = Get-Content -Raw -LiteralPath (Join-Path $webDir "index.html") -Encoding UTF8

        Assert-Equal 64 $security.ApiKey.Length "session API key has 256 bits of random hex data"
        Assert-True (Test-Path -LiteralPath $security.ApiKeyFile) "session API key file is created outside the project"
        Assert-True ($content -like "*$($security.ApiKey)*") "web runtime receives the current session API key"
        Assert-True ($content -like '*"securityEnabled":true*') "web runtime marks API protection enabled"
        Assert-True ($content -like '*hardware*') "web runtime includes a hardware profile summary"
        Assert-True ($indexContent -like "*$($security.ApiKey)*") "web index bootstraps protected static assets with the current key"
        Assert-True ($indexContent -notlike '*</script><script>alert*') "embedded runtime config escapes script-closing prompt text"
        Assert-True ($indexContent -like '*\u003c/script\u003e*') "embedded runtime config uses HTML-safe JavaScript escapes"

        Clear-PortableWebRuntimeApiKey -WebPath $webDir
        Clear-PortableSessionSecurityContext -ProjectRoot $root
        $cleared = Get-Content -Raw -LiteralPath $web.Path -Encoding UTF8
        $clearedIndex = Get-Content -Raw -LiteralPath (Join-Path $webDir "index.html") -Encoding UTF8
        Assert-True ($cleared -notlike "*$($security.ApiKey)*") "web runtime API key is cleared on stop"
        Assert-True ($clearedIndex -notlike "*$($security.ApiKey)*") "web index API key is cleared on stop"
        Assert-Equal $false (Test-Path -LiteralPath $security.ApiKeyFile) "temporary API key file is removed on stop"
    }
    finally {
        Clear-PortableSessionSecurityContext -ProjectRoot $root
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Test-DiagnosticSanitizer {
    $root = New-TestRoot
    try {
        $secret = "abc123-secret-key"
        $text = "root=$root user=$env:USERPROFILE --api-key $secret Authorization: Bearer $secret `"apiKey`":`"$secret`""
        $sanitized = Protect-PortableDiagnosticText -Text $text -ProjectRoot $root

        Assert-True ($sanitized -notlike "*$root*") "diagnostics replace the project path"
        Assert-True ($sanitized -notlike "*$secret*") "diagnostics redact API credentials"
        Assert-True ($sanitized -like "*[PROJECT_ROOT]*") "diagnostics retain a useful project placeholder"
    }
    finally {
        Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Write-Host "Running PortableOfflineAI tests..."
Test-ConfigDefaults
Test-ConfigRejectsUnsafeNetworkSettings
Test-RuntimeSelection
Test-RuntimeExitHints
Test-RuntimeLaunchProbeAvoidsEnvironmentDictionaryCollision
Test-ModelCacheCopyAndSkip
Test-GgufIntegrityDetectsValidAndTruncatedFiles
Test-ServerArgumentConstruction
Test-WebRuntimeConfigGeneration
Test-WebRuntimeConfigIncludesModelOptionsAndTemporaryFiles
Test-WebRuntimeConfigFiltersMissingModelOptions
Test-PreflightReportsMissingRuntimeAndModel
Test-PortCheckAvoidsReservedHostVariable
Test-OllamaModelfileBlobParsing
Test-OllamaModelNameToFileName
Test-DownloadUrlToFileName
Test-DownloadFileNameCanBeOverridden
Test-GenericDownloadFileNameAllowsZip
Test-ChinaFriendlyUrlsMirrorHuggingFace
Test-ChinaFriendlyUrlsMirrorGithub
Test-ModelDownloadUrlsPreferChinaMirror
Test-ConfigModelFileUpdate
Test-ModelSelectionUpdatesConfig
Test-LlamaCppReleaseAssetSelection
Test-LlamaCppExtractedDirectoryInstall
Test-KnowledgeChineseTokenization
Test-KnowledgeChunking
Test-KnowledgeIndexBuild
Test-KnowledgeIndexAutoUpdateDetection
Test-KnowledgeIndexDetectsRemovedFiles
Test-KnowledgeStructuredDocumentExtraction
Test-OcrToolDetectionReportsMissingTools
Test-OcrOutputPathGeneration
Test-OcrServiceUrlGeneration
Test-TemporaryDocumentUploadValidationAndExtraction
Test-TemporaryDocumentGb18030TextDetection
Test-LocalToolsAuthenticationAndCapabilities
Test-OcrServerParamBlockIsFirstStatement
Test-OcrUploadExtensionValidation
Test-OcrUploadSignatureValidation
Test-OcrRequestRejectsUnknownOrigin
Test-OcrRuntimeExecutableDirectoryDiscovery
Test-OcrRuntimeZipInstallCopiesExecutableDirectory
Test-OcrTessdataDownloadUrls
Test-PopplerWindowsReleaseAssetSelection
Test-PopplerWindowsReleaseHtmlFallbackSelection
Test-HardwareProfileRecommendations
Test-HardwareProfileConfigApplication
Test-GgufIntegrityCacheAndModelInventory
Test-SessionSecurityAndWebConfig
Test-DiagnosticSanitizer

if ($script:Failures -gt 0) {
    throw "$script:Failures test(s) failed."
}

Write-Host "All PortableOfflineAI tests passed."
