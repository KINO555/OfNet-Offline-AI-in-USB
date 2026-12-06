param(
    [ValidateSet("", "source", "setup", "portable")]
    [string]$Mode = "",

    [string]$Version = ""
)

$ErrorActionPreference = "Stop"

try {
    [Console]::OutputEncoding = New-Object Text.UTF8Encoding($false)
}
catch {
}

try {
    $ScriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
    $InternalRoot = Split-Path -Parent $ScriptRoot
    $ProjectRoot = $InternalRoot
    if ((Split-Path -Leaf $InternalRoot) -eq "_internal") {
        $ProjectRoot = Split-Path -Parent $InternalRoot
    }
    if ([string]::IsNullOrWhiteSpace($Version)) {
        $versionPath = Join-Path $InternalRoot "VERSION"
        $Version = $(if (Test-Path -LiteralPath $versionPath -PathType Leaf) { (Get-Content -Raw -LiteralPath $versionPath).Trim() } else { "v0.4.0" })
    }

    if (-not (Test-Path -LiteralPath (Join-Path $ProjectRoot "LICENSE") -PathType Leaf)) {
        Write-Host ""
        Write-Host "[WARN] 项目根目录还没有 LICENSE。公开发布 GitHub 仓库前，请先选择项目许可证。" -ForegroundColor Yellow
        Write-Host "       第三方许可检查见 _internal\docs\THIRD_PARTY_NOTICES.md"
    }

    function Read-ReleaseMode {
        Write-Host ""
        Write-Host "Ofnet 发布打包" -ForegroundColor Cyan
        Write-Host "--------------------------------"
        Write-Host "[1] 源代码包 source"
        Write-Host "    体积小，上传/传输快。朋友需要运行 setup.bat 自行下载 runtime 和模型。"
        Write-Host ""
        Write-Host "[2] 已安装完整包 portable"
        Write-Host "    包含模型、推理组件和 OCR 工具。解压后双击 Ofnet.exe。"
        Write-Host "    仍会排除 logs、downloads、chats 和你的本地知识库原文，避免泄露个人内容。"
        Write-Host "[3] 首次设置包 setup"
        Write-Host "    自带 Ofnet.exe 和 CPU 运行时。用户解压后可在窗口中选择并下载模型。"
        Write-Host ""

        while ($true) {
            $answer = Read-Host "请选择 1、2 或 3，默认 1"
            if ([string]::IsNullOrWhiteSpace($answer)) {
                return "source"
            }
            $value = $answer.Trim().ToLowerInvariant()
            if ($value -in @("1", "source", "s")) {
                return "source"
            }
            if ($value -in @("2", "portable", "p", "full")) {
                return "portable"
            }
            if ($value -in @("3", "setup")) {
                return "setup"
            }
            Write-Host "请输入 1、2 或 3。" -ForegroundColor Yellow
        }
    }

    if ([string]::IsNullOrWhiteSpace($Mode)) {
        $Mode = Read-ReleaseMode
    }

    if ($Mode -eq "portable") {
        Write-Host ""
        Write-Host "完整包会比较大，取决于 _internal\models 里的 GGUF 模型。" -ForegroundColor Yellow
        $modelDir = Join-Path $InternalRoot "models"
        if (Test-Path -LiteralPath $modelDir -PathType Container) {
            $models = @(Get-ChildItem -LiteralPath $modelDir -Filter "*.gguf" -File -ErrorAction SilentlyContinue)
            foreach ($model in $models) {
                Write-Host ("- {0:N2} GB  {1}" -f ($model.Length / 1GB), $model.Name)
            }
            if ($models.Count -eq 0) {
                Write-Host "没有检测到 GGUF 模型。完整包可能仍然需要朋友运行 setup.bat 下载模型。" -ForegroundColor Yellow
            }
        }
    }

    $packageScript = Join-Path $ScriptRoot "Package-PortableOfflineAI.ps1"
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $packageScript -Mode $Mode -Version $Version
    $exitCode = $LASTEXITCODE
    if ($exitCode -ne 0) {
        exit $exitCode
    }

    $zipPath = Join-Path (Join-Path $InternalRoot "dist") ("Ofnet-$Version-$Mode.zip")
    if (Test-Path -LiteralPath $zipPath -PathType Leaf) {
        $zip = Get-Item -LiteralPath $zipPath
        Write-Host ""
        Write-Host "发布包已生成：" -ForegroundColor Green
        Write-Host $zip.FullName
        Write-Host ("大小：{0:N2} GB" -f ($zip.Length / 1GB))
    }
}
catch {
    Write-Host "[ERROR] $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
