$ErrorActionPreference = "Stop"

$InternalRoot = Split-Path -Parent $PSScriptRoot
$ProjectRoot = $InternalRoot
if ((Split-Path -Leaf $InternalRoot) -eq "_internal") {
    $ProjectRoot = Split-Path -Parent $InternalRoot
}

$scriptFiles = Get-ChildItem -LiteralPath (Join-Path $InternalRoot "scripts") -Recurse -Filter "*.ps1"
foreach ($file in $scriptFiles) {
    $errors = $null
    [System.Management.Automation.PSParser]::Tokenize(
        (Get-Content -Raw -LiteralPath $file.FullName),
        [ref]$errors
    ) | Out-Null

    if ($errors.Count -gt 0) {
        throw "$($file.FullName): $($errors[0].Message)"
    }
}

$configPath = Join-Path $InternalRoot "config.json"
Get-Content -Raw -LiteralPath $configPath -Encoding UTF8 | ConvertFrom-Json | Out-Null

$requiredRootPaths = @(
    "start.bat",
    "stop.bat",
    "release.bat",
    "package-release.bat",
    "check.bat",
    "clear-local-cache.bat",
    "setup.bat",
    "select-model.bat",
    "manage-models.bat",
    "hardware-config.bat",
    "diagnose.bat",
    "prepare-knowledge.bat",
    "FIRST-RUN-setup-wizard.bat",
    ".gitignore",
    "README.md",
    "_internal"
)

$requiredInternalPaths = @(
    "entrypoints\REQUIRED-1-prepare-llamacpp-runtime.bat",
    "entrypoints\REQUIRED-2-prepare-model-gguf.bat",
    "entrypoints\OPTIONAL-prepare-knowledge.bat",
    "entrypoints\OPTIONAL-prepare-ocr-runtime.bat",
    "entrypoints\OPTIONAL-prepare-from-ollama.bat",
    "entrypoints\OPTIONAL-prepare-two-recommended-models.bat",
    "entrypoints\OPTIONAL-run-batch-ocr.bat",
    "entrypoints\prepare-llamacpp-runtime.bat",
    "entrypoints\prepare-direct-gguf.bat",
    "entrypoints\prepare-from-ollama.bat",
    "entrypoints\prepare-knowledge.bat",
    "entrypoints\prepare-recommended-models.bat",
    "entrypoints\prepare-ocr.bat",
    "entrypoints\prepare-ocr-runtime.bat",
    "launcher\PortableOfflineAI.cs",
    "config.json",
    "chats",
    "chats\README.md",
    "chats\.gitkeep",
    "ocr\input",
    "ocr\input\README-put-images-or-scanned-pdfs-here.txt",
    "ocr\text",
    "ocr\text\.gitkeep",
    "downloads\ocr",
    "downloads\ocr\.gitkeep",
    "scripts\Start-PortableOfflineAI.ps1",
    "scripts\Build-PortableLauncher.ps1",
    "scripts\Setup-PortableOfflineAIGui.ps1",
    "scripts\Install-PortableSetupModel.ps1",
    "scripts\lib\FirstRunCatalog.json",
    "scripts\Stop-PortableOfflineAI.ps1",
    "scripts\Release-PortableOfflineAI.ps1",
    "scripts\Package-PortableOfflineAI.ps1",
    "scripts\Check-PortableOfflineAI.ps1",
    "scripts\Clear-PortableOfflineAICache.ps1",
    "scripts\Setup-PortableOfflineAI.ps1",
    "scripts\Configure-PortableOfflineAI.ps1",
    "scripts\Export-PortableDiagnostics.ps1",
    "scripts\Prepare-LlamaCppRuntime.ps1",
    "scripts\Prepare-DirectGguf.ps1",
    "scripts\Prepare-ModelFromOllama.ps1",
    "scripts\Prepare-Knowledge.ps1",
    "scripts\Prepare-RecommendedModels.ps1",
    "scripts\Prepare-Ocr.ps1",
    "scripts\Prepare-OcrRuntime.ps1",
    "scripts\Start-OcrServer.ps1",
    "scripts\Select-PortableModel.ps1",
    "scripts\lib\Ocr.ps1",
    "scripts\lib\DocumentExtraction.ps1",
    "scripts\lib\FileIntegrity.ps1",
    "scripts\lib\Hardware.ps1",
    "scripts\lib\Security.ps1",
    "scripts\lib\Diagnostics.ps1",
    "scripts\lib\Gguf.ps1",
    "scripts\lib\OcrHttp.ps1",
    "scripts\lib\OcrRuntime.ps1",
    "brand\ofnet-mark.svg",
    "brand\ofnet.ico",
    "web\ofnet-icon.png",
    "web\index.html",
    "web\app.js",
    "web\style.css",
    "web\runtime-config.js",
    "web\knowledge",
    "knowledge\README.md",
    "knowledge\raw\README-put-documents-here.txt",
    "knowledge\text",
    "knowledge\index",
    "tools\poppler\README.md",
    "tools\tesseract\README.md",
    "tools\tesseract\tessdata",
    "tools\tesseract\tessdata\.gitkeep",
    "runtime\llama.cpp\README.md",
    "runtime\llama.cpp\win-x64-cpu",
    "runtime\llama.cpp\win-x86-cpu",
    "runtime\llama.cpp\win-x64-cuda",
    "runtime\llama.cpp\win-x64-vulkan",
    "models\README-put-models-here.txt",
    "models\RECOMMENDED_MODELS.md",
    "logs\.gitkeep",
    "VERSION",
    "docs\THIRD_PARTY_NOTICES.md"
)

