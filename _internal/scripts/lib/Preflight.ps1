function New-PortablePreflightCheck {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Name,

        [ValidateSet("Pass", "Warn", "Fail")]
        [string]$Status,

        [Parameter(Mandatory = $true)]
        [string]$Detail
    )

    return [pscustomobject]@{
        Name = $Name
        Status = $Status
        Detail = $Detail
    }
}

function Test-PortablePreflight {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProjectRoot,

        [bool]$CheckPort = $true,

        [bool]$Is64BitOS = [Environment]::Is64BitOperatingSystem
    )

    $checks = New-Object Collections.Generic.List[object]
    $ready = $true
    $config = $null

    try {
        $config = Get-PortableConfig -ProjectRoot $ProjectRoot
        $checks.Add((New-PortablePreflightCheck -Name "Config" -Status "Pass" -Detail "config.json loaded."))
    }
    catch {
        $checks.Add((New-PortablePreflightCheck -Name "Config" -Status "Fail" -Detail $_.Exception.Message))
        return [pscustomobject]@{
            Ready = $false
            Checks = $checks.ToArray()
        }
    }

    $hardwareProfile = $null
    try {
        $hardwareCommand = Get-Command Get-PortableHardwareProfile -ErrorAction SilentlyContinue
        $recommendationCommand = Get-Command Get-PortableRecommendedHardwareProfile -ErrorAction SilentlyContinue
        if ($null -ne $hardwareCommand -and $null -ne $recommendationCommand) {
            $hardwareProfile = Get-PortableHardwareProfile -ProjectRoot $ProjectRoot -CachePath (Expand-PortableEnvironmentPath -Path ([string]$config.model.cacheRoot))
            $recommendation = Get-PortableRecommendedHardwareProfile -HardwareProfile $hardwareProfile
            $hardwareStatus = "Pass"
            $hardwareDetail = ("{0}-bit Windows, {1:N1} GB RAM, {2} logical processors. Recommended: {3}." -f $(if ($hardwareProfile.Is64BitOS) { 64 } else { 32 }), $hardwareProfile.TotalMemoryGB, $hardwareProfile.LogicalProcessors, $recommendation.Name)
            if ([bool]$config.hardware.warnWhenOversized -and [int]$config.generation.ctxSize -gt ([int]$recommendation.CtxSize * 2)) {
                $hardwareStatus = "Warn"
                $hardwareDetail += " Configured context $($config.generation.ctxSize) is high; run hardware-config.bat."
            }
            $checks.Add((New-PortablePreflightCheck -Name "Hardware" -Status $hardwareStatus -Detail $hardwareDetail))
        }
    }
    catch {
        $checks.Add((New-PortablePreflightCheck -Name "Hardware" -Status "Warn" -Detail "Hardware detection was incomplete: $($_.Exception.Message)"))
    }

    try {
        $runtime = Resolve-PortableRuntime -ProjectRoot $ProjectRoot -Config $config -Is64BitOS $Is64BitOS
        if (Test-Path -LiteralPath $runtime.ServerExe) {
            $checks.Add((New-PortablePreflightCheck -Name "Runtime" -Status "Pass" -Detail $runtime.ServerExe))
            $runtimeLaunch = Test-PortableRuntimeLaunch -Runtime $runtime
            if ($runtimeLaunch.Status -eq "Pass") {
                $checks.Add((New-PortablePreflightCheck -Name "RuntimeLaunch" -Status "Pass" -Detail $runtimeLaunch.Detail))
            }
            else {
                $ready = $false
                $checks.Add((New-PortablePreflightCheck -Name "RuntimeLaunch" -Status "Fail" -Detail $runtimeLaunch.Detail))
            }
        }
        else {
            $ready = $false
            $checks.Add((New-PortablePreflightCheck -Name "Runtime" -Status "Fail" -Detail "Missing llama-server.exe: $($runtime.ServerExe)"))
        }
    }
    catch {
        $ready = $false
        $checks.Add((New-PortablePreflightCheck -Name "Runtime" -Status "Fail" -Detail $_.Exception.Message))
    }

    try {
        $modelSource = Resolve-PortableModelSource -ProjectRoot $ProjectRoot -Config $config
        $integrityCommand = Get-Command Test-PortableGgufIntegrity -ErrorAction SilentlyContinue
        if ($null -eq $integrityCommand) {
            $checks.Add((New-PortablePreflightCheck -Name "Model" -Status "Pass" -Detail $modelSource))
        }
        else {
            $cachedIntegrityCommand = Get-Command Test-PortableGgufIntegrityCached -ErrorAction SilentlyContinue
            $integrity = $(if ($null -ne $cachedIntegrityCommand) { Test-PortableGgufIntegrityCached -Path $modelSource } else { Test-PortableGgufIntegrity -Path $modelSource })
            if ($integrity.Status -eq "Fail") {
                $ready = $false
                $checks.Add((New-PortablePreflightCheck -Name "Model" -Status "Fail" -Detail $integrity.Detail))
            }
            elseif ($integrity.Status -eq "Warn") {
                $checks.Add((New-PortablePreflightCheck -Name "Model" -Status "Warn" -Detail $integrity.Detail))
            }
            else {
                $checks.Add((New-PortablePreflightCheck -Name "Model" -Status "Pass" -Detail $modelSource))
            }
        }
    }
    catch {
        $ready = $false
        $checks.Add((New-PortablePreflightCheck -Name "Model" -Status "Fail" -Detail $_.Exception.Message))
    }

    try {
        $inventoryCommand = Get-Command Get-PortableInstalledModelInventory -ErrorAction SilentlyContinue
        if ($null -ne $inventoryCommand -and $null -ne $hardwareProfile) {
            $currentModel = Get-PortableInstalledModelInventory -ProjectRoot $ProjectRoot -Config $config -HardwareProfile $hardwareProfile |
                Where-Object { $_.Configured } |
                Select-Object -First 1
            if ($null -ne $currentModel) {
                $fitStatus = $(if ($currentModel.FitStatus -in @("TooLarge", "Tight")) { "Warn" } else { "Pass" })
                $checks.Add((New-PortablePreflightCheck -Name "ModelFit" -Status $fitStatus -Detail ("{0:N2} GB file, estimated {1:N1} GB RAM: {2}." -f $currentModel.SizeGB, $currentModel.EstimatedMemoryGB, $currentModel.FitLabel)))
            }
        }
    }
    catch {
        $checks.Add((New-PortablePreflightCheck -Name "ModelFit" -Status "Warn" -Detail "Model memory estimate was unavailable: $($_.Exception.Message)"))
    }

    try {
        $cacheRoot = Get-PortableModelCacheRoot -ProjectRoot $ProjectRoot -Config $config
        $parent = Split-Path -Parent $cacheRoot
        if ([string]::IsNullOrWhiteSpace($parent)) {
            $parent = $cacheRoot
        }

        if (Test-Path -LiteralPath $cacheRoot -PathType Container) {
            $checks.Add((New-PortablePreflightCheck -Name "Cache" -Status "Pass" -Detail $cacheRoot))
        }
        elseif (Test-Path -LiteralPath $parent -PathType Container) {
            $checks.Add((New-PortablePreflightCheck -Name "Cache" -Status "Warn" -Detail "Cache directory will be created: $cacheRoot"))
        }
        else {
            $checks.Add((New-PortablePreflightCheck -Name "Cache" -Status "Warn" -Detail "Cache parent will be created if permissions allow: $cacheRoot"))
        }
    }
    catch {
        $ready = $false
        $checks.Add((New-PortablePreflightCheck -Name "Cache" -Status "Fail" -Detail $_.Exception.Message))
    }

    try {
        $webPath = Resolve-PortablePath -ProjectRoot $ProjectRoot -Path ([string]$config.web.path)
        $requiredWebFiles = @("index.html", "app.js", "style.css")
        $missingWebFiles = @($requiredWebFiles | Where-Object { -not (Test-Path -LiteralPath (Join-Path $webPath $_) -PathType Leaf) })
        if ((Test-Path -LiteralPath $webPath -PathType Container) -and $missingWebFiles.Count -eq 0) {
            $checks.Add((New-PortablePreflightCheck -Name "Web" -Status "Pass" -Detail $webPath))
        }
        else {
            $ready = $false
            $checks.Add((New-PortablePreflightCheck -Name "Web" -Status "Fail" -Detail "Web files are incomplete: $($missingWebFiles -join ', ') in $webPath"))
        }
    }
    catch {
        $ready = $false
        $checks.Add((New-PortablePreflightCheck -Name "Web" -Status "Fail" -Detail $_.Exception.Message))
    }

    if ($CheckPort) {
        try {
            if (Test-PortablePortAvailable -HostName ([string]$config.app.host) -Port ([int]$config.app.port)) {
                $checks.Add((New-PortablePreflightCheck -Name "Port" -Status "Pass" -Detail "$($config.app.host):$($config.app.port) is available."))
            }
            else {
                $ready = $false
                $checks.Add((New-PortablePreflightCheck -Name "Port" -Status "Fail" -Detail "$($config.app.host):$($config.app.port) is already in use."))
            }
        }
        catch {
            $ready = $false
            $checks.Add((New-PortablePreflightCheck -Name "Port" -Status "Fail" -Detail $_.Exception.Message))
        }
    }

    return [pscustomobject]@{
        Ready = $ready
        Checks = $checks.ToArray()
    }
}

function Write-PortablePreflightReport {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Report
    )

    Write-Host ""
    Write-Host "Portable Offline AI preflight check"
    Write-Host "-----------------------------------"
    foreach ($check in $Report.Checks) {
        $color = "White"
        if ($check.Status -eq "Pass") {
            $color = "Green"
        }
        elseif ($check.Status -eq "Warn") {
            $color = "Yellow"
        }
        elseif ($check.Status -eq "Fail") {
            $color = "Red"
        }

        Write-Host ("[{0}] {1}: {2}" -f $check.Status, $check.Name, $check.Detail) -ForegroundColor $color
    }

    Write-Host ""
    if ($Report.Ready) {
        Write-Host "Result: ready to start." -ForegroundColor Green
    }
    else {
        Write-Host "Result: not ready. Fix the failed items above." -ForegroundColor Red
    }
}
