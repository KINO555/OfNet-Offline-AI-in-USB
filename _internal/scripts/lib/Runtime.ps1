function Resolve-PortableRuntime {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot,

        [Parameter(Mandatory = $true)]
        [object]$Config,

        [bool]$Is64BitOS = [Environment]::Is64BitOperatingSystem,

        [string]$ModeOverride = ""
    )

    $mode = ([string]$Config.runtime.mode).Trim().ToLowerInvariant()
    if (-not [string]::IsNullOrWhiteSpace($ModeOverride)) {
        $mode = $ModeOverride
    }
    if ([string]::IsNullOrWhiteSpace($mode)) {
        $mode = "auto"
    }

    $name = $null
    $effectiveMode = $mode
    $gpuLayers = 0

    switch ($mode) {
        "auto" {
            $effectiveMode = "cpu"
            if ($Is64BitOS) {
                $name = "win-x64-cpu"
            }
            else {
                $name = "win-x86-cpu"
            }
        }
        "cpu" {
            if ($Is64BitOS) {
                $name = "win-x64-cpu"
            }
            else {
                $name = "win-x86-cpu"
            }
        }
        "cuda" {
            if (-not $Is64BitOS) {
                throw "CUDA GPU mode requires 64-bit Windows. Use runtime.mode = cpu on 32-bit Windows."
            }
            $name = "win-x64-cuda"
            $gpuLayers = [int]$Config.runtime.nGpuLayers
        }
        "vulkan" {
            if (-not $Is64BitOS) {
                throw "Vulkan GPU mode requires 64-bit Windows. Use runtime.mode = cpu on 32-bit Windows."
            }
            $name = "win-x64-vulkan"
            $gpuLayers = [int]$Config.runtime.nGpuLayers
        }
        default {
            throw "Unsupported runtime.mode: $mode. Valid values: auto, cpu, cuda, vulkan."
        }
    }

    $runtimeDir = Join-Path $ProjectRoot (Join-Path "runtime\llama.cpp" $name)
    $serverExe = Join-Path $runtimeDir "llama-server.exe"

    return [pscustomobject]@{
        Name = $name
        Mode = $effectiveMode
        Directory = $runtimeDir
        ServerExe = $serverExe
        GpuLayers = $gpuLayers
        Device = ""
        Is64BitOS = $Is64BitOS
    }
}

function Get-PortableStartupRuntimeCandidates {
    param(
        [Parameter(Mandatory = $true)] [string]$ProjectRoot,
        [Parameter(Mandatory = $true)] [object]$Config
    )

    $mode = ([string]$Config.runtime.mode).Trim().ToLowerInvariant()
    if ($mode -eq "auto" -and [Environment]::Is64BitOperatingSystem -and $Config.runtime.nGpuLayers -gt 0) {
        $vulkan = Resolve-PortableRuntime -ProjectRoot $ProjectRoot -Config $Config -ModeOverride "vulkan"
        if (Test-Path -LiteralPath $vulkan.ServerExe -PathType Leaf) { $vulkan }
    }
    if ($mode -in @("cuda", "vulkan")) {
        if ([Environment]::Is64BitOperatingSystem) {
            Resolve-PortableRuntime -ProjectRoot $ProjectRoot -Config $Config
        }
        Resolve-PortableRuntime -ProjectRoot $ProjectRoot -Config $Config -ModeOverride "cpu"
        return
    }
    Resolve-PortableRuntime -ProjectRoot $ProjectRoot -Config $Config
}

function Assert-PortableRuntimeExists {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Runtime
    )

    if (-not (Test-Path -LiteralPath $Runtime.ServerExe)) {
        throw "llama.cpp backend not found: $($Runtime.ServerExe)`nPut llama-server.exe and its DLL files into runtime\llama.cpp\$($Runtime.Name)\."
    }
}

function Get-PortableRuntimeExitHint {
    param([Nullable[int]]$ExitCode)

    if ($null -eq $ExitCode) {
        return "The backend exited before reporting a normal exit code. This often means Windows blocked startup before llama.cpp could write logs."
    }

    switch ([int]$ExitCode) {
        -1073741515 { return "Windows could not load a required DLL. Install or bundle Microsoft Visual C++ Redistributable 2015-2022 x64." }
        -1073741795 { return "The CPU may not support an instruction used by this llama.cpp build. Try a more generic CPU runtime or a newer computer." }
        -1073741819 { return "The backend crashed with an access violation. Check antivirus/security software and try a different llama.cpp runtime build." }
        default { return "Check backend.error.log. If it is empty, suspect missing VC++ runtime, old CPU instructions, or security software blocking the executable." }
    }
}

