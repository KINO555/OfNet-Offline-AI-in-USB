$ErrorActionPreference = "Stop"

try {
    [Console]::OutputEncoding = New-Object Text.UTF8Encoding($false)
}
catch {
}

$stageRoot = ""

try {
    $ScriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
    $ProjectRoot = Split-Path -Parent $ScriptRoot
    $LibRoot = Join-Path $ScriptRoot "lib"

    . (Join-Path $LibRoot "Config.ps1")
    . (Join-Path $LibRoot "FileIntegrity.ps1")
    . (Join-Path $LibRoot "Runtime.ps1")
    . (Join-Path $LibRoot "ModelCache.ps1")
    . (Join-Path $LibRoot "Gguf.ps1")
    . (Join-Path $LibRoot "Hardware.ps1")
    . (Join-Path $LibRoot "ModelCatalog.ps1")
    . (Join-Path $LibRoot "PortCheck.ps1")
    . (Join-Path $LibRoot "Preflight.ps1")
    . (Join-Path $LibRoot "Diagnostics.ps1")

    Add-Type -AssemblyName System.IO.Compression -ErrorAction SilentlyContinue
    Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue

    $timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
    $suffix = [Guid]::NewGuid().ToString("N").Substring(0, 6)
    $bundleName = "PortableOfflineAI-diagnostics-$timestamp-$suffix"
    $stageRoot = Join-Path ([IO.Path]::GetTempPath()) $bundleName
    $outputRoot = Join-Path $ProjectRoot "diagnostics"
    $zipPath = Join-Path $outputRoot ($bundleName + ".zip")
    New-Item -ItemType Directory -Force -Path $stageRoot, $outputRoot | Out-Null

    $config = Get-PortableConfig -ProjectRoot $ProjectRoot
    $hardware = Get-PortableHardwareProfile -ProjectRoot $ProjectRoot -CachePath (Expand-PortableEnvironmentPath -Path ([string]$config.model.cacheRoot))
    $recommended = Get-PortableRecommendedHardwareProfile -HardwareProfile $hardware
    $inventory = @(Get-PortableInstalledModelInventory -ProjectRoot $ProjectRoot -Config $config -HardwareProfile $hardware)
    $preflight = Test-PortablePreflight -ProjectRoot $ProjectRoot -CheckPort:$false
    $portOwners = @(Get-PortableDiagnosticPortOwners -Ports @([int]$config.app.port, [int]$config.ocr.servicePort) -ProjectRoot $ProjectRoot)

    $versionPath = Join-Path $ProjectRoot "VERSION"
    $version = $(if (Test-Path -LiteralPath $versionPath -PathType Leaf) { (Get-Content -Raw -LiteralPath $versionPath).Trim() } else { "unknown" })
    $summary = @(
        "Portable Offline AI sanitized diagnostics",
        "Generated: $(Get-Date -Format s)",
        "Version: $version",
        "Project: [PROJECT_ROOT]",
        "",
        "Privacy: chats, knowledge documents, OCR inputs, frontend logs and model contents are not included.",
        "Review this archive before sharing it publicly.",
        "",
        "Hardware recommendation: $($recommended.Name)",
        "Preflight ready: $($preflight.Ready)",
        "Installed GGUF models: $($inventory.Count)"
    ) -join "`r`n"
    Set-PortableAtomicTextFile -Path (Join-Path $stageRoot "README.txt") -Value $summary

    $configCopy = ($config | ConvertTo-Json -Depth 30 | ConvertFrom-Json)
    if ($null -ne $configCopy.generation) {
        $promptLength = ([string]$configCopy.generation.systemPrompt).Length
        $configCopy.generation.systemPrompt = "[REDACTED system prompt, $promptLength characters]"
    }
    $configText = Protect-PortableDiagnosticText -Text ($configCopy | ConvertTo-Json -Depth 30) -ProjectRoot $ProjectRoot
    Set-PortableAtomicTextFile -Path (Join-Path $stageRoot "config-sanitized.json") -Value $configText

    $hardwareReport = [ordered]@{
        Hardware = $hardware
        Recommendation = $recommended
    } | ConvertTo-Json -Depth 10
    Set-PortableAtomicTextFile -Path (Join-Path $stageRoot "hardware.json") -Value (Protect-PortableDiagnosticText -Text $hardwareReport -ProjectRoot $ProjectRoot)

    $modelReport = @($inventory | Select-Object Name, File, SizeGB, ContextSize, EstimatedMemoryGB, IntegrityStatus, FitStatus, FitLabel, CacheStatus, Configured) | ConvertTo-Json -Depth 6
    Set-PortableAtomicTextFile -Path (Join-Path $stageRoot "models.json") -Value (Protect-PortableDiagnosticText -Text $modelReport -ProjectRoot $ProjectRoot)

    $preflightText = $preflight | ConvertTo-Json -Depth 8
    Set-PortableAtomicTextFile -Path (Join-Path $stageRoot "preflight.json") -Value (Protect-PortableDiagnosticText -Text $preflightText -ProjectRoot $ProjectRoot)
    Set-PortableAtomicTextFile -Path (Join-Path $stageRoot "ports.json") -Value (Protect-PortableDiagnosticText -Text ($portOwners | ConvertTo-Json -Depth 6) -ProjectRoot $ProjectRoot)

    $logsRoot = Join-Path $ProjectRoot "logs"
    $logsOutput = Join-Path $stageRoot "logs"
    New-Item -ItemType Directory -Force -Path $logsOutput | Out-Null
    foreach ($logName in @("startup.log", "backend.error.log", "backend.log", "ocr.error.log", "ocr.log")) {
        $tail = Get-PortableDiagnosticLogTail -Path (Join-Path $logsRoot $logName) -Lines 220 -ProjectRoot $ProjectRoot
        Set-PortableAtomicTextFile -Path (Join-Path $logsOutput $logName) -Value $tail
    }

    [IO.Compression.ZipFile]::CreateFromDirectory($stageRoot, $zipPath, [IO.Compression.CompressionLevel]::Optimal, $false)
    Write-Host ""
    Write-Host "脱敏诊断包已生成：" -ForegroundColor Green
    Write-Host $zipPath
    Write-Host "其中不包含聊天记录、知识库原文、OCR 输入、模型内容或临时 API 密钥。"
    Write-Host "公开发送前仍建议打开压缩包快速检查一次。"
    exit 0
}
catch {
    Write-Host ""
    Write-Host "[错误] 诊断包生成失败：$($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
finally {
    if (-not [string]::IsNullOrWhiteSpace($stageRoot) -and (Test-Path -LiteralPath $stageRoot -PathType Container)) {
        $resolvedStageRoot = [IO.Path]::GetFullPath($stageRoot).TrimEnd([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar)
        $resolvedTempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar)
        $expectedPrefix = $resolvedTempRoot + [IO.Path]::DirectorySeparatorChar
        $stageName = Split-Path -Leaf $resolvedStageRoot
        if ($resolvedStageRoot.StartsWith($expectedPrefix, [StringComparison]::OrdinalIgnoreCase) -and
            $stageName.StartsWith("PortableOfflineAI-diagnostics-", [StringComparison]::OrdinalIgnoreCase)) {
            Remove-Item -LiteralPath $resolvedStageRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}
