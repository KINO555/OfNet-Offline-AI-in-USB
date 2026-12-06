param(
    [switch]$SkipOptional
)

$ErrorActionPreference = "Stop"

try {
    [Console]::OutputEncoding = New-Object Text.UTF8Encoding($false)
}
catch {
}

$ScriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$ProjectRoot = Split-Path -Parent $ScriptRoot
$DisplayRoot = $ProjectRoot
if ((Split-Path -Leaf $ProjectRoot) -eq "_internal") {
    $DisplayRoot = Split-Path -Parent $ProjectRoot
}
$LibRoot = Join-Path $ScriptRoot "lib"

. (Join-Path $LibRoot "Config.ps1")
. (Join-Path $LibRoot "Download.ps1")
. (Join-Path $LibRoot "Gguf.ps1")
. (Join-Path $LibRoot "ModelCatalog.ps1")
. (Join-Path $LibRoot "FileIntegrity.ps1")
. (Join-Path $LibRoot "Ocr.ps1")

function Write-SetupSection {
    param([string]$Title)

    Write-Host ""
    Write-Host $Title -ForegroundColor Cyan
    Write-Host ("-" * $Title.Length) -ForegroundColor DarkCyan
}

function Read-SetupYesNo {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Prompt,

        [bool]$DefaultYes = $true
    )

    $suffix = "[Y/n]"
    if (-not $DefaultYes) {
        $suffix = "[y/N]"
    }

    while ($true) {
        $answer = Read-Host "$Prompt $suffix"
        if ([string]::IsNullOrWhiteSpace($answer)) {
            return $DefaultYes
        }

        $value = $answer.Trim().ToLowerInvariant()
        if ($value -in @("y", "yes", "是", "对", "好", "安装")) {
            return $true
        }
        if ($value -in @("n", "no", "否", "不", "跳过")) {
            return $false
        }

        Write-Host "请输入 Y 或 N。" -ForegroundColor Yellow
    }
}

function Invoke-PortableSetupScript {
    param(
        [Parameter(Mandatory = $true)]
        [string]$RelativePath,

        [string[]]$Arguments = @()
    )

    $scriptPath = Join-Path $ProjectRoot $RelativePath
    if (-not (Test-Path -LiteralPath $scriptPath -PathType Leaf)) {
        throw "找不到脚本：$RelativePath"
    }

    $powershellArgs = @(
        "-NoProfile",
        "-ExecutionPolicy",
        "Bypass",
        "-File",
        $scriptPath
    ) + $Arguments

    & powershell.exe @powershellArgs
    return $LASTEXITCODE
}

function Test-SetupRuntimeReady {
    param([string]$Profile)

    $serverPath = Join-Path $ProjectRoot (Join-Path "runtime\llama.cpp\$Profile" "llama-server.exe")
    return Test-Path -LiteralPath $serverPath -PathType Leaf
}

function Invoke-SetupHardwareStep {
    Write-SetupSection "1. 推荐：检测电脑并生成稳定配置"
    Write-Host "读取 Windows 位数、内存、CPU 和显卡信息，只在本机处理，不会联网。"
    Write-Host "向导会给出上下文、线程和知识库注入量建议，写入前由你确认。"
    $code = Invoke-PortableSetupScript -RelativePath "scripts\Configure-PortableOfflineAI.ps1" -Arguments @("-FromSetup")
    if ($code -ne 0) {
        Write-Host "硬件配置没有完成；仍可继续安装，项目会保留当前保守参数。" -ForegroundColor Yellow
    }
}

function Get-SetupModelFiles {
    $modelsDir = Join-Path $ProjectRoot "models"
    if (-not (Test-Path -LiteralPath $modelsDir -PathType Container)) {
        return @()
    }

    return @(Get-ChildItem -LiteralPath $modelsDir -Filter "*.gguf" -File -ErrorAction SilentlyContinue)
}

