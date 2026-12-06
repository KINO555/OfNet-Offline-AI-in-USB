param(
    [switch]$NoBrowser,
    [int]$SupervisorPid = 0,
    [string]$StopSignalPath = ""
)

$ErrorActionPreference = "Stop"

try {
    [Console]::OutputEncoding = New-Object Text.UTF8Encoding($false)
}
catch {
}

$script:ServerHandle = $null
$script:OcrServerProcess = $null
$script:LoggingReady = $false
$script:InstanceMutex = $null
$script:InstanceMutexAcquired = $false
$script:ProjectRoot = ""
$script:WebPath = ""
$script:SecurityContext = $null
$script:Supervisor = $null
$script:StopSignalPath = $StopSignalPath
$managed = $SupervisorPid -gt 0 -and -not [string]::IsNullOrWhiteSpace($StopSignalPath)

function Test-PortableLauncherStopRequested {
    ($null -ne $script:Supervisor -and $script:Supervisor.HasExited) -or
        (-not [string]::IsNullOrWhiteSpace($script:StopSignalPath) -and
            (Test-Path -LiteralPath $script:StopSignalPath -PathType Leaf))
}

function Assert-PortableLauncherActive {
    if (Test-PortableLauncherStopRequested) {
        throw [OperationCanceledException]::new("Launcher stop requested.")
    }
}

function Enter-PortableInstanceLock {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot
    )

    $projectId = (Get-PortableTextFingerprint -Text ([IO.Path]::GetFullPath($ProjectRoot).ToLowerInvariant())).Substring(0, 16)
    $mutexName = "Local\PortableOfflineAI-$projectId"
    $script:InstanceMutex = New-Object Threading.Mutex($false, $mutexName)
    try {
        $script:InstanceMutexAcquired = $script:InstanceMutex.WaitOne(0)
    }
    catch [Threading.AbandonedMutexException] {
        $script:InstanceMutexAcquired = $true
    }

    if (-not $script:InstanceMutexAcquired) {
        $script:InstanceMutex.Dispose()
        $script:InstanceMutex = $null
        if ($managed) { [Console]::WriteLine("PORTABLE_AI_BUSY") }
        throw "This PortableOfflineAI folder is already starting or running. Keep the existing window, or run stop.bat before trying again."
    }
}

function Exit-PortableInstanceLock {
    if ($script:InstanceMutexAcquired -and $null -ne $script:InstanceMutex) {
        try {
            $script:InstanceMutex.ReleaseMutex()
        }
        catch {
        }
    }

    if ($null -ne $script:InstanceMutex) {
        $script:InstanceMutex.Dispose()
    }
    $script:InstanceMutex = $null
    $script:InstanceMutexAcquired = $false
}

function Stop-PortableServerIfRunning {
    if (-not $script:InstanceMutexAcquired) {
        return
    }
    try {
        foreach ($process in @($script:OcrServerProcess, $script:ServerHandle.Process)) {
            if ($null -eq $process) { continue }
            try {
                if (-not $process.HasExited) {
                    try { Write-PortableLog -Level "INFO" -Message "Stopping owned process $($process.Id)..." } catch {}
                    $process.Kill()
                    if (-not $process.WaitForExit(8000)) {
                        Write-Warning "Process $($process.Id) has not exited yet."
                    }
                }
            }
            catch { Write-Warning "A local service could not be stopped: $($_.Exception.Message)" }
            finally { $process.Dispose() }
        }

        if (-not [string]::IsNullOrWhiteSpace($script:ProjectRoot)) {
            try { Clear-PortableSessionSecurityContext -ProjectRoot $script:ProjectRoot }
            catch { Write-Warning "The local session file could not be cleaned." }
        }
        if (-not [string]::IsNullOrWhiteSpace($script:WebPath)) {
            try { Clear-PortableWebRuntimeApiKey -WebPath $script:WebPath }
            catch { Write-Warning "The runtime web configuration could not be cleaned." }
        }
    }
    finally {
        Exit-PortableInstanceLock
    }
}

