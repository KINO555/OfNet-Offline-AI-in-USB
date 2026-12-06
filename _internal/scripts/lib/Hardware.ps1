function Get-PortableHardwareClassItems {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ClassName
    )

    try {
        $cim = Get-Command Get-CimInstance -ErrorAction SilentlyContinue
        if ($null -ne $cim) {
            return @(Get-CimInstance -ClassName $ClassName -OperationTimeoutSec 4 -ErrorAction Stop)
        }
    }
    catch {
    }

    try {
        $wmi = Get-Command Get-WmiObject -ErrorAction SilentlyContinue
        if ($null -ne $wmi) {
            return @(Get-WmiObject -Class $ClassName -ErrorAction Stop)
        }
    }
    catch {
    }

    return @()
}

function Get-PortableNativeMemoryStatus {
    if ($null -eq ("PortableOfflineAINativeMemory" -as [type])) {
        try {
            Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;

public static class PortableOfflineAINativeMemory
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Auto)]
    private class MEMORYSTATUSEX
    {
        public uint dwLength = (uint)Marshal.SizeOf(typeof(MEMORYSTATUSEX));
        public uint dwMemoryLoad;
        public ulong ullTotalPhys;
        public ulong ullAvailPhys;
        public ulong ullTotalPageFile;
        public ulong ullAvailPageFile;
        public ulong ullTotalVirtual;
        public ulong ullAvailVirtual;
        public ulong ullAvailExtendedVirtual;
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Auto, SetLastError = true)]
    private static extern bool GlobalMemoryStatusEx([In, Out] MEMORYSTATUSEX buffer);

    public static ulong[] Read()
    {
        MEMORYSTATUSEX status = new MEMORYSTATUSEX();
        if (!GlobalMemoryStatusEx(status))
            return new ulong[] { 0, 0 };
        return new ulong[] { status.ullTotalPhys, status.ullAvailPhys };
    }
}
"@ -ErrorAction Stop
        }
        catch {
            return [pscustomobject]@{ TotalBytes = [int64]0; AvailableBytes = [int64]0 }
        }
    }

    try {
        $values = [PortableOfflineAINativeMemory]::Read()
        return [pscustomobject]@{
            TotalBytes = [int64]$values[0]
            AvailableBytes = [int64]$values[1]
        }
    }
    catch {
        return [pscustomobject]@{ TotalBytes = [int64]0; AvailableBytes = [int64]0 }
    }
}

function Get-PortableDriveFreeSpace {
    param([string]$Path)

    if ([string]::IsNullOrWhiteSpace($Path)) {
        return $null
    }

    $freeSpaceCommand = Get-Command Get-PortableAvailableFreeSpace -ErrorAction SilentlyContinue
    if ($null -ne $freeSpaceCommand) {
        return Get-PortableAvailableFreeSpace -Path $Path
    }

    try {
        $root = [IO.Path]::GetPathRoot([IO.Path]::GetFullPath($Path))
        return [int64](New-Object IO.DriveInfo $root).AvailableFreeSpace
    }
    catch {
        return $null
    }
}

