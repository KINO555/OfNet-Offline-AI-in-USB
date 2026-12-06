param(
    [Parameter(Mandatory = $true)][ValidatePattern('^[a-f0-9]{32}$')][string]$AttemptId,
    [Parameter(Mandatory = $true)][string]$FileToken
)

$ErrorActionPreference = "Stop"
$projectRoot = Split-Path -Parent $PSScriptRoot
$libRoot = Join-Path $PSScriptRoot "lib"
$statusPath = $cancelPath = ""
$progressWarningShown = $false
$mutex = $null
$ownsMutex = $false
try { [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false) } catch {}

function Write-SetupStatus {
    param([string]$Stage, [int]$Percent = -1, [string]$Detail = "")

    if ($Stage -in "success", "cancelled", "error") {
        $result = @{ stage = $Stage; percent = $Percent; detail = $Detail } | ConvertTo-Json -Compress
        [Console]::WriteLine("OFNET_SETUP_RESULT $result")
    }
    try {
        if ($statusPath) {
            Write-PortableSetupSnapshot -Path $statusPath -Stage $Stage -Percent $Percent -Detail $Detail
        }
    }
    catch {
        if (-not $script:progressWarningShown) {
            $script:progressWarningShown = $true
            Write-Warning "进度显示暂时无法更新，任务会继续。$($_.Exception.Message)"
        }
    }
}

function Assert-SetupNotCancelled {
    if (Test-Path -LiteralPath $cancelPath) {
        throw [OperationCanceledException]::new()
    }
}

function Receive-SetupAsset {
    param([string[]]$Urls, [string]$Path, [int64]$SizeBytes, [string]$Sha256, [string]$Stage)

    $partial = Get-PortableSetupPartialPath -Destination $Path -Sha256 $Sha256
    $lastError = ""
    $hadTimeout = $false
    $attemptNumber = 0
    foreach ($url in (@($Urls) + @($Urls))) {
        Assert-SetupNotCancelled
        $attemptNumber++
        try {
            $total = if (Test-Path -LiteralPath $partial -PathType Leaf) { (Get-Item -LiteralPath $partial).Length } else { 0L }
            if ($total -gt $SizeBytes) {
                Remove-Item -LiteralPath $partial -Force
                $total = 0L
            }
            if ($total -lt $SizeBytes) {
                $label = if ($attemptNumber -gt 1) { "正在重试下载（第 $attemptNumber 次）…" } else { "正在连接下载源…" }
                Write-SetupStatus -Stage $Stage -Percent ([int][Math]::Floor(100 * $total / $SizeBytes)) -Detail $label
                $response = Open-PortableSetupAssetResponse -Uri $url -Offset $total -StopRequested { Test-Path -LiteralPath $cancelPath }
                try {
                    if ([int]$response.StatusCode -eq 206) {
                        if (-not (Test-PortableSetupContentRange -ContentRange $response.Headers["Content-Range"] -Offset $total -ExpectedBytes $SizeBytes)) {
                            throw "The response does not match the requested byte range."
                        }
                        $fileMode = [IO.FileMode]::Append
                    }
                    else {
                        if ($total -gt 0) { throw "This source does not support resuming the existing partial file." }
                        if ($response.ContentLength -ge 0 -and $response.ContentLength -ne $SizeBytes) {
                            throw "This source returned an unexpected content length."
                        }
                        $fileMode = [IO.FileMode]::Create
                        $total = 0L
                    }
                    $inputStream = $null
                    $outputStream = $null
                    try {
                        $inputStream = $response.GetResponseStream()
                        $outputStream = [IO.File]::Open($partial, $fileMode, [IO.FileAccess]::Write, [IO.FileShare]::None)
                        $buffer = New-Object byte[] (1MB)
                        $watch = [Diagnostics.Stopwatch]::StartNew()
                        while (($read = $inputStream.Read($buffer, 0, $buffer.Length)) -gt 0) {
                            Assert-SetupNotCancelled
                            if ($total + $read -gt $SizeBytes) { throw "Download exceeded the expected file size." }
                            $outputStream.Write($buffer, 0, $read)
                            $total += $read
                            if ($watch.ElapsedMilliseconds -ge 500) {
                                Write-SetupStatus -Stage $Stage -Percent ([int][Math]::Floor(100 * $total / $SizeBytes))
                                $watch.Restart()
                            }
                        }
                    }
                    finally {
                        if ($null -ne $outputStream) { $outputStream.Dispose() }
                        if ($null -ne $inputStream) { $inputStream.Dispose() }
                    }
                }
                finally {
                    $response.Dispose()
                }
            }
            Assert-SetupNotCancelled
            if ($total -ne $SizeBytes) { throw "Download ended before the expected file size." }
            Write-SetupStatus -Stage "verify"
            if ((Get-PortableFileSha256 -Path $partial) -ne $Sha256) {
                Remove-Item -LiteralPath $partial -Force
                throw "Downloaded file failed SHA-256 verification."
            }
            Assert-SetupNotCancelled
            Publish-PortableFileAtomically -TemporaryPath $partial -DestinationPath $Path
            return
        }
        catch [OperationCanceledException] { throw }
        catch {
            $cause = Get-PortableSetupRootException -Exception $_.Exception
            $lastError = $cause.Message
            $hadTimeout = $hadTimeout -or ($cause -is [Net.WebException] -and $cause.Status -eq [Net.WebExceptionStatus]::Timeout)
            Write-Warning ("Download attempt {0} ({1}): {2}" -f $attemptNumber, ([Uri]$url).Host, $lastError)
        }
    }
    $reason = if ($hadTimeout) { "下载源响应超时。" } else { "下载未完成。" }
    throw "$reason 已保留可续传的进度。请检查网络后重试，或把下载好的 .gguf 放入模型目录，点「刷新」后使用。详情见 _internal\logs。"
}

