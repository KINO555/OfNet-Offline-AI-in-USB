param(
    [switch]$ReportOnly,
    [switch]$ApplyRecommended,
    [switch]$FromSetup
)

$ErrorActionPreference = "Stop"

try {
    [Console]::OutputEncoding = New-Object Text.UTF8Encoding($false)
}
catch {
}

function Read-HardwareYesNo {
    param(
        [Parameter(Mandatory = $true)] [string]$Prompt,
        [bool]$DefaultYes = $true
    )

    $suffix = $(if ($DefaultYes) { "[Y/n]" } else { "[y/N]" })
    while ($true) {
        $answer = Read-Host "$Prompt $suffix"
        if ([string]::IsNullOrWhiteSpace($answer)) {
            return $DefaultYes
        }

        $value = $answer.Trim().ToLowerInvariant()
        if ($value -in @("y", "yes", "是", "好", "应用")) { return $true }
        if ($value -in @("n", "no", "否", "不", "跳过")) { return $false }
        Write-Host "请输入 Y 或 N。" -ForegroundColor Yellow
    }
}

try {
    $ScriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
    $ProjectRoot = Split-Path -Parent $ScriptRoot
    $LibRoot = Join-Path $ScriptRoot "lib"

    . (Join-Path $LibRoot "Config.ps1")
    . (Join-Path $LibRoot "FileIntegrity.ps1")
    . (Join-Path $LibRoot "Hardware.ps1")

    $config = Get-PortableConfig -ProjectRoot $ProjectRoot
    $cachePath = Expand-PortableEnvironmentPath -Path ([string]$config.model.cacheRoot)
    $hardware = Get-PortableHardwareProfile -ProjectRoot $ProjectRoot -CachePath $cachePath
    $recommended = Get-PortableRecommendedHardwareProfile -HardwareProfile $hardware

    Write-PortableHardwareReport -HardwareProfile $hardware -RecommendedProfile $recommended
    Write-Host ""
    Write-Host ("当前配置：{0}，上下文 {1}，线程 {2}，运行模式 {3}" -f $config.hardware.profile, $config.generation.ctxSize, $config.generation.threads, $config.runtime.mode)

    if ($ReportOnly) {
        exit 0
    }

    $shouldApply = $ApplyRecommended
    if (-not $ApplyRecommended) {
        $shouldApply = Read-HardwareYesNo -Prompt "是否把推荐的上下文、线程和知识库参数写入 config.json？" -DefaultYes:$true
    }
    if (-not $shouldApply) {
        Write-Host "已保留当前配置。" -ForegroundColor Yellow
        exit 0
    }

    $runtimeMode = "cpu"
    if (-not $ApplyRecommended) {
        Write-Host ""
        Write-Host "运行模式："
        Write-Host "[1] CPU：兼容性最好，陌生电脑推荐"
        $choices = [ordered]@{ "1" = "cpu" }
        $nextChoice = 2
        if (@($hardware.InstalledRuntimeModes) -contains "cuda") {
            $choices[[string]$nextChoice] = "cuda"
            Write-Host ("[{0}] CUDA：仅适合 NVIDIA 显卡，已检测到对应后端" -f $nextChoice)
            $nextChoice++
        }
        if (@($hardware.InstalledRuntimeModes) -contains "vulkan") {
            $choices[[string]$nextChoice] = "vulkan"
            Write-Host ("[{0}] Vulkan：兼容部分 NVIDIA/AMD/Intel 显卡，已检测到对应后端" -f $nextChoice)
            $nextChoice++
        }
        Write-Host "[K] 保留当前运行模式"
        $modeAnswer = Read-Host "请选择，默认 1"
        if ([string]::IsNullOrWhiteSpace($modeAnswer)) {
            $modeAnswer = "1"
        }
        $modeKey = $modeAnswer.Trim().ToUpperInvariant()
        if ($modeKey -eq "K") {
            $runtimeMode = [string]$config.runtime.mode
        }
        elseif ($choices.Contains($modeKey)) {
            $runtimeMode = [string]$choices[$modeKey]
        }
        else {
            Write-Host "选择无效，使用 CPU 模式。" -ForegroundColor Yellow
        }
    }

    $updated = Set-PortableRecommendedHardwareProfile `
        -ProjectRoot $ProjectRoot `
        -RecommendedProfile $recommended `
        -RuntimeMode $runtimeMode

    Write-Host ""
    Write-Host "配置已更新。" -ForegroundColor Green
    Write-Host ("配置档：{0}" -f $updated.hardware.profile)
    Write-Host ("上下文：{0}，输出：{1}，历史：{2}，资料注入：{3}，线程：{4}" -f $updated.generation.ctxSize, $updated.generation.maxTokens, $updated.generation.maxHistoryMessages, $updated.knowledge.maxChars, $updated.generation.threads)
    Write-Host ("运行模式：{0}" -f $updated.runtime.mode)
    if (-not $FromSetup) {
        Write-Host "重新运行 start.bat 后生效。"
    }
    exit 0
}
catch {
    Write-Host ""
    Write-Host "[错误] $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