function Test-PortableOcrHealthEndpoint {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Url,

        [Parameter(Mandatory = $true)]
        [string]$ExpectedProjectId,

        [AllowEmptyString()]
        [string]$ApiKey = ""
    )

        $response = $null
    try {
        $request = [Net.WebRequest]::Create($Url)
        $request.Timeout = 1000
        $request.Proxy = $null
        $request.AllowAutoRedirect = $false
        if (-not [string]::IsNullOrWhiteSpace($ApiKey)) {
            $request.Headers["X-Portable-Token"] = $ApiKey
        }
        $response = $request.GetResponse()
        $reader = New-Object IO.StreamReader($response.GetResponseStream(), [Text.Encoding]::UTF8)
        try {
            $body = $reader.ReadToEnd() | ConvertFrom-Json
        }
        finally {
            $reader.Dispose()
        }

        $identityMatched = ([int]$response.StatusCode -eq 200) -and
            ([string]$body.service -eq "portable-local-tools") -and
            ([int]$body.protocolVersion -ge 2) -and
            ([string]$body.projectId -eq $ExpectedProjectId)
        return [pscustomobject]@{
            Ready = $identityMatched -and [bool]$body.ready
            OcrReady = $identityMatched -and [bool]$body.ocrReady
            DocumentReady = $identityMatched -and [bool]$body.documentReady
            IdentityMatched = $identityMatched
            Detail = $(if ($identityMatched) { "Portable local document/OCR service found." } else { "The endpoint is not this project's v0.4 local tool service." })
        }
    }
    catch {
        return [pscustomobject]@{
            Ready = $false
            OcrReady = $false
            DocumentReady = $false
            IdentityMatched = $false
            Detail = $_.Exception.Message
        }
    }
    finally {
        if ($null -ne $response) {
            $response.Close()
        }
    }
}