function Get-SetupModelHint {
    param([object]$Option)

    $name = [string]$Option.name
    $file = [string]$Option.file
    if ($name -like "*Qwen*" -or $file -like "*qwen2.5-3b*") {
        return "约 2.1GB，8GB 内存电脑优先推荐，中文能力好，速度更稳。"
    }
    if ($name -like "*DeepSeek*" -or $file -like "*DeepSeek*") {
        return "约 3.6GB，更聪明但更慢，建议 16GB 或更强电脑。"
    }

    return "自定义模型，建议优先选择 Q4_K_M / Q4_K_XL 这类量化 GGUF。"
}

function Install-SetupModelOption {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Config,

        [Parameter(Mandatory = $true)]
        [object]$Option
    )

    $modelsDir = Join-Path $ProjectRoot "models"
    New-Item -ItemType Directory -Force -Path $modelsDir | Out-Null

    $fileName = [string]$Option.file
    $destination = Join-Path $modelsDir $fileName
    if (Test-Path -LiteralPath $destination -PathType Leaf) {
        Write-Host "模型已存在，跳过下载：" -ForegroundColor Yellow
        Write-Host $destination
    }
    else {
        $urls = Get-PortableModelDownloadUrls -Option $Option -PreferChinaMirror
        Write-Host "开始下载模型。会优先尝试国内可访问镜像，再尝试官方地址。"
        $usedUrl = Save-PortableModelFromUrls -Urls $urls -DestinationPath $destination
        Assert-PortableGgufIntegrity -Path $destination -Label "Downloaded model" | Out-Null
        Write-Host "模型下载完成：" -ForegroundColor Green
        Write-Host $destination
        Write-Host "实际使用地址：$usedUrl"
    }

    Set-PortableConfigModelSelection -ProjectRoot $ProjectRoot -Selection ([string]$Option.id) | Out-Null
    Write-Host "已把 config.json 当前模型设置为：$fileName" -ForegroundColor Green
}

function Install-SetupCustomModel {
    $url = Read-Host "请粘贴 GGUF 下载链接"
    if ([string]::IsNullOrWhiteSpace($url)) {
        Write-Host "没有输入链接，已跳过自定义模型。" -ForegroundColor Yellow
        return
    }

    $outputFile = Read-Host "保存文件名，可直接回车自动从 URL 推断"
    $fileName = Resolve-PortableDownloadFileName -Url $url -OutputFile $outputFile
    $modelsDir = Join-Path $ProjectRoot "models"
    $destination = Join-Path $modelsDir $fileName
    New-Item -ItemType Directory -Force -Path $modelsDir | Out-Null

    $urls = Get-PortableChinaFriendlyDownloadUrls -Url $url
    Save-PortableModelFromUrls -Urls $urls -DestinationPath $destination | Out-Null
    Assert-PortableGgufIntegrity -Path $destination -Label "Downloaded model" | Out-Null
    Set-PortableConfigModelFile -ProjectRoot $ProjectRoot -ModelFile $fileName
    Write-Host "自定义模型已准备完成并写入 config.json：$fileName" -ForegroundColor Green
}