function Get-PortableInstalledRuntimeModes {
    param([string]$ProjectRoot = "")

    if ([string]::IsNullOrWhiteSpace($ProjectRoot)) {
        return @()
    }

    $profiles = @(
        @{ Mode = "cpu"; Name = $(if ([Environment]::Is64BitOperatingSystem) { "win-x64-cpu" } else { "win-x86-cpu" }) },
        @{ Mode = "cuda"; Name = "win-x64-cuda" },
        @{ Mode = "vulkan"; Name = "win-x64-vulkan" }
    )
    $modes = New-Object Collections.Generic.List[string]
    foreach ($profile in $profiles) {
        $server = Join-Path $ProjectRoot (Join-Path ("runtime\llama.cpp\" + $profile.Name) "llama-server.exe")
        if (Test-Path -LiteralPath $server -PathType Leaf) {
            $modes.Add([string]$profile.Mode)
        }
    }

    return @($modes.ToArray())
}

function Get-PortableHardwareProfile {
    param(
        [string]$ProjectRoot = "",
        [string]$CachePath = ""
    )

    $memory = Get-PortableNativeMemoryStatus
    $processors = Get-PortableHardwareClassItems -ClassName "Win32_Processor"
    $videoControllers = Get-PortableHardwareClassItems -ClassName "Win32_VideoController"

    $cpuNames = @(
        $processors |
            ForEach-Object { ([string]$_.Name).Trim() } |
            Where-Object { -not [string]::IsNullOrWhiteSpace($_) } |
            Sort-Object -Unique
    )
    if ($cpuNames.Count -eq 0) {
        try {
            $cpuNames = @(([string](Get-ItemProperty -LiteralPath "HKLM:\HARDWARE\DESCRIPTION\System\CentralProcessor\0" -Name ProcessorNameString -ErrorAction Stop).ProcessorNameString).Trim())
        }
        catch {
            $cpuNames = @("Unknown CPU")
        }
    }

    $physicalCores = 0
    $logicalProcessors = 0
    foreach ($processor in $processors) {
        $physicalCores += [int]$processor.NumberOfCores
        $logicalProcessors += [int]$processor.NumberOfLogicalProcessors
    }
    if ($logicalProcessors -le 0) {
        [void][int]::TryParse([string]$env:NUMBER_OF_PROCESSORS, [ref]$logicalProcessors)
    }
    if ($logicalProcessors -le 0) {
        $logicalProcessors = 1
    }
    if ($physicalCores -le 0) {
        $physicalCores = $logicalProcessors
    }

    $gpus = New-Object Collections.Generic.List[object]
    foreach ($video in $videoControllers) {
        $name = ([string]$video.Name).Trim()
        if ([string]::IsNullOrWhiteSpace($name)) {
            continue
        }

        $adapterBytes = [int64]0
        try { $adapterBytes = [int64]$video.AdapterRAM } catch {}
        $gpus.Add([pscustomobject]@{
            Name = $name
            AdapterMemoryBytes = $adapterBytes
            AdapterMemoryGB = $(if ($adapterBytes -gt 0) { [Math]::Round($adapterBytes / 1GB, 1) } else { 0 })
        })
    }

    if ([string]::IsNullOrWhiteSpace($CachePath) -and -not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        $CachePath = Join-Path $env:LOCALAPPDATA "PortableOfflineAI\models"
    }

    $totalMemoryBytes = [int64]$memory.TotalBytes
    $availableMemoryBytes = [int64]$memory.AvailableBytes
    return [pscustomobject]@{
        SchemaVersion = 1
        CapturedAt = (Get-Date -Format "s")
        Is64BitOS = [Environment]::Is64BitOperatingSystem
        Is64BitProcess = [Environment]::Is64BitProcess
        OsVersion = [Environment]::OSVersion.VersionString
        CpuName = ($cpuNames -join " / ")
        PhysicalCores = $physicalCores
        LogicalProcessors = $logicalProcessors
        TotalMemoryBytes = $totalMemoryBytes
        AvailableMemoryBytes = $availableMemoryBytes
        TotalMemoryGB = $(if ($totalMemoryBytes -gt 0) { [Math]::Round($totalMemoryBytes / 1GB, 1) } else { 0 })
        AvailableMemoryGB = $(if ($availableMemoryBytes -gt 0) { [Math]::Round($availableMemoryBytes / 1GB, 1) } else { 0 })
        Gpus = @($gpus.ToArray())
        InstalledRuntimeModes = @(Get-PortableInstalledRuntimeModes -ProjectRoot $ProjectRoot)
        ProjectDriveFreeBytes = $(if (-not [string]::IsNullOrWhiteSpace($ProjectRoot)) { Get-PortableDriveFreeSpace -Path $ProjectRoot } else { $null })
        CacheDriveFreeBytes = $(if (-not [string]::IsNullOrWhiteSpace($CachePath)) { Get-PortableDriveFreeSpace -Path $CachePath } else { $null })
    }
}

function Get-PortableRecommendedThreadCount {
    param([int]$LogicalProcessors)

    if ($LogicalProcessors -le 2) {
        return 1
    }
    return [Math]::Max(1, [Math]::Min(12, $LogicalProcessors - 1))
}

function Get-PortableRecommendedHardwareProfile {
    param(
        [Parameter(Mandatory = $true)]
        [object]$HardwareProfile
    )

    $memoryGB = [double]$HardwareProfile.TotalMemoryGB
    $threads = Get-PortableRecommendedThreadCount -LogicalProcessors ([int]$HardwareProfile.LogicalProcessors)

    if (-not [bool]$HardwareProfile.Is64BitOS) {
        return [pscustomobject]@{
            Id = "legacy-32bit"
            Name = "32 位实验配置"
            Description = "仅建议 0.5B-1.5B 小模型；32 位地址空间不适合常见 3B/7B 模型。"
            CtxSize = 1024
            MaxTokens = 512
            MaxHistoryMessages = 2
            PromptReserveTokens = 256
            KnowledgeMaxChunks = 3
            KnowledgeMaxChars = 800
            Threads = [Math]::Min(2, $threads)
            RuntimeMode = "cpu"
        }
    }

    if ($memoryGB -gt 0 -and $memoryGB -lt 11.5) {
        return [pscustomobject]@{
            Id = "stable-8gb"
            Name = "8GB 稳定配置"
            Description = "适合 1.5B-3B Q4 模型，优先保证陌生电脑上的启动成功率。"
            CtxSize = 2048
            MaxTokens = 768
            MaxHistoryMessages = 4
            PromptReserveTokens = 384
            KnowledgeMaxChunks = 4
            KnowledgeMaxChars = 1200
            Threads = [Math]::Min(6, $threads)
            RuntimeMode = "cpu"
        }
    }

    if ($memoryGB -gt 0 -and $memoryGB -lt 24) {
        return [pscustomobject]@{
            Id = "balanced-16gb"
            Name = "16GB 平衡配置"
            Description = "适合 3B-8B Q4 模型，可使用较长上下文和更多知识库片段。"
            CtxSize = 4096
            MaxTokens = 1536
            MaxHistoryMessages = 8
            PromptReserveTokens = 512
            KnowledgeMaxChunks = 5
            KnowledgeMaxChars = 2000
            Threads = [Math]::Min(8, $threads)
            RuntimeMode = "cpu"
        }
    }

    if ($memoryGB -ge 24) {
        return [pscustomobject]@{
            Id = "large-32gb"
            Name = "32GB+ 长上下文配置"
            Description = "适合 7B-14B Q4 模型和较多资料；上下文越大，内存占用和首字延迟越高。"
            CtxSize = 8192
            MaxTokens = 2048
            MaxHistoryMessages = 12
            PromptReserveTokens = 768
            KnowledgeMaxChunks = 6
            KnowledgeMaxChars = 3200
            Threads = $threads
            RuntimeMode = "cpu"
        }
    }

    return [pscustomobject]@{
        Id = "portable-safe"
        Name = "通用保守配置"
        Description = "无法读取内存信息时采用 2048 上下文和 CPU 模式。"
        CtxSize = 2048
        MaxTokens = 768
        MaxHistoryMessages = 4
        PromptReserveTokens = 384
        KnowledgeMaxChunks = 4
        KnowledgeMaxChars = 1200
        Threads = [Math]::Min(6, $threads)
        RuntimeMode = "cpu"
    }
}

function Set-PortableObjectPropertyValue {
    param(
        [Parameter(Mandatory = $true)] [object]$Object,
        [Parameter(Mandatory = $true)] [string]$Name,
        [Parameter(Mandatory = $true)] [AllowNull()] [object]$Value
    )

    if ($null -eq ($Object.PSObject.Properties | Where-Object { $_.Name -eq $Name } | Select-Object -First 1)) {
        $Object | Add-Member -MemberType NoteProperty -Name $Name -Value $Value -Force
    }
    else {
        $Object.$Name = $Value
    }
}

function Set-PortableRecommendedHardwareProfile {
    param(
        [Parameter(Mandatory = $true)] [string]$ProjectRoot,
        [Parameter(Mandatory = $true)] [object]$RecommendedProfile,
        [string]$RuntimeMode = ""
    )

    $config = Get-PortableConfig -ProjectRoot $ProjectRoot
    Set-PortableObjectPropertyValue -Object $config.hardware -Name "profile" -Value ([string]$RecommendedProfile.Id)
    Set-PortableObjectPropertyValue -Object $config.generation -Name "ctxSize" -Value ([int]$RecommendedProfile.CtxSize)
    Set-PortableObjectPropertyValue -Object $config.generation -Name "threads" -Value ([int]$RecommendedProfile.Threads)
    Set-PortableObjectPropertyValue -Object $config.generation -Name "maxTokens" -Value ([int]$RecommendedProfile.MaxTokens)
    Set-PortableObjectPropertyValue -Object $config.generation -Name "maxHistoryMessages" -Value ([int]$RecommendedProfile.MaxHistoryMessages)
    Set-PortableObjectPropertyValue -Object $config.generation -Name "promptReserveTokens" -Value ([int]$RecommendedProfile.PromptReserveTokens)
    Set-PortableObjectPropertyValue -Object $config.knowledge -Name "maxChunks" -Value ([int]$RecommendedProfile.KnowledgeMaxChunks)
    Set-PortableObjectPropertyValue -Object $config.knowledge -Name "maxChars" -Value ([int]$RecommendedProfile.KnowledgeMaxChars)

    if (-not [string]::IsNullOrWhiteSpace($RuntimeMode)) {
        $normalizedMode = $RuntimeMode.Trim().ToLowerInvariant()
        if ($normalizedMode -notin @("auto", "cpu", "cuda", "vulkan")) {
            throw "Unsupported runtime mode: $RuntimeMode"
        }
        Set-PortableObjectPropertyValue -Object $config.runtime -Name "mode" -Value $normalizedMode
    }

    Save-PortableConfig -ProjectRoot $ProjectRoot -Config $config | Out-Null
    return Get-PortableConfig -ProjectRoot $ProjectRoot
}

function Write-PortableHardwareReport {
    param(
        [Parameter(Mandatory = $true)] [object]$HardwareProfile,
        [Parameter(Mandatory = $true)] [object]$RecommendedProfile
    )

    Write-Host ""
    Write-Host "硬件检测（仅在本机读取，不会联网）" -ForegroundColor Cyan
    Write-Host "--------------------------------"
    Write-Host ("Windows：{0} 位" -f $(if ($HardwareProfile.Is64BitOS) { 64 } else { 32 }))
    Write-Host ("CPU：{0}" -f $HardwareProfile.CpuName)
    Write-Host ("核心：{0} 个物理核心 / {1} 个逻辑处理器" -f $HardwareProfile.PhysicalCores, $HardwareProfile.LogicalProcessors)
    if ([double]$HardwareProfile.TotalMemoryGB -gt 0) {
        Write-Host ("内存：{0:N1} GB，总空闲约 {1:N1} GB" -f $HardwareProfile.TotalMemoryGB, $HardwareProfile.AvailableMemoryGB)
    }
    else {
        Write-Host "内存：Windows 未返回容量，使用保守建议" -ForegroundColor Yellow
    }

    if (@($HardwareProfile.Gpus).Count -gt 0) {
        Write-Host ("显卡：{0}" -f ((@($HardwareProfile.Gpus) | ForEach-Object { $_.Name }) -join " / "))
    }
    else {
        Write-Host "显卡：未检测到可识别信息；CPU 模式仍可使用"
    }

    Write-Host ("已安装后端：{0}" -f $(if (@($HardwareProfile.InstalledRuntimeModes).Count -gt 0) { @($HardwareProfile.InstalledRuntimeModes) -join ", " } else { "无" }))
    Write-Host ""
    Write-Host ("推荐：{0}" -f $RecommendedProfile.Name) -ForegroundColor Green
    Write-Host $RecommendedProfile.Description
    Write-Host ("上下文 {0} / 输出 {1} / 历史 {2} 条 / 资料注入 {3} 字 / 线程 {4}" -f $RecommendedProfile.CtxSize, $RecommendedProfile.MaxTokens, $RecommendedProfile.MaxHistoryMessages, $RecommendedProfile.KnowledgeMaxChars, $RecommendedProfile.Threads)
}