function Assert-SetupAssetSpace {
    param([string]$Path, [int64]$SizeBytes, [string]$Sha256)

    $root = [IO.Path]::GetPathRoot($Path)
    try { $diskFormat = [IO.DriveInfo]::new($root).DriveFormat } catch { $diskFormat = "" }
    if ($diskFormat -eq "FAT32" -and $SizeBytes -ge 4GB) {
        throw "当前 U 盘使用 FAT32，无法保存 4 GiB 以上的单个文件。请选择小模型，或将完整应用迁移到 exFAT / NTFS 驱动器。"
    }
    $partialPath = Get-PortableSetupPartialPath -Destination $Path -Sha256 $Sha256
    $partialBytes = if (Test-Path -LiteralPath $partialPath -PathType Leaf) { (Get-Item -LiteralPath $partialPath).Length } else { 0L }
    $remainingBytes = $SizeBytes - [Math]::Min($partialBytes, $SizeBytes)
    $freeBytes = Get-PortableAvailableFreeSpace -Path $Path
    if ($null -ne $freeBytes -and $freeBytes -lt ($remainingBytes + 128MB)) {
        throw ("应用所在磁盘空间不足。建议至少留出 {0:N1} GB。" -f (($remainingBytes + 128MB) / 1e9))
    }
    $remainingBytes
}

