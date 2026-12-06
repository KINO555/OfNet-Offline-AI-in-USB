function Build-LlamaServerArgs {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Config,

        [Parameter(Mandatory = $true)]
        [object]$Runtime,

        [Parameter(Mandatory = $true)]
        [string]$ModelPath,

        [Parameter(Mandatory = $true)]
        [string]$WebPath,

        [string]$ApiKeyFile = "",

        [switch]$ReasoningOff
    )

    $args = @(
        "--model", $ModelPath,
        "--host", ([string]$Config.app.host),
        "--port", ([string][int]$Config.app.port),
        "--ctx-size", ([string][int]$Config.generation.ctxSize),
        "--parallel", ([string][int]$Config.generation.parallel),
        "--n-gpu-layers", ([string][int]$Runtime.GpuLayers),
        "--path", $WebPath
    )

    if ([int]$Config.generation.threads -gt 0) {
        $args += @("--threads", ([string][int]$Config.generation.threads))
    }
    if ($Runtime.PSObject.Properties["Device"] -and -not [string]::IsNullOrWhiteSpace($Runtime.Device)) {
        $args += @("--device", [string]$Runtime.Device)
    }

    if (-not [string]::IsNullOrWhiteSpace($ApiKeyFile)) {
        $args += @("--api-key-file", $ApiKeyFile)
    }
    if ($ReasoningOff) {
        $args += @("--reasoning", "off")
    }

    return $args
}

function Quote-PortableProcessArgument {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Argument
    )

    if ($Argument -notmatch '[\s"]') {
        return $Argument
    }

    return '"' + ($Argument -replace '"', '\"') + '"'
}

function Join-PortableProcessArguments {
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$Arguments
    )

    return (($Arguments | ForEach-Object { Quote-PortableProcessArgument -Argument $_ }) -join " ")
}

function Quote-PortablePowerShellLiteral {
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [string]$Value
    )

    return "'" + ($Value -replace "'", "''") + "'"
}

function Start-PortablePowerShellScriptProcess {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ScriptPath,

        [string[]]$Arguments = @(),

        [Parameter(Mandatory = $true)]
        [string]$WorkingDirectory,

        [Parameter(Mandatory = $true)]
        [string]$OutputLogPath,

        [Parameter(Mandatory = $true)]
        [string]$ErrorLogPath
    )

    if (-not (Test-Path -LiteralPath $ScriptPath -PathType Leaf)) {
        throw "PowerShell script not found: $ScriptPath"
    }

    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $OutputLogPath) | Out-Null
    $tokens = New-Object Collections.Generic.List[string]
    $tokens.Add("& " + (Quote-PortablePowerShellLiteral -Value $ScriptPath))
    foreach ($argument in @($Arguments)) {
        if ($argument -match '^-[A-Za-z][A-Za-z0-9]*$') {
            $tokens.Add($argument)
        }
        else {
            $tokens.Add((Quote-PortablePowerShellLiteral -Value $argument))
        }
    }

    $command = ($tokens -join " ") +
        " 1>> " + (Quote-PortablePowerShellLiteral -Value $OutputLogPath) +
        " 2>> " + (Quote-PortablePowerShellLiteral -Value $ErrorLogPath)
    $encodedCommand = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
    $powerShellExe = Join-Path $PSHOME "powershell.exe"
    if (-not (Test-Path -LiteralPath $powerShellExe -PathType Leaf)) {
        $powerShellExe = "powershell.exe"
    }

    $startInfo = New-Object Diagnostics.ProcessStartInfo
    $startInfo.FileName = $powerShellExe
    $startInfo.Arguments = "-NoProfile -ExecutionPolicy Bypass -EncodedCommand $encodedCommand"
    $startInfo.WorkingDirectory = $WorkingDirectory
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true

    $process = New-Object Diagnostics.Process
    $process.StartInfo = $startInfo
    if (-not $process.Start()) {
        $process.Dispose()
        throw "Windows did not start the PowerShell child process."
    }
    return $process
}

function Start-PortableLlamaServer {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ServerExe,

        [Parameter(Mandatory = $true)]
        [string[]]$Arguments,

        [Parameter(Mandatory = $true)]
        [string]$WorkingDirectory,

        [Parameter(Mandatory = $true)]
        [string]$BackendLogPath
    )

    if (-not (Test-Path -LiteralPath $ServerExe)) {
        throw "llama-server.exe not found: $ServerExe"
    }

    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $BackendLogPath) | Out-Null
    $backendErrorLogPath = [IO.Path]::Combine(
        [IO.Path]::GetDirectoryName($BackendLogPath),
        ([IO.Path]::GetFileNameWithoutExtension($BackendLogPath) + ".error.log")
    )

    $effectiveArguments = @($Arguments)
    if ($effectiveArguments -notcontains "--log-file") {
        $effectiveArguments += @("--log-file", $BackendLogPath)
    }
    if ($effectiveArguments -notcontains "--log-colors") {
        $effectiveArguments += @("--log-colors", "off")
    }
    $argumentLine = Join-PortableProcessArguments -Arguments $effectiveArguments

    $errorHeader = "==== backend launcher {0} ====`r`nNative backend diagnostics are written to backend.log." -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
    Set-Content -LiteralPath $backendErrorLogPath -Value $errorHeader -Encoding UTF8

    $startInfo = New-Object Diagnostics.ProcessStartInfo
    $startInfo.FileName = $ServerExe
    $startInfo.Arguments = $argumentLine
    $startInfo.WorkingDirectory = $WorkingDirectory
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true

    $process = New-Object Diagnostics.Process
    $process.StartInfo = $startInfo
    try {
        if (-not $process.Start()) {
            throw "Windows did not start llama-server.exe."
        }
    }
    catch {
        Add-Content -LiteralPath $backendErrorLogPath -Value $_.Exception.Message -Encoding UTF8
        $process.Dispose()
        throw
    }

    return [pscustomobject]@{
        Process = $process
        BackendLogPath = $BackendLogPath
        BackendErrorLogPath = $backendErrorLogPath
        ArgumentLine = $argumentLine
    }
}