foreach ($relativePath in $requiredRootPaths) {
    $fullPath = Join-Path $ProjectRoot $relativePath
    if (-not (Test-Path -LiteralPath $fullPath)) {
        throw "Missing required root path: $relativePath"
    }
}

foreach ($relativePath in $requiredInternalPaths) {
    $fullPath = Join-Path $InternalRoot $relativePath
    if (-not (Test-Path -LiteralPath $fullPath)) {
        throw "Missing required internal path: $relativePath"
    }
}

$indexHtml = Get-Content -Raw -LiteralPath (Join-Path $InternalRoot "web\index.html") -Encoding UTF8
$appJs = Get-Content -Raw -LiteralPath (Join-Path $InternalRoot "web\app.js") -Encoding UTF8
$requiredWebMarkers = @(
    "temperatureInput",
    "temperatureValue",
    "systemPromptInput",
    "resetPromptButton",
    "modelSelect",
    "themeSelect",
    "contextSizeSelect",
    "activeContextSize",
    "contextStatus",
    "renderAssistantMessage",
    "marked.js",
    "strictMaterialToggle",
    "getKnowledgeSearchQuery",
    "fileInput",
    "temporaryFileList",
    "clearFilesButton",
    "documentStatus",
    "documentExtraction",
    "selectTemporaryDocumentChunks",
    "X-Portable-Token",
    "dropHint",
    "saveChatToggle",
    "chooseChatFolderButton",
    "exportChatButton",
    "savedChatSelect",
    "loadChatButton",
    "openChatButton",
    "openChatFileInput",
    "chatSaveStatus",
    "ocrModeToggle",
    "ocrImageInput",
    "ocrImageList",
    "clearOcrButton",
    "ocrStatus",
    "headers.Authorization",
    "securityEnabled",
    "getConnectedStatusText",
    "PORTABLE_RUNTIME_CONFIG_BEGIN",
    'loadText("./style.css")'
)

foreach ($marker in $requiredWebMarkers) {
    if (($indexHtml -notlike "*$marker*") -and ($appJs -notlike "*$marker*")) {
        throw "Missing web control marker: $marker"
    }
}

$version = (Get-Content -Raw -LiteralPath (Join-Path $InternalRoot "VERSION")).Trim()
if ($version -notmatch '^v\d+\.\d+\.\d+$') {
    throw "VERSION must be a semantic release version: $version"
}

Write-Host "PowerShell syntax OK: $($scriptFiles.Count) file(s)"
Write-Host "config.json OK"
Write-Host "Required root paths OK: $($requiredRootPaths.Count)"
Write-Host "Required internal paths OK: $($requiredInternalPaths.Count)"
Write-Host "Web controls OK: $($requiredWebMarkers.Count)"
