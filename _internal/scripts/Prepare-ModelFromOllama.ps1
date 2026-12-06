param(
    [string]$ModelName = "qwen2.5:3b",
    [string]$OutputFile = ""
)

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

    . (Join-Path $LibRoot "Gguf.ps1")
    . (Join-Path $LibRoot "Ollama.ps1")

    $modelsDir = Join-Path $ProjectRoot "models"
    $ollamaExe = Get-PortableOllamaCommand

    if ([string]::IsNullOrWhiteSpace($OutputFile)) {
        $OutputFile = ConvertTo-PortableOllamaModelFileName -ModelName $ModelName
    }

    Write-Host ""
    Write-Host "Ollama model preparation helper"
    Write-Host "-------------------------------"
    Write-Host "This helper is optional and requires internet access for ollama pull."
    Write-Host "The main PortableOfflineAI launcher remains fully offline after the GGUF file is in models\."
    Write-Host ""
    Write-Host "Ollama: $ollamaExe"
    Write-Host "Model:  $ModelName"
    Write-Host "Output: $OutputFile"
    Write-Host ""

    Write-Host "Running: ollama pull $ModelName"
    Invoke-OllamaCli -OllamaExe $ollamaExe -Arguments @("pull", $ModelName) | Write-Host

    Write-Host ""
    Write-Host "Reading Ollama Modelfile..."
    $modelfile = Invoke-OllamaCli -OllamaExe $ollamaExe -Arguments @("show", "--modelfile", $ModelName)
    $blobPath = Get-OllamaBlobPathFromModelfile -ModelfileText $modelfile

    Write-Host "Found blob: $blobPath"
    Write-Host "Copying model blob into project models directory..."
    $destination = Copy-OllamaModelBlobToPortableModels -BlobPath $blobPath -ModelsDir $modelsDir -FileName $OutputFile
    Assert-PortableGgufIntegrity -Path $destination -Label "Copied Ollama model" | Out-Null

    Write-Host ""
    Write-Host "Model copied:"
    Write-Host $destination -ForegroundColor Green
    Write-Host ""
    Write-Host "Next step: set config.json model.file to:"
    Write-Host $OutputFile -ForegroundColor Green
    Write-Host ""
    Write-Host "If llama-server cannot load this file, download a GGUF model directly instead."
    exit 0
}
catch {
    Write-Host ""
    Write-Host "[ERROR] $($_.Exception.Message)" -ForegroundColor Red
    Write-Host ""
    Write-Host "Recommended fallback: download a GGUF file directly and put it into models\."
    exit 1
}
