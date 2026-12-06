function Protect-PortableDiagnosticText {
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [string]$Text,

        [string]$ProjectRoot = ""
    )

    $result = $Text
    $replacements = New-Object Collections.Generic.List[object]
    if (-not [string]::IsNullOrWhiteSpace($ProjectRoot)) {
        $replacements.Add(@([IO.Path]::GetFullPath($ProjectRoot), "[PROJECT_ROOT]"))
        $outerRoot = Split-Path -Parent $ProjectRoot
        if ((Split-Path -Leaf $ProjectRoot) -eq "_internal" -and -not [string]::IsNullOrWhiteSpace($outerRoot)) {
            $replacements.Add(@([IO.Path]::GetFullPath($outerRoot), "[PACKAGE_ROOT]"))
        }
    }
    foreach ($pair in @(
        @([string]$env:LOCALAPPDATA, "[LOCALAPPDATA]"),
        @([string]$env:USERPROFILE, "[USER_PROFILE]"),
        @([IO.Path]::GetTempPath().TrimEnd("\"), "[TEMP]")
    )) {
        if (-not [string]::IsNullOrWhiteSpace([string]$pair[0])) {
            $replacements.Add($pair)
        }
    }

    foreach ($pair in @($replacements.ToArray() | Sort-Object { ([string]$_[0]).Length } -Descending)) {
        $source = [string]$pair[0]
        $replacement = [string]$pair[1]
        $result = [regex]::Replace($result, [regex]::Escape($source), $replacement, [Text.RegularExpressions.RegexOptions]::IgnoreCase)
        $jsonEscapedSource = $source -replace '\\', '\\'
        if ($jsonEscapedSource -ne $source) {
            $result = [regex]::Replace($result, [regex]::Escape($jsonEscapedSource), $replacement, [Text.RegularExpressions.RegexOptions]::IgnoreCase)
        }
    }

    $result = [regex]::Replace($result, '(?i)([A-Z]:\\Users\\)[^\\\r\n]+', '$1[USER]')
    $result = [regex]::Replace($result, '(?i)(--api-key\s+)([^\s"]+|"[^"]+")', '$1[REDACTED]')
    $result = [regex]::Replace($result, '(?i)(Authorization\s*[:=]\s*Bearer\s+)[A-Za-z0-9._~-]+', '$1[REDACTED]')
    $result = [regex]::Replace($result, '(?i)("apiKey"\s*:\s*")[^"]*(")', '$1[REDACTED]$2')
    return $result
}

function Get-PortableDiagnosticLogTail {
    param(
        [Parameter(Mandatory = $true)] [string]$Path,
        [int]$Lines = 200,
        [string]$ProjectRoot = ""
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        return "[Log file not found]"
    }

    try {
        $content = (Get-Content -LiteralPath $Path -Tail $Lines -Encoding UTF8 -ErrorAction Stop) -join "`r`n"
        return Protect-PortableDiagnosticText -Text $content -ProjectRoot $ProjectRoot
    }
    catch {
        return "[Could not read log: $($_.Exception.Message)]"
    }
}

function Get-PortableDiagnosticProcessCommandLine {
    param([int]$ProcessId)

    try {
        $process = Get-CimInstance -ClassName Win32_Process -Filter "ProcessId = $ProcessId" -OperationTimeoutSec 3 -ErrorAction Stop
        return [string]$process.CommandLine
    }
    catch {
        try {
            $process = Get-WmiObject -Class Win32_Process -Filter "ProcessId = $ProcessId" -ErrorAction Stop
            return [string]$process.CommandLine
        }
        catch {
            return ""
        }
    }
}

function Get-PortableDiagnosticPortOwners {
    param(
        [Parameter(Mandatory = $true)] [int[]]$Ports,
        [string]$ProjectRoot = ""
    )

    $items = New-Object Collections.Generic.List[object]
    $netstat = & netstat -ano -p tcp 2>$null
    foreach ($line in $netstat) {
        if ($line -notmatch '^\s*TCP\s+(\S+):(\d+)\s+\S+\s+LISTENING\s+(\d+)\s*$') {
            continue
        }

        $port = [int]$matches[2]
        if ($Ports -notcontains $port) {
            continue
        }

        $processId = [int]$matches[3]
        $process = Get-Process -Id $processId -ErrorAction SilentlyContinue
        $commandLine = Get-PortableDiagnosticProcessCommandLine -ProcessId $processId
        $items.Add([pscustomobject]@{
            Port = $port
            ProcessId = $processId
            ProcessName = $(if ($null -ne $process) { [string]$process.ProcessName } else { "unknown" })
            CommandLine = Protect-PortableDiagnosticText -Text $commandLine -ProjectRoot $ProjectRoot
        })
    }

    return @($items.ToArray() | Sort-Object Port, ProcessId -Unique)
}