function Invoke-SetupRuntimeStep {
    Write-SetupSection "2. 必需：准备 llama.cpp 推理运行时"
    Write-Host "这是本地大模型真正运行的后端程序。默认使用 CPU 版，兼容陌生电脑最好。"
    Write-Host "会先查找你已经放好的 llama.cpp Windows zip；找不到时才联网下载。"
    Write-Host "国内环境建议：把 llama.cpp zip 放到项目根目录或 downloads\runtime。"

    $profile = "win-x64-cpu"
    if (-not [Environment]::Is64BitOperatingSystem) {
        $profile = "win-x86-cpu"
    }

    if (Test-SetupRuntimeReady -Profile $profile) {
        Write-Host "运行时已存在，跳过：runtime\llama.cpp\$profile" -ForegroundColor Green
        return
    }

    if ($profile -eq "win-x86-cpu") {
        Write-Host "检测到 32 位 Windows。" -ForegroundColor Yellow
        Write-Host "llama.cpp 官方常见发布包主要是 64 位；32 位需要你提供可用的 32 位 Windows zip。"
        $localX86Zip = Find-SetupLocalZip -Patterns @(
            "*llama*win*x86*.zip",
            "*llama*win*32*.zip",
            "*llama*.zip"
        )
        if (-not [string]::IsNullOrWhiteSpace($localX86Zip)) {
            Write-Host "找到本地 32 位/通用 runtime zip：$localX86Zip" -ForegroundColor Green
            $url = $localX86Zip
        }
        else {
            $url = Read-Host "如已有 32 位 runtime zip 本地路径或下载链接，请粘贴；直接回车则跳过"
        }
        if ([string]::IsNullOrWhiteSpace($url)) {
            Write-Host "已跳过 32 位 runtime 自动安装。请手动放入 runtime\llama.cpp\win-x86-cpu。" -ForegroundColor Yellow
            return
        }

        $code = Invoke-PortableSetupScript -RelativePath "scripts\Prepare-LlamaCppRuntime.ps1" -Arguments @("-Profile", $profile, "-RuntimeZipUrl", $url)
        if ($code -ne 0) {
            Write-Host "runtime 准备失败，请查看上方错误。" -ForegroundColor Red
        }
        return
    }

    $runtimeArgs = @("-Profile", $profile)
    $localRuntimeZip = Find-SetupLocalZip -Patterns @(
        "*llama*win*cpu*x64*.zip",
        "*llama*win*x64*.zip",
        "*llama*.zip"
    )
    if (-not [string]::IsNullOrWhiteSpace($localRuntimeZip)) {
        Write-Host "找到本地 runtime zip：$localRuntimeZip" -ForegroundColor Green
        $runtimeArgs += @("-RuntimeZipUrl", $localRuntimeZip)
    }

    $code = Invoke-PortableSetupScript -RelativePath "scripts\Prepare-LlamaCppRuntime.ps1" -Arguments $runtimeArgs
    if ($code -ne 0) {
        Write-Host "runtime 准备失败。可以稍后重试，或把 llama.cpp Windows zip 手动解压到 runtime\llama.cpp\$profile。" -ForegroundColor Red
    }
}

function Invoke-SetupModelStep {
    Write-SetupSection "3. 必需：准备 GGUF 模型"
    Write-Host "至少需要一个 .gguf 模型。下载会优先使用 config.json 里的 downloadUrlChina，例如 hf-mirror.com。"

    $existingModels = Get-SetupModelFiles
    if ($existingModels.Count -gt 0) {
        Write-Host "已检测到模型：" -ForegroundColor Green
        foreach ($model in $existingModels) {
            Write-Host ("- {0:N1} GB  {1}" -f ($model.Length / 1GB), $model.Name)
        }
        if (-not (Read-SetupYesNo -Prompt "是否还要继续下载/切换模型？" -DefaultYes:$false)) {
            return
        }
    }

    $config = Get-PortableConfig -ProjectRoot $ProjectRoot
    $options = Get-PortableModelDownloadOptions -Config $config
    if ($options.Count -eq 0) {
        Write-Host "config.json 中没有推荐模型下载项。" -ForegroundColor Yellow
        Install-SetupCustomModel
        return
    }

    Write-Host ""
    for ($i = 0; $i -lt $options.Count; $i++) {
        $option = $options[$i]
        Write-Host ("[{0}] {1}" -f ($i + 1), $option.name)
        Write-Host ("    文件：{0}" -f $option.file)
        Write-Host ("    建议：{0}" -f (Get-SetupModelHint -Option $option))
    }
    Write-Host "[A] 两个推荐模型都下载"
    Write-Host "[C] 粘贴自定义 GGUF 链接"
    Write-Host "[S] 跳过"
    Write-Host ""

    $answer = Read-Host "请选择模型，默认 1"
    if ([string]::IsNullOrWhiteSpace($answer)) {
        $answer = "1"
    }

    $value = $answer.Trim().ToUpperInvariant()
    if ($value -eq "S") {
        Write-Host "已跳过模型下载。" -ForegroundColor Yellow
        return
    }
    if ($value -eq "C") {
        Install-SetupCustomModel
        return
    }
    if ($value -eq "A") {
        foreach ($option in $options) {
            Install-SetupModelOption -Config $config -Option $option
        }
        return
    }

    $number = 0
    if ([int]::TryParse($value, [ref]$number) -and $number -ge 1 -and $number -le $options.Count) {
        Install-SetupModelOption -Config $config -Option $options[$number - 1]
        return
    }

    Write-Host "选择无效，已跳过模型下载。" -ForegroundColor Yellow
}