function Test-PortableRuntimeLaunch {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Runtime,

        [int]$TimeoutSeconds = 15,
        [string]$Arguments = "--version"
    )

    if (-not (Test-Path -LiteralPath $Runtime.ServerExe -PathType Leaf)) {
        return [pscustomobject]@{
            Status = "Fail"
            Detail = "Missing llama-server.exe: $($Runtime.ServerExe)"
            ExitCode = $null
            Output = ""
            Error = ""
        }
    }

    $process = $null
    try {
        # Start-Process can crash when a host passes both Path and PATH in its
        # environment block. ProcessStartInfo inherits that block without first
        # copying it into PowerShell's case-insensitive environment dictionary.
        $startInfo = New-Object Diagnostics.ProcessStartInfo
        $startInfo.FileName = $Runtime.ServerExe
        $startInfo.Arguments = $Arguments
        $startInfo.WorkingDirectory = $Runtime.Directory
        $startInfo.UseShellExecute = $false
        $startInfo.CreateNoWindow = $true
        $startInfo.RedirectStandardOutput = $true
        $startInfo.RedirectStandardError = $true

        $process = New-Object Diagnostics.Process
        $process.StartInfo = $startInfo
        if (-not $process.Start()) {
            throw "Windows did not start the backend process."
        }

        $stdoutTask = $process.StandardOutput.ReadToEndAsync()
        $stderrTask = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit($TimeoutSeconds * 1000)) {
            Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue
            return [pscustomobject]@{
                Status = "Fail"
                Detail = "llama-server.exe --version did not finish within $TimeoutSeconds seconds."
                ExitCode = $null
                Output = ""
                Error = "Runtime launch check timed out."
            }
        }

        $process.WaitForExit()
        $exitCode = [int]$process.ExitCode
        $output = $stdoutTask.Result.Trim()
        $errorText = $stderrTask.Result.Trim()

        if ($exitCode -eq 0) {
            return [pscustomobject]@{
                Status = "Pass"
                Detail = "llama-server.exe can run. $output"
                ExitCode = $exitCode
                Output = $output
                Error = $errorText
            }
        }

        return [pscustomobject]@{
            Status = "Fail"
                Detail = "llama-server.exe $Arguments exited with code $exitCode. $(Get-PortableRuntimeExitHint -ExitCode $exitCode) $errorText"
            ExitCode = $exitCode
            Output = $output
            Error = $errorText
        }
    }
    catch {
        return [pscustomobject]@{
            Status = "Fail"
            Detail = "Could not launch llama-server.exe: $($_.Exception.Message). $(Get-PortableRuntimeExitHint -ExitCode $null)"
            ExitCode = $null
            Output = ""
            Error = $_.Exception.Message
        }
    }
    finally {
        if ($null -ne $process) {
            $process.Dispose()
        }
    }
}

function Get-PortableVulkanDevice {
    param(
        [Parameter(Mandatory = $true)] [object]$Runtime,
        [Parameter(Mandatory = $true)] [long]$ModelBytes,
        [Parameter(Mandatory = $true)] [int]$ContextSize
    )

    $probe = Test-PortableRuntimeLaunch -Runtime $Runtime -Arguments "--list-devices" -TimeoutSeconds 8
    if ($probe.Status -ne "Pass") { return $null }

    # Prefer a discrete card with room for both the weights and inference buffers.
    $minimumMiB = [Math]::Ceiling($ModelBytes / 1MB) + 768 + [Math]::Ceiling($ContextSize / 8)
    $devices = foreach ($line in ($probe.Output -split '\r?\n')) {
        if ($line -match '^\s*(Vulkan\d+): (.+) \(\d+ MiB, (\d+) MiB free\)\s*$') {
            $id, $name, $free = $Matches[1], $Matches[2], [int]$Matches[3]
            if ($free -ge $minimumMiB -and $name -match 'NVIDIA|GeForce|Quadro|Radeon\s+(RX|PRO)\b|Intel.*\bArc.*[AB]\d{3}\b') {
                [pscustomobject]@{ Id = $id; Name = $name; FreeMiB = $free }
            }
        }
    }
    return $devices | Sort-Object FreeMiB -Descending | Select-Object -First 1
}

function Test-PortableRuntimeCapability {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Runtime,

        [Parameter(Mandatory = $true)]
        [string]$Flag,

        [int]$TimeoutSeconds = 15
    )

    if (-not (Test-Path -LiteralPath $Runtime.ServerExe -PathType Leaf)) {
        return [pscustomobject]@{
            Supported = $false
            Checked = $false
            Detail = "Runtime executable is missing."
        }
    }

    $process = $null
    try {
        $startInfo = New-Object Diagnostics.ProcessStartInfo
        $startInfo.FileName = $Runtime.ServerExe
        $startInfo.Arguments = "--help"
        $startInfo.WorkingDirectory = $Runtime.Directory
        $startInfo.UseShellExecute = $false
        $startInfo.CreateNoWindow = $true
        $startInfo.RedirectStandardOutput = $true
        $startInfo.RedirectStandardError = $true

        $process = New-Object Diagnostics.Process
        $process.StartInfo = $startInfo
        if (-not $process.Start()) {
            throw "Windows did not start the backend help probe."
        }

        $stdoutTask = $process.StandardOutput.ReadToEndAsync()
        $stderrTask = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit($TimeoutSeconds * 1000)) {
            Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue
            return [pscustomobject]@{
                Supported = $false
                Checked = $false
                Detail = "Runtime capability check timed out."
            }
        }

        $process.WaitForExit()
        $helpText = ([string]$stdoutTask.Result) + "`n" + ([string]$stderrTask.Result)
        return [pscustomobject]@{
            Supported = ($helpText.IndexOf($Flag, [StringComparison]::OrdinalIgnoreCase) -ge 0)
            Checked = $true
            Detail = $(if ($helpText.IndexOf($Flag, [StringComparison]::OrdinalIgnoreCase) -ge 0) { "Runtime supports $Flag." } else { "Runtime does not advertise $Flag." })
        }
    }
    catch {
        return [pscustomobject]@{
            Supported = $false
            Checked = $false
            Detail = "Could not inspect runtime capabilities: $($_.Exception.Message)"
        }
    }
    finally {
        if ($null -ne $process) {
            $process.Dispose()
        }
    }
}