function Start-PortableOcrServiceIfEnabled {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot,

        [Parameter(Mandatory = $true)]
        [object]$Config,

        [Parameter(Mandatory = $true)]
        [object]$Logs,

        [AllowEmptyString()]
        [string]$ApiKey = "",

        [AllowEmptyString()]
        [string]$ApiKeyFile = ""
    )

    $ocrEnabled = [bool]$Config.ocr.enabled -and [bool]$Config.ocr.serviceEnabled
    $documentEnabled = Test-PortableDocumentExtractionEnabled -Config $Config
    if (-not $ocrEnabled -and -not $documentEnabled) {
        Write-PortableLog -Level "INFO" -Message "Local document/OCR service is disabled."
        return [pscustomobject]@{ Ready = $false; OcrReady = $false; DocumentReady = $false; Started = $false; Reason = "Disabled in config." }
    }

    $ocrHost = [string]$Config.ocr.serviceHost
    $ocrPort = [int]$Config.ocr.servicePort
    $ocrUrl = "http://$ocrHost`:$ocrPort"
    $projectId = Get-PortableOcrProjectId -ProjectRoot $ProjectRoot

    Write-PortableLog -Level "INFO" -Message "Checking local document/OCR service port $ocrHost`:$ocrPort..."
    if (-not (Test-PortablePortAvailable -HostName $ocrHost -Port $ocrPort)) {
        $existingHealth = Test-PortableOcrHealthEndpoint -Url "$ocrUrl/health" -ExpectedProjectId $projectId -ApiKey $ApiKey
        if ($existingHealth.Ready) {
            Write-PortableLog -Level "OK" -Message "This project's local document/OCR service is already reachable: $ocrUrl/health"
            return [pscustomobject]@{ Ready = $true; OcrReady = $existingHealth.OcrReady; DocumentReady = $existingHealth.DocumentReady; Started = $false; Reason = "Existing project local tool service." }
        }

        Write-PortableLog -Level "WARN" -Message "Local tool port $ocrHost`:$ocrPort belongs to another, older or unhealthy service. Document extraction and web OCR are disabled for this run. Run stop.bat before retrying."
        return [pscustomobject]@{ Ready = $false; OcrReady = $false; DocumentReady = $false; Started = $false; Reason = "Local tool port belongs to an unknown service." }
    }

    $ocrScript = Join-Path $ScriptRoot "Start-OcrServer.ps1"
    if (-not (Test-Path -LiteralPath $ocrScript -PathType Leaf)) {
        Write-PortableLog -Level "WARN" -Message "Local document/OCR service script not found: $ocrScript"
        return [pscustomobject]@{ Ready = $false; OcrReady = $false; DocumentReady = $false; Started = $false; Reason = "Local tool service script is missing." }
    }

    $ocrLog = Join-Path $Logs.LogsDir "ocr.log"
    $ocrErrorLog = Join-Path $Logs.LogsDir "ocr.error.log"
    $ocrArguments = @("-ProjectRoot", $ProjectRoot)
    if (-not [string]::IsNullOrWhiteSpace($ApiKeyFile)) {
        $ocrArguments += @("-ApiKeyFile", $ApiKeyFile)
    }
    $script:OcrServerProcess = Start-PortablePowerShellScriptProcess `
        -ScriptPath $ocrScript `
        -Arguments $ocrArguments `
        -WorkingDirectory $ProjectRoot `
        -OutputLogPath $ocrLog `
        -ErrorLogPath $ocrErrorLog

    Write-PortableLog -Level "INFO" -Message "Local document/OCR service PID: $($script:OcrServerProcess.Id)"

    $healthUrl = "$ocrUrl/health"
    $deadline = (Get-Date).AddSeconds(6)
    while ((Get-Date) -lt $deadline) {
        if ($script:OcrServerProcess.HasExited) {
            Write-PortableLog -Level "WARN" -Message "Local document/OCR service exited early. Check logs\ocr.error.log."
            return [pscustomobject]@{ Ready = $false; OcrReady = $false; DocumentReady = $false; Started = $true; Reason = "Local tool service exited early." }
        }

        $health = Test-PortableOcrHealthEndpoint -Url $healthUrl -ExpectedProjectId $projectId -ApiKey $ApiKey
        if ($health.Ready) {
            Write-PortableLog -Level "OK" -Message "Local document/OCR service is reachable: $healthUrl"
            if (-not $health.OcrReady -and $ocrEnabled) {
                Write-PortableLog -Level "WARN" -Message "Document extraction is available, but OCR tools are incomplete. Image OCR will remain disabled."
            }
            return [pscustomobject]@{ Ready = $true; OcrReady = $health.OcrReady; DocumentReady = $health.DocumentReady; Started = $true; Reason = "Local tool service started." }
        }

        Start-Sleep -Milliseconds 300
    }

    Write-PortableLog -Level "WARN" -Message "Local document/OCR service did not answer quickly. Chat will continue; check logs\ocr.log."
    Stop-Process -Id $script:OcrServerProcess.Id -Force -ErrorAction SilentlyContinue
    return [pscustomobject]@{ Ready = $false; OcrReady = $false; DocumentReady = $false; Started = $true; Reason = "Local tool health check timed out." }
}

try {
    if ($managed) {
        $script:Supervisor = [Diagnostics.Process]::GetProcessById($SupervisorPid)
    }
    Assert-PortableLauncherActive
    $ScriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
    $ProjectRoot = Split-Path -Parent $ScriptRoot
    $script:ProjectRoot = $ProjectRoot
    $LibRoot = Join-Path $ScriptRoot "lib"

    . (Join-Path $LibRoot "Logging.ps1")
    . (Join-Path $LibRoot "Config.ps1")
    . (Join-Path $LibRoot "Runtime.ps1")
    . (Join-Path $LibRoot "FileIntegrity.ps1")
    . (Join-Path $LibRoot "Hardware.ps1")
    . (Join-Path $LibRoot "Security.ps1")
    . (Join-Path $LibRoot "ModelCache.ps1")
    . (Join-Path $LibRoot "Gguf.ps1")
    . (Join-Path $LibRoot "ModelCatalog.ps1")
    . (Join-Path $LibRoot "PortCheck.ps1")
    . (Join-Path $LibRoot "ProcessManager.ps1")
    . (Join-Path $LibRoot "HealthCheck.ps1")
    . (Join-Path $LibRoot "Knowledge.ps1")
    . (Join-Path $LibRoot "Ocr.ps1")
    . (Join-Path $LibRoot "DocumentExtraction.ps1")
    . (Join-Path $LibRoot "OcrHttp.ps1")
    . (Join-Path $LibRoot "WebConfig.ps1")

    $config = Get-PortableConfig -ProjectRoot $ProjectRoot
    Enter-PortableInstanceLock -ProjectRoot $ProjectRoot
    $logs = Initialize-PortableLogging -ProjectRoot $ProjectRoot
    $script:LoggingReady = $true
    Add-Content -LiteralPath $logs.FrontendLog -Encoding UTF8 -Value ("[{0}] Frontend assets will be served by llama-server." -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"))

    Write-PortableLog -Level "INFO" -Message "Project root: $ProjectRoot"
    $hostName = [string]$config.app.host
    $port = [int]$config.app.port
    $baseUrl = "http://$hostName`:$port"
    $healthUrl = "$baseUrl/health"
    Write-PortableLog -Level "INFO" -Message "Checking port $hostName`:$port..."
    Assert-PortablePortAvailable -HostName $hostName -Port $port

    $hardware = Get-PortableHardwareProfile -ProjectRoot $ProjectRoot -CachePath (Expand-PortableEnvironmentPath -Path ([string]$config.model.cacheRoot))
    $recommendedHardware = Get-PortableRecommendedHardwareProfile -HardwareProfile $hardware
    Write-PortableLog -Level "INFO" -Message ("Hardware: {0}-bit Windows, {1:N1} GB RAM, {2} logical processors. Recommended profile: {3}." -f $(if ($hardware.Is64BitOS) { 64 } else { 32 }), $hardware.TotalMemoryGB, $hardware.LogicalProcessors, $recommendedHardware.Id)
    if ([bool]$config.hardware.warnWhenOversized -and [int]$config.generation.ctxSize -gt ([int]$recommendedHardware.CtxSize * 2)) {
        Write-PortableLog -Level "WARN" -Message "Configured context size $($config.generation.ctxSize) is much larger than this computer's recommended $($recommendedHardware.CtxSize). Run hardware-config.bat if startup is slow or memory is insufficient."
    }

    $runtimeCandidates = @(Get-PortableStartupRuntimeCandidates -ProjectRoot $ProjectRoot -Config $config)
    $runtimeCandidates = @($runtimeCandidates | Where-Object { Test-Path -LiteralPath $_.ServerExe -PathType Leaf })
    if ($runtimeCandidates.Count -eq 0) {
        throw "No compatible llama.cpp runtime is installed. Open Model Setup to prepare the CPU runtime."
    }
    if ($runtimeCandidates[0].Mode -eq "cpu" -and $config.runtime.mode -in @("cuda", "vulkan")) {
        Write-PortableLog -Level "WARN" -Message "The configured GPU runtime is absent. Starting on CPU."
    }

    if ($managed) { [Console]::WriteLine("PORTABLE_AI_MODEL") }
    Write-PortableLog -Level "INFO" -Message "Checking model..."
    $modelSource = Resolve-PortableModelSource -ProjectRoot $ProjectRoot -Config $config
    Write-PortableLog -Level "INFO" -Message "Model source: $modelSource"
    $sourceIntegrity = Assert-PortableGgufIntegrity -Path $modelSource -Label "Source model"
    if ($sourceIntegrity.Status -eq "Warn") {
        Write-PortableLog -Level "WARN" -Message $sourceIntegrity.Detail
    }
    else {
        Write-PortableLog -Level "OK" -Message "Source model GGUF check passed."
    }

    if ([bool]$config.model.copyToLocalCache) {
        $cacheRoot = Get-PortableModelCacheRoot -ProjectRoot $ProjectRoot -Config $config
        Write-PortableLog -Level "INFO" -Message "Preparing local model cache: $cacheRoot"
        $copyOptions = @{}
        if ($managed) {
            $copyOptions.OnProgress = { param($percentage) [Console]::WriteLine("PORTABLE_AI_COPY $percentage") }
            $copyOptions.StopRequested = { Test-PortableLauncherStopRequested }
        }
        $cacheResult = Ensure-PortableModelCached -SourcePath $modelSource -CacheRoot $cacheRoot @copyOptions
        Write-PortableLog -Level "OK" -Message "Model cache action: $($cacheResult.Action), path: $($cacheResult.CachedPath)"
        $modelPath = $cacheResult.CachedPath
        [void](Sync-PortableGgufIntegrityCache -SourcePath $modelSource -DestinationPath $modelPath -QuickFingerprint ([string]$cacheResult.Fingerprint))
        $cacheIntegrity = Test-PortableGgufIntegrityCached -Path $modelPath
        if ($cacheIntegrity.Status -eq "Fail" -and $cacheResult.Action -eq "Skipped") {
            Write-PortableLog -Level "WARN" -Message "Cached model failed GGUF check. Refreshing local cache from source."
            Remove-Item -LiteralPath $modelPath -Force
            $cacheResult = Ensure-PortableModelCached -SourcePath $modelSource -CacheRoot $cacheRoot @copyOptions
            Write-PortableLog -Level "OK" -Message "Model cache action: $($cacheResult.Action), path: $($cacheResult.CachedPath)"
            $modelPath = $cacheResult.CachedPath
            $cacheIntegrity = Test-PortableGgufIntegrityCached -Path $modelPath -Refresh
        }

        if ($cacheIntegrity.Status -eq "Fail") {
            throw "Cached model integrity check failed. $($cacheIntegrity.Detail)"
        }
        elseif ($cacheIntegrity.Status -eq "Warn") {
            Write-PortableLog -Level "WARN" -Message $cacheIntegrity.Detail
        }
        else {
            Write-PortableLog -Level "OK" -Message "Cached model GGUF check passed."
        }
    }
    else {
        Write-PortableLog -Level "WARN" -Message "Model cache is disabled. Running directly from USB is not recommended."
        $modelPath = $modelSource
    }

    $webPath = Resolve-PortablePath -ProjectRoot $ProjectRoot -Path ([string]$config.web.path)
    $script:WebPath = $webPath
    if (-not (Test-Path -LiteralPath $webPath)) {
        throw "Web directory not found: $webPath"
    }

    if ([bool]$config.knowledge.enabled -and [bool]$config.knowledge.autoUpdateOnStart) {
        try {
            Write-PortableLog -Level "INFO" -Message "Checking knowledge index freshness..."
            $knowledgeUpdate = Update-PortableKnowledgeIndexIfNeeded -ProjectRoot $ProjectRoot
            if ($knowledgeUpdate.Action -eq "Built") {
                Write-PortableLog -Level "OK" -Message "Knowledge index updated. Documents: $($knowledgeUpdate.Result.DocumentCount), chunks: $($knowledgeUpdate.Result.ChunkCount), errors: $($knowledgeUpdate.Result.ErrorCount)"
                if ($knowledgeUpdate.Result.ErrorCount -gt 0) {
                    Write-PortableLog -Level "WARN" -Message "Some knowledge files could not be indexed. Check knowledge\index\knowledge.json."
                }
            }
            else {
                Write-PortableLog -Level "INFO" -Message "Knowledge index skipped: $($knowledgeUpdate.Reason)"
            }
        }
        catch {
            Write-PortableLog -Level "WARN" -Message "Knowledge auto-update failed: $($_.Exception.Message)"
        }
    }

    Assert-PortablePortAvailable -HostName $hostName -Port $port
    $runtime = $null
    for ($candidateIndex = 0; $candidateIndex -lt $runtimeCandidates.Count; $candidateIndex++) {
        Assert-PortableLauncherActive
        $candidate = $runtimeCandidates[$candidateIndex]
        $hasFallback = $candidateIndex -lt ($runtimeCandidates.Count - 1)
        try {
            if ($candidate.Mode -eq "vulkan" -and $config.runtime.mode -eq "auto" -and $hasFallback) {
                $modelBytes = (Get-Item -LiteralPath $modelPath).Length
                $device = Get-PortableVulkanDevice -Runtime $candidate -ModelBytes $modelBytes -ContextSize ([int]$config.generation.ctxSize)
                if ($null -eq $device) {
                    Write-PortableLog -Level "INFO" -Message "No discrete Vulkan GPU with enough available VRAM. Starting on CPU."
                    continue
                }
                $candidate.Device = $device.Id
                Write-PortableLog -Level "INFO" -Message "GPU: $($device.Name) ($($device.FreeMiB) MiB free)."
            }
            Write-PortableLog -Level "INFO" -Message "Runtime: $($candidate.Name)"
            $runtimeLaunch = Test-PortableRuntimeLaunch -Runtime $candidate -TimeoutSeconds 15
            if ($runtimeLaunch.Status -ne "Pass") {
                throw $runtimeLaunch.Detail
            }
            $authenticated = $false
            if ([bool]$config.security.apiKeyEnabled) {
                $authenticated = (Test-PortableRuntimeCapability -Runtime $candidate -Flag "--api-key-file").Supported
            }
            if (-not $authenticated) {
                Write-PortableLog -Level "WARN" -Message "Session authentication unavailable. Continuing in loopback-only compatibility mode."
            }
            $script:SecurityContext = New-PortableSessionSecurityContext -ProjectRoot $ProjectRoot -Enabled:$authenticated
            $reasoningOff = [IO.Path]::GetFileName($modelPath) -like "qwen3.5-*"
            if ($reasoningOff) {
                $reasoningOff = (Test-PortableRuntimeCapability -Runtime $candidate -Flag "--reasoning ").Supported
            }
            $serverArgs = Build-LlamaServerArgs -Config $config -Runtime $candidate -ModelPath $modelPath -WebPath $webPath `
                -ApiKeyFile ([string]$script:SecurityContext.ApiKeyFile) -ReasoningOff:$reasoningOff
            if ($managed) { [Console]::WriteLine("PORTABLE_AI_LOADING $($candidate.Mode)") }
            $script:ServerHandle = Start-PortableLlamaServer -ServerExe $candidate.ServerExe -Arguments $serverArgs `
                -WorkingDirectory $candidate.Directory -BackendLogPath $logs.BackendLog
            $timeout = [int]$config.app.healthTimeoutSeconds
            if ($hasFallback) { $timeout = [Math]::Min($timeout, 60) }
            Wait-PortableHealth -Url $healthUrl -TimeoutSeconds $timeout `
                -IntervalMilliseconds ([int]$config.app.healthIntervalMilliseconds) -Process $script:ServerHandle.Process `
                -ApiKey ([string]$script:SecurityContext.ApiKey) -StopRequested { Test-PortableLauncherStopRequested } | Out-Null
            $runtime = $candidate
            break
        }
        catch {
            if (-not $hasFallback -or (Test-PortableLauncherStopRequested)) { throw }
            Write-PortableLog -Level "WARN" -Message "GPU startup failed. Trying CPU. $($_.Exception.Message)"
            if ($null -ne $script:ServerHandle) {
                $failedProcess = $script:ServerHandle.Process
                if (-not $failedProcess.HasExited) {
                    $failedProcess.Kill()
                    [void]$failedProcess.WaitForExit(5000)
                }
                $failedProcess.Dispose()
                $script:ServerHandle = $null
            }
            Clear-PortableSessionSecurityContext -ProjectRoot $ProjectRoot
            Assert-PortablePortAvailable -HostName $hostName -Port $port
        }
    }

    Assert-PortableLauncherActive
    $ocrService = Start-PortableOcrServiceIfEnabled `
        -ProjectRoot $ProjectRoot `
        -Config $config `
        -Logs $logs `
        -ApiKey ([string]$script:SecurityContext.ApiKey) `
        -ApiKeyFile ([string]$script:SecurityContext.ApiKeyFile)
    if (-not $ocrService.Ready) {
        $config.ocr.serviceEnabled = $false
        $config.documentExtraction.enabled = $false
    }

    $webRuntimeConfig = Write-PortableWebRuntimeConfig `
        -Config $config `
        -WebPath $webPath `
        -ProjectRoot $ProjectRoot `
        -ApiKey ([string]$script:SecurityContext.ApiKey) `
        -SecurityEnabled ([bool]$script:SecurityContext.Enabled) `
        -HardwareProfile $hardware `
        -RecommendedHardwareProfile $recommendedHardware -RuntimeMode $runtime.Mode
    Add-Content -LiteralPath $logs.FrontendLog -Encoding UTF8 -Value ("[{0}] Web path checked: {1}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $webPath)
    Add-Content -LiteralPath $logs.FrontendLog -Encoding UTF8 -Value ("[{0}] Runtime web config generated: {1}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $webRuntimeConfig.Path)

    Write-PortableLog -Level "OK" -Message "Backend health check passed."
    $browserUrl = "$baseUrl/?session=$($script:SecurityContext.SessionId)"
    if ($managed) { [Console]::WriteLine("PORTABLE_AI_READY $browserUrl") }

    if (-not $managed -and -not $NoBrowser -and [bool]$config.app.openBrowser) {
        try {
            Start-Process $browserUrl
            Add-Content -LiteralPath $logs.FrontendLog -Encoding UTF8 -Value ("[{0}] Browser opened: {1}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $browserUrl)
        }
        catch {
            Write-PortableLog -Level "WARN" -Message "Could not open browser automatically. Open this URL manually: $baseUrl"
        }
    }

    Write-Host ""
    Write-Host "Portable Offline AI is running." -ForegroundColor Green
    Write-Host "URL: $baseUrl"
    Write-Host "Model: $modelPath"
    Write-Host "Runtime: $($runtime.Name)"
    Write-Host ("Session API protection: {0}" -f $(if ($script:SecurityContext.Enabled) { "enabled" } else { "compatibility mode" }))
    Write-Host "Logs: $($logs.LogsDir)"
    Write-Host ""
    Write-Host "Keep this window open while chatting."
    if ($managed) {
        while (-not (Test-PortableLauncherStopRequested)) {
            if ($script:ServerHandle.Process.WaitForExit(300)) {
                throw "The backend exited while the application was running. Check the startup and backend logs."
            }
        }
    }
    else {
        Read-Host "Press Enter to stop the local AI service and exit"
    }

    Stop-PortableServerIfRunning
    exit 0
}
catch {
    if (Test-PortableLauncherStopRequested) {
        Stop-PortableServerIfRunning
        exit 0
    }
    $message = $_.Exception.Message

    if ($script:LoggingReady) {
        Write-PortableLog -Level "ERROR" -Message $message
    }
    else {
        Write-Host "[ERROR] $message" -ForegroundColor Red
    }

    Stop-PortableServerIfRunning

    Write-Host ""
    Write-Host "Startup failed. Please check _internal\logs\startup.log from the outer folder, or logs\startup.log inside _internal."
    if (-not $managed) { Read-Host "Press Enter to exit" }
    exit 1
}