function Find-SetupLocalZip {
    param([string[]]$Patterns)

    $searchRoots = @(
        $ProjectRoot,
        (Join-Path $ProjectRoot "downloads\runtime"),
        (Join-Path $ProjectRoot "downloads\ocr")
    )

    foreach ($root in $searchRoots) {
        if (-not (Test-Path -LiteralPath $root -PathType Container)) {
            continue
        }

        foreach ($pattern in $Patterns) {
            $match = Get-ChildItem -LiteralPath $root -Filter $pattern -File -ErrorAction SilentlyContinue |
                Sort-Object LastWriteTime -Descending |
                Select-Object -First 1
            if ($null -ne $match) {
                return $match.FullName
            }
        }
    }

    return ""
}

function Invoke-SetupOcrStep {
    if ($SkipOptional) {
        return
    }

    Write-SetupSection "4. 可选：准备 OCR 图片识别"
    Write-Host "用途：识别图片、截图、扫描版 PDF 里的文字，再交给离线 AI。"
    Write-Host "不需要图片识别可以跳过；以后随时运行 OPTIONAL-prepare-ocr-runtime.bat。"
    Write-Host "国内环境建议：把 Tesseract 便携 zip 和 Poppler zip 放到项目根目录或 downloads\ocr，向导会自动找。"

    $ocrReport = Test-PortableOcrTools -ProjectRoot $ProjectRoot -RequirePdfTools:$false
    if ($ocrReport.Ready) {
        Write-Host "OCR 主程序和语言包已经可用，跳过安装。" -ForegroundColor Green
        return
    }

    if (-not (Read-SetupYesNo -Prompt "是否现在准备 OCR？" -DefaultYes:$false)) {
        return
    }

    $tesseractZip = Find-SetupLocalZip -Patterns @("*tesseract*.zip", "*Tesseract*.zip")
    $popplerZip = Find-SetupLocalZip -Patterns @("*poppler*.zip", "Release-*.zip")

    if ([string]::IsNullOrWhiteSpace($tesseractZip)) {
        Write-Host "未找到 Tesseract zip。"
        Write-Host "如果你只有 setup.exe，请先安装到本机，再把安装目录内容复制到 tools\tesseract。"
        $typed = Read-Host "也可以粘贴 Tesseract 便携 zip 链接；直接回车则只准备语言包/Poppler"
        if (-not [string]::IsNullOrWhiteSpace($typed)) {
            $tesseractZip = $typed
        }
    }
    else {
        Write-Host "找到 Tesseract zip：$tesseractZip" -ForegroundColor Green
    }

    if ([string]::IsNullOrWhiteSpace($popplerZip)) {
        $typedPoppler = Read-Host "如有 Poppler zip 链接可粘贴；直接回车则自动尝试镜像/官方地址"
        if (-not [string]::IsNullOrWhiteSpace($typedPoppler)) {
            $popplerZip = $typedPoppler
        }
    }
    else {
        Write-Host "找到 Poppler zip：$popplerZip" -ForegroundColor Green
    }

    $ocrArgs = @()
    if (-not [string]::IsNullOrWhiteSpace($tesseractZip)) {
        $ocrArgs += @("-TesseractZipUrl", $tesseractZip)
    }
    if (-not [string]::IsNullOrWhiteSpace($popplerZip)) {
        $ocrArgs += @("-PopplerZipUrl", $popplerZip)
    }

    $code = Invoke-PortableSetupScript -RelativePath "scripts\Prepare-OcrRuntime.ps1" -Arguments $ocrArgs
    if ($code -ne 0) {
        Write-Host "OCR 没有完全准备好。图片 OCR 需要 tools\tesseract\tesseract.exe 和 tessdata。" -ForegroundColor Yellow
    }
}

