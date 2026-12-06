$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "..\scripts\lib\Runtime.ps1")
. (Join-Path $PSScriptRoot "..\scripts\lib\ProcessManager.ps1")

$root = Split-Path -Parent $PSScriptRoot
$config = [pscustomobject]@{
    app = [pscustomobject]@{ host = "127.0.0.1"; port = 18080 }
    generation = [pscustomobject]@{ ctxSize = 2048; parallel = 1; threads = 0 }
    runtime = [pscustomobject]@{ mode = "cuda"; nGpuLayers = 35 }
}
$candidates = @(Get-PortableStartupRuntimeCandidates -ProjectRoot $root -Config $config)
if (($candidates.Mode -join ",") -ne "cuda,cpu" -or $candidates[1].GpuLayers -ne 0) {
    throw "A configured GPU must have a CPU fallback with zero GPU layers."
}
if ($config.runtime.mode -ne "cuda") {
    throw "Runtime fallback must not overwrite the user's saved mode."
}
$config.runtime.mode = "auto"
$candidates = @(Get-PortableStartupRuntimeCandidates -ProjectRoot $root -Config $config)
if ($candidates[-1].Mode -ne "cpu" -or ($candidates.Count -gt 1 -and $candidates[0].Mode -ne "vulkan")) {
    throw "Auto mode should try the bundled Vulkan runtime, when present, and retain a CPU fallback."
}
$argsWithReasoning = @(Build-LlamaServerArgs -Config $config -Runtime $candidates[-1] -ModelPath "Qwen3.5-4B-Q4_K_M.gguf" -WebPath $root -ReasoningOff)
if (($argsWithReasoning -join " ") -notmatch '--reasoning off$') {
    throw "A runtime with reasoning disabled must pass the setting to llama-server."
}

function Test-PortableRuntimeLaunch {
    param($Runtime, $Arguments, $TimeoutSeconds)
    [pscustomobject]@{
        Status = "Pass"
        Output = @"
Available devices:
  Vulkan0: Intel(R) Mobile Graphics Controller (8192 MiB, 8192 MiB free)
  Vulkan1: NVIDIA GeForce RTX Test GPU (8192 MiB, 7040 MiB free)
"@
    }
}
$vulkan = Resolve-PortableRuntime -ProjectRoot $root -Config $config -ModeOverride "vulkan"
$device = Get-PortableVulkanDevice -Runtime $vulkan -ModelBytes 3GB -ContextSize 8192
if ($device.Id -ne "Vulkan1") { throw "Auto mode should prefer a suitable discrete GPU over shared graphics." }
if (Get-PortableVulkanDevice -Runtime $vulkan -ModelBytes 7GB -ContextSize 16384) {
    throw "Auto mode should skip GPUs with insufficient memory for the chosen model and context."
}
Write-Host "Startup runtime tests passed."
