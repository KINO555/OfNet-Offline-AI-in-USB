function Wait-PortableHealth {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Url,

        [int]$TimeoutSeconds = 180,

        [int]$IntervalMilliseconds = 1000,

        [object]$Process = $null,

        [string]$ApiKey = "",

        [scriptblock]$StopRequested
    )

    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    $lastError = $null

    while ((Get-Date) -lt $deadline) {
        if ($null -ne $StopRequested -and (& $StopRequested)) {
            throw [OperationCanceledException]::new("Launcher stop requested.")
        }
        if ($null -ne $Process -and $Process.HasExited) {
            try { $Process.Refresh() } catch {}
            $exitCode = $null
            try { $exitCode = [int]$Process.ExitCode } catch {}
            $hint = ""
            $hintCommand = Get-Command Get-PortableRuntimeExitHint -ErrorAction SilentlyContinue
            if ($null -ne $hintCommand) {
                $hint = " " + (Get-PortableRuntimeExitHint -ExitCode $exitCode)
            }

            throw "Backend process exited early with code $exitCode.$hint Check logs\backend.log and logs\backend.error.log."
        }

        $response = $null
        try {
            $request = [Net.HttpWebRequest]::Create($Url)
            $request.Proxy = $null
            $request.Timeout = 3000
            $request.AllowAutoRedirect = $false
            if (-not [string]::IsNullOrWhiteSpace($ApiKey)) {
                $request.Headers["Authorization"] = "Bearer $ApiKey"
            }

            $response = $request.GetResponse()
            if ([int]$response.StatusCode -eq 200) {
                return $true
            }
        }
        catch {
            $lastError = $_.Exception.Message
            if ($_.Exception.InnerException -is [Net.WebException] -and $null -ne $_.Exception.InnerException.Response) {
                $_.Exception.InnerException.Response.Dispose()
            }
        }
        finally {
            if ($null -ne $response) { $response.Dispose() }
        }

        Start-Sleep -Milliseconds $IntervalMilliseconds
    }

    throw "Timed out waiting for backend health check: $Url`nLast error: $lastError"
}