function Invoke-SetupKnowledgeStep {
    if ($SkipOptional) {
        return
    }

    Write-SetupSection "5. 可选：生成本地知识库索引"
    Write-Host "用途：把 knowledge\raw 里的 txt/md/csv/docx/pptx/xlsx/pdf 文本资料做成本地检索索引。"
    Write-Host "资料很多也没关系，网页每轮只注入少量相关片段。"

    $rawDir = Join-Path $ProjectRoot "knowledge\raw"
    $rawFiles = @()
    if (Test-Path -LiteralPath $rawDir -PathType Container) {
        $rawFiles = @(
            Get-ChildItem -LiteralPath $rawDir -File -Recurse -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -ne "README-put-documents-here.txt" }
        )
    }

    if ($rawFiles.Count -eq 0) {
        Write-Host "当前 knowledge\raw 里还没有资料文件。以后放入资料后运行 OPTIONAL-prepare-knowledge.bat。" -ForegroundColor Yellow
        return
    }

    Write-Host "检测到 $($rawFiles.Count) 个知识库原始文件。"
    if (-not (Read-SetupYesNo -Prompt "是否现在生成/更新知识库索引？" -DefaultYes:$true)) {
        return
    }

    $code = Invoke-PortableSetupScript -RelativePath "scripts\Prepare-Knowledge.ps1"
    if ($code -ne 0) {
        Write-Host "知识库索引生成失败，请查看上方错误。" -ForegroundColor Yellow
    }
}

function Invoke-SetupFinalCheck {
    Write-SetupSection "6. 最终检查"
    Write-Host "检查 runtime、模型、网页目录、端口和可选 OCR 状态。"
    $code = Invoke-PortableSetupScript -RelativePath "scripts\Check-PortableOfflineAI.ps1"
    if ($code -eq 0) {
        Write-Host ""
        Write-Host "准备完成。之后在无网络电脑上双击 start.bat 即可启动。" -ForegroundColor Green
    }
    else {
        Write-Host ""
        Write-Host "还有项目未准备好。请根据上方 Fail 项处理，或重新运行 setup.bat。" -ForegroundColor Yellow
    }
}

try {
    Write-Host "Portable Offline AI 首次准备向导" -ForegroundColor Cyan
    Write-Host "项目目录：$DisplayRoot"
    Write-Host ""
    Write-Host "运行顺序："
    Write-Host "1. 推荐：检测硬件并选择稳定配置"
    Write-Host "2. 必需：准备 llama.cpp runtime"
    Write-Host "3. 必需：下载或放入至少一个 GGUF 模型"
    Write-Host "4. 可选：OCR 图片/扫描 PDF 识别"
    Write-Host "5. 可选：知识库索引"
    Write-Host "6. 检查通过后，离线电脑双击 start.bat"
    Write-Host ""
    Write-Host "下载策略：模型优先使用 hf-mirror.com；GitHub 文件会优先尝试常用加速镜像，失败再尝试官方地址。"

    if (-not (Read-SetupYesNo -Prompt "开始准备吗？" -DefaultYes:$true)) {
        Write-Host "已取消。"
        exit 1
    }

    Invoke-SetupHardwareStep
    Invoke-SetupRuntimeStep
    Invoke-SetupModelStep
    Invoke-SetupOcrStep
    Invoke-SetupKnowledgeStep
    Invoke-SetupFinalCheck
}
catch {
    Write-Host ""
    Write-Host "[错误] $($_.Exception.Message)" -ForegroundColor Red
    Write-Host "窗口不会自动关闭。请根据错误信息处理后重新运行 setup.bat。"
    exit 1
}