try {
    if ($PSVersionTable.PSEdition -eq "Desktop") {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    }
    foreach ($library in "Config", "FileIntegrity", "Gguf", "Runtime", "Download", "RuntimePackage", "ModelCatalog", "FirstRunSetup") {
        . (Join-Path $libRoot "$library.ps1")
    }
    $attemptPath = Get-PortableSetupAttemptPath -AttemptId $AttemptId
    $statusPath = "$attemptPath.json"
    $cancelPath = "$attemptPath.cancel"
    $file = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($FileToken))
    if ([string]::IsNullOrWhiteSpace($file) -or [IO.Path]::GetFileName($file) -ne $file -or [IO.Path]::GetExtension($file) -ne ".gguf") {
        throw "所选模型文件名无效。"
    }

    $projectId = (Get-PortableTextFingerprint -Text ([IO.Path]::GetFullPath($projectRoot).ToLowerInvariant())).Substring(0, 16)
    $mutex = [Threading.Mutex]::new($false, "Local\PortableOfflineAI-$projectId")
    try { $ownsMutex = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $ownsMutex = $true }
    if (-not $ownsMutex) {
        throw "AI 正在运行或准备中。请先关闭 AI 再保存模型设置。"
    }

    $catalog = @(Get-PortableFirstRunCatalog -Path (Join-Path $libRoot "FirstRunCatalog.json"))
    $entry = $catalog | Where-Object file -eq $file | Select-Object -First 1
    $modelDir = Join-Path $projectRoot "models"
    $modelPath = Join-Path $modelDir $file
    New-Item -ItemType Directory -Path $modelDir -Force | Out-Null

    Write-SetupStatus -Stage "inspect"
    $installed = Test-Path -LiteralPath $modelPath -PathType Leaf
    if ($installed) {
        $shape = Test-PortableGgufIntegrityCached -Path $modelPath
        $installed = $shape.Status -ne "Fail"
        if ($null -ne $entry) {
            $installed = $installed -and (Get-Item -LiteralPath $modelPath).Length -eq [int64]$entry.sizeBytes
        }
    }
    $remainingDownloadBytes = 0L
    if (-not $installed) {
        if ($null -eq $entry) { throw "这份模型文件缺失或损坏。请重新放入完整的 GGUF 文件，或选择目录中的可下载模型。" }
        $remainingDownloadBytes = Assert-SetupAssetSpace -Path $modelPath -SizeBytes $entry.sizeBytes -Sha256 $entry.sha256
    }

    $config = Get-PortableConfig -ProjectRoot $projectRoot
    if ($config.model.copyToLocalCache) {
        $cacheRoot = Expand-PortableEnvironmentPath -Path ([string]$config.model.cacheRoot)
        if (-not [IO.Path]::IsPathRooted($cacheRoot)) { $cacheRoot = Join-Path $projectRoot $cacheRoot }
        $modelSize = if ($installed) { (Get-Item -LiteralPath $modelPath).Length } else { [int64]$entry.sizeBytes }
        $cacheFile = Join-Path $cacheRoot $file
        $freeBytes = Get-PortableAvailableFreeSpace -Path $cacheRoot
        $sourceAndCacheOnSameDrive = [IO.Path]::GetPathRoot($cacheRoot) -eq [IO.Path]::GetPathRoot($modelDir)
        $downloadBytes = if ($sourceAndCacheOnSameDrive) { $remainingDownloadBytes } else { 0 }
        $cachedModelMatches = (Test-Path -LiteralPath $cacheFile -PathType Leaf) -and (Get-Item -LiteralPath $cacheFile).Length -eq $modelSize
        if (-not $cachedModelMatches -and $null -ne $freeBytes -and $freeBytes -lt ($modelSize + $downloadBytes + 128MB)) {
            throw "本机缓存盘剩余空间不足。请先释放空间或选择更小的模型。"
        }
    }

    if (-not [Environment]::Is64BitOperatingSystem) { throw "此准备向导支持 64 位 Windows。请选择 64 位电脑运行此应用。" }
    $runtimeDir = Get-LlamaCppRuntimeTargetDir -ProjectRoot $projectRoot -Profile "win-x64-cpu"
    if (-not (Test-Path -LiteralPath (Join-Path $runtimeDir "llama-server.exe") -PathType Leaf)) {
        $runtimeZip = Join-Path $projectRoot "downloads\runtime\llama-b9518-bin-win-cpu-x64.zip"
        $runtimeSha = "BE03D6447122C86AC91DB85EC5B22746D0649C749CD059A0AA0E9EEEFF93924A"
        $runtimeSize = 16905699L
        if ((-not (Test-Path -LiteralPath $runtimeZip -PathType Leaf)) -or
            (Get-PortableFileSha256 -Path $runtimeZip) -ne $runtimeSha) {
            New-Item -ItemType Directory -Path (Split-Path -Parent $runtimeZip) -Force | Out-Null
            $urls = Get-PortableChinaFriendlyDownloadUrls -Url "https://github.com/ggml-org/llama.cpp/releases/download/b9518/llama-b9518-bin-win-cpu-x64.zip"
            Receive-SetupAsset -Urls $urls -Path $runtimeZip -SizeBytes $runtimeSize -Sha256 $runtimeSha -Stage "runtimeDownload"
        }
        Write-SetupStatus -Stage "runtime"
        Assert-SetupNotCancelled
        & (Join-Path $PSScriptRoot "Prepare-LlamaCppRuntime.ps1") -RuntimeZipUrl $runtimeZip -NoPrompt
        if ($LASTEXITCODE -ne 0) { throw "推理组件准备失败。请查看运行日志。" }
    }
    Write-SetupStatus -Stage "runtime"
    $runtime = Resolve-PortableRuntime -ProjectRoot $projectRoot -Config $config -ModeOverride "cpu"
    $runtimeCheck = Test-PortableRuntimeLaunch -Runtime $runtime
    if ($runtimeCheck.Status -ne "Pass") {
        Write-Warning $runtimeCheck.Detail
        throw "本机未能启动推理组件。请使用应用的诊断功能查看运行时日志。"
    }
    Assert-SetupNotCancelled

    if (-not $installed) {
        $urls = Get-PortableChinaFriendlyDownloadUrls -Url ([string]$entry.downloadUrl)
        Receive-SetupAsset -Urls $urls -Path $modelPath -SizeBytes $entry.sizeBytes -Sha256 $entry.sha256 -Stage "model"
        Write-SetupStatus -Stage "verify"
        Assert-PortableGgufIntegrity -Path $modelPath -Label "Downloaded model" | Out-Null
    }
    Assert-SetupNotCancelled
    Write-SetupStatus -Stage "save"
    Save-PortableFirstRunSelection -ProjectRoot $projectRoot -FileName $file -CatalogEntry $entry
    Write-SetupStatus -Stage "success" -Percent 100
    exit 0
}
catch [OperationCanceledException] {
    Write-SetupStatus -Stage "cancelled"
    exit 2
}
catch {
    Write-SetupStatus -Stage "error" -Detail $_.Exception.Message
    Write-Error -Message $_.Exception.Message -ErrorAction Continue
    exit 1
}
finally {
    if ($ownsMutex) { $mutex.ReleaseMutex() }
    if ($null -ne $mutex) { $mutex.Dispose() }
    if ($cancelPath) { Remove-Item -LiteralPath $cancelPath -Force -ErrorAction SilentlyContinue }
}
