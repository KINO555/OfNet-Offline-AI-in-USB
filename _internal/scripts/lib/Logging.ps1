function Invoke-PortableLogRotation {
    param(
        [Parameter(Mandatory = $true)]
        [string]$LogsDir,

        [int64]$MaximumBytes = 5242880,

        [int]$KeepFiles = 3
    )

    if ($KeepFiles -lt 1) {
        return
    }

    foreach ($name in @("startup.log", "frontend.log", "backend.log", "backend.error.log", "ocr.log", "ocr.error.log")) {
        $path = Join-Path $LogsDir $name
        if (-not (Test-Path -LiteralPath $path -PathType Leaf) -or (Get-Item -LiteralPath $path).Length -lt $MaximumBytes) {
            continue
        }

        for ($index = $KeepFiles; $index -ge 2; $index--) {
            $older = "$path.$($index - 1)"
            $newer = "$path.$index"
            if (Test-Path -LiteralPath $older -PathType Leaf) {
                Move-Item -LiteralPath $older -Destination $newer -Force
            }
        }
        Move-Item -LiteralPath $path -Destination "$path.1" -Force
    }
}

function Initialize-PortableLogging {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot
    )

    $logsDir = Join-Path $ProjectRoot "logs"
    New-Item -ItemType Directory -Force -Path $logsDir | Out-Null
    Invoke-PortableLogRotation -LogsDir $logsDir

    $script:PortableStartupLogPath = Join-Path $logsDir "startup.log"
    $script:PortableBackendLogPath = Join-Path $logsDir "backend.log"
    $script:PortableFrontendLogPath = Join-Path $logsDir "frontend.log"

    $header = "==== PortableOfflineAI startup {0} ====" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
    Add-Content -LiteralPath $script:PortableStartupLogPath -Value $header -Encoding UTF8

    return [pscustomobject]@{
        LogsDir = $logsDir
        StartupLog = $script:PortableStartupLogPath
        BackendLog = $script:PortableBackendLogPath
        FrontendLog = $script:PortableFrontendLogPath
    }
}

function Write-PortableLog {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Message,

        [ValidateSet("INFO", "WARN", "ERROR", "OK")]
        [string]$Level = "INFO"
    )

    $line = "[{0}] [{1}] {2}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $Level, $Message

    if ($script:PortableStartupLogPath) {
        Add-Content -LiteralPath $script:PortableStartupLogPath -Value $line -Encoding UTF8
    }

    switch ($Level) {
        "ERROR" { Write-Host $line -ForegroundColor Red }
        "WARN" { Write-Host $line -ForegroundColor Yellow }
        "OK" { Write-Host $line -ForegroundColor Green }
        default { Write-Host $line }
    }
}

function Get-PortableBackendLogPath {
    if (-not $script:PortableBackendLogPath) {
        throw "Logging has not been initialized."
    }

    return $script:PortableBackendLogPath
}
