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
    . (Join-Path $LibRoot "FileIntegrity.ps1")
    . (Join-Path $LibRoot "Gguf.ps1")
    . (Join-Path $LibRoot "Hardware.ps1")
    . (Join-Path $LibRoot "ModelCatalog.ps1")
    . (Join-Path $LibRoot "PortCheck.ps1")

    $config = Get-PortableConfig -ProjectRoot $ProjectRoot
    if (-not (Test-PortablePortAvailable -HostName ([string]$config.app.host) -Port ([int]$config.app.port))) {
        throw "AI 服务仍在运行。请先双击 stop.bat，再切换模型。"
    }

    $hardware = Get-PortableHardwareProfile -ProjectRoot $ProjectRoot
    $inventory = @(Get-PortableInstalledModelInventory -ProjectRoot $ProjectRoot -Config $config -HardwareProfile $hardware)

    Write-Host ""
    Write-Host "Portable Offline AI 模型管理" -ForegroundColor Cyan
    Write-Host "----------------------------"
    Write-Host ("本机：{0} 位 Windows / {1:N1} GB 内存" -f $(if ($hardware.Is64BitOS) { 64 } else { 32 }), $hardware.TotalMemoryGB)
    Write-Host ("当前配置：{0}" -f $config.model.file)
    Write-Host ""

    if ($inventory.Count -eq 0) {
        Write-Host "_internal\models 中没有通过扫描的 GGUF 文件。" -ForegroundColor Yellow
        Write-Host "请运行 setup.bat 下载推荐模型，或把任意 .gguf 文件放入 _internal\models。"
        exit 1
    }

    for ($i = 0; $i -lt $inventory.Count; $i++) {
        $model = $inventory[$i]
        $mark = $(if ($model.Configured) { "*" } else { " " })
        $integrityColor = $(if ($model.IntegrityStatus -eq "Fail") { "Red" } elseif ($model.IntegrityStatus -eq "Warn") { "Yellow" } else { "Green" })
        Write-Host ("[{0}] {1} {2}" -f ($i + 1), $mark, $model.Name)
        Write-Host ("    文件 {0:N2} GB | 估算内存 {1:N1} GB | {2} | {3}" -f $model.SizeGB, $model.EstimatedMemoryGB, $model.FitLabel, $model.CacheStatus)
        Write-Host ("    GGUF：{0} | 上下文建议值：{1}" -f $model.IntegrityStatus, $model.ContextSize) -ForegroundColor $integrityColor
        Write-Host ("    {0}" -f $model.File)
    }

    Write-Host ""
    Write-Host "* 表示下次启动会使用的模型。估算内存包含模型、上下文和后端开销，仅用于选型。"
    $answer = Read-Host "请选择模型编号；直接回车取消"
    if ([string]::IsNullOrWhiteSpace($answer)) {
        Write-Host "已取消。"
        exit 0
    }

    $number = 0
    if (-not [int]::TryParse($answer, [ref]$number) -or $number -lt 1 -or $number -gt $inventory.Count) {
        throw "模型编号无效：$answer"
    }

    $selected = $inventory[$number - 1]
    if ($selected.IntegrityStatus -eq "Fail") {
        throw "所选 GGUF 文件不完整或已损坏：$($selected.IntegrityDetail)"
    }
    if ($selected.FitStatus -eq "TooLarge") {
        Write-Host ""
        Write-Host "该模型不适合这台电脑，可能启动失败或严重使用虚拟内存。" -ForegroundColor Red
        Write-Host $selected.FitDetail
        $confirmation = Read-Host "如仍要选择，请输入 YES"
        if ($confirmation -ne "YES") {
            Write-Host "已取消。"
            exit 0
        }
    }
    elseif ($selected.FitStatus -eq "Tight") {
        Write-Host "提示：该模型在本机内存可能偏紧，建议先关闭大型软件。" -ForegroundColor Yellow
    }

    $result = Set-PortableConfigModelSelection -ProjectRoot $ProjectRoot -Selection ([string]$selected.File)
    Write-Host ""
    Write-Host "下次启动模型已更新：" -ForegroundColor Green
    Write-Host $result.Name
    Write-Host $result.File
    Write-Host "请双击 start.bat 启动。"
    exit 0
}
catch {
    Write-Host ""
    Write-Host "[错误] $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
