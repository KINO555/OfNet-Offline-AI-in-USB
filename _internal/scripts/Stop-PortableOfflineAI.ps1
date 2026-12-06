$ErrorActionPreference = "Stop"

try {
    [Console]::OutputEncoding = New-Object Text.UTF8Encoding($false)
}
catch {
}

function Test-PortablePathUnderRoot {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,

        [Parameter(Mandatory = $true)]
        [string]$Root
    )

    if ([string]::IsNullOrWhiteSpace($Path)) {
        return $false
    }

    try {
        $resolvedPath = [IO.Path]::GetFullPath($Path)
        $resolvedRoot = [IO.Path]::GetFullPath($Root).TrimEnd("\", "/")
        $rootPrefix = $resolvedRoot + [IO.Path]::DirectorySeparatorChar
        return $resolvedPath.Equals($resolvedRoot, [StringComparison]::OrdinalIgnoreCase) -or
            $resolvedPath.StartsWith($rootPrefix, [StringComparison]::OrdinalIgnoreCase)
    }
    catch {
        return $false
    }
}

function Get-PortableListeningEndpoints {
    param(
        [Parameter(Mandatory = $true)]
        [int[]]$Ports
    )

    $items = New-Object Collections.Generic.List[object]
    $output = & netstat -ano -p tcp 2>$null
    foreach ($line in $output) {
        foreach ($port in $Ports) {
            if ($line -match "^\s*TCP\s+127\.0\.0\.1:$port\s+\S+\s+LISTENING\s+(\d+)\s*$") {
                $items.Add([pscustomobject]@{
                    Port = $port
                    ProcessId = [int]$matches[1]
                })
            }
            elseif ($line -match "^\s*TCP\s+\[::1\]:$port\s+\S+\s+LISTENING\s+(\d+)\s*$") {
                $items.Add([pscustomobject]@{
                    Port = $port
                    ProcessId = [int]$matches[1]
                })
            }
        }
    }

    return @($items.ToArray() | Sort-Object Port, ProcessId -Unique)
}

function Get-PortableProcessCommandLine {
    param(
        [Parameter(Mandatory = $true)]
        [int]$ProcessId
    )

    try {
        $item = Get-CimInstance -ClassName Win32_Process -Filter "ProcessId = $ProcessId" -ErrorAction Stop
        return [string]$item.CommandLine
    }
    catch {
        try {
            $item = Get-WmiObject -Class Win32_Process -Filter "ProcessId = $ProcessId" -ErrorAction Stop
            return [string]$item.CommandLine
        }
        catch {
            return ""
        }
    }
}

function Stop-PortableProcessSafely {
    param(
        [Parameter(Mandatory = $true)]
        [int]$ProcessId,

        [Parameter(Mandatory = $true)]
        [int]$Port,

        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot,

        [Parameter(Mandatory = $true)]
        [int]$AppPort,

        [Parameter(Mandatory = $true)]
        [int]$OcrPort
    )

    $process = Get-Process -Id $ProcessId -ErrorAction SilentlyContinue
    if ($null -eq $process) {
        Write-Host "[Skipped] PID $ProcessId no longer exists."
        return
    }

    $path = ""
    try {
        $path = [string]$process.Path
    }
    catch {
        $path = ""
    }

    $name = [string]$process.ProcessName
    $commandLine = Get-PortableProcessCommandLine -ProcessId $ProcessId
    $isProjectProcess = Test-PortablePathUnderRoot -Path $path -Root $ProjectRoot
    $isLlamaServer = $name -eq "llama-server" -and $Port -eq $AppPort -and $isProjectProcess
    $isOcrServer = $name -eq "powershell" -and
        $Port -eq $OcrPort -and
        $commandLine.IndexOf("Start-OcrServer.ps1", [StringComparison]::OrdinalIgnoreCase) -ge 0 -and
        $commandLine.IndexOf($ProjectRoot, [StringComparison]::OrdinalIgnoreCase) -ge 0

    if (-not $isLlamaServer -and -not $isOcrServer) {
        Write-Host "[Skipped] PID $ProcessId on port $Port is not a recognized PortableOfflineAI service: $name $path" -ForegroundColor Yellow
        return
    }

    Write-Host "[Stop] Port $Port PID $ProcessId $name"
    if (-not [string]::IsNullOrWhiteSpace($path)) {
        Write-Host "       $path"
    }

    Stop-Process -Id $ProcessId -Force -ErrorAction SilentlyContinue
}

try {
    $ScriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
    $ProjectRoot = Split-Path -Parent $ScriptRoot
    $LibRoot = Join-Path $ScriptRoot "lib"

    . (Join-Path $LibRoot "Config.ps1")
    . (Join-Path $LibRoot "FileIntegrity.ps1")
    . (Join-Path $LibRoot "Security.ps1")
    . (Join-Path $LibRoot "WebConfig.ps1")
    . (Join-Path $LibRoot "DocumentExtraction.ps1")

    $config = Get-PortableConfig -ProjectRoot $ProjectRoot
    Clear-PortableSessionSecurityContext -ProjectRoot $ProjectRoot
    $webPath = Resolve-PortablePath -ProjectRoot $ProjectRoot -Path ([string]$config.web.path)
    Clear-PortableWebRuntimeApiKey -WebPath $webPath
    $ports = @([int]$config.app.port)
    if (($config.ocr.enabled -and $config.ocr.serviceEnabled) -or (Test-PortableDocumentExtractionEnabled -Config $config)) {
        $ports += [int]$config.ocr.servicePort
    }

    Write-Host "Project root: $ProjectRoot"
    Write-Host ("Checking local ports: {0}" -f (($ports | Sort-Object -Unique) -join ", "))
    Write-Host ""

    $listeners = Get-PortableListeningEndpoints -Ports $ports
    if ($listeners.Count -eq 0) {
        Write-Host "No PortableOfflineAI local services are listening on the configured ports." -ForegroundColor Green
        exit 0
    }

    foreach ($endpoint in $listeners) {
        Stop-PortableProcessSafely `
            -ProcessId ([int]$endpoint.ProcessId) `
            -Port ([int]$endpoint.Port) `
            -ProjectRoot $ProjectRoot `
            -AppPort ([int]$config.app.port) `
            -OcrPort ([int]$config.ocr.servicePort)
    }

    Write-Host ""
    Write-Host "Stop request finished." -ForegroundColor Green
    exit 0
}
catch {
    Write-Host "[ERROR] $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
