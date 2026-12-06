$ErrorActionPreference = "Stop"
$projectRoot = Split-Path -Parent $PSScriptRoot
$library = Join-Path $projectRoot "scripts\lib"
. (Join-Path $library "Config.ps1")
. (Join-Path $library "FileIntegrity.ps1")
. (Join-Path $library "ModelCatalog.ps1")
. (Join-Path $library "FirstRunSetup.ps1")

$catalog = @(Get-PortableFirstRunCatalog -Path (Join-Path $library "FirstRunCatalog.json"))
if ($catalog.Count -ne 5 -or 'deepseek-r1-8b' -notin $catalog.Id) { throw "Expected five selectable download models, including DeepSeek." }
foreach ($entry in $catalog) {
    if ($entry.Sha256 -notmatch "^[a-f0-9]{64}$" -or $entry.SizeBytes -lt 1GB) {
        throw "Model byte length or checksum is missing."
    }
    if ($entry.DownloadUrl -notmatch "^https://huggingface\.co/[^/]+/[^/]+/resolve/[a-f0-9]{40}/[^/]+\.gguf$") {
        throw "Model download must point to a full pinned revision."
    }
}
if ((Get-PortableFirstRunRecommendation -Catalog $catalog -MemoryGiB 8).Id -ne "qwen3.5-2b") {
    throw "An 8 GiB computer should get the lighter 2B recommendation."
}
if ((Get-PortableFirstRunRecommendation -Catalog $catalog -MemoryGiB 15.7).Id -ne "qwen3.5-4b") {
    throw "A typical 16 GB computer should get the 4B recommendation."
}
if ((Get-PortableFirstRunRecommendation -Catalog $catalog -MemoryGiB 0).Id -ne "qwen2.5-1.5b") {
    throw "Unknown memory should get the conservative recommendation."
}
if (-not (Test-PortableSetupContentRange -ContentRange "bytes 2267367250-3032091583/3032091584" -Offset 2267367250 -ExpectedBytes 3032091584)) {
    throw "Model download must support resuming past 2 GiB."
}
if ((Test-PortableSetupContentRange -ContentRange "bytes 0-3032091583/3032091584" -Offset 2267367250 -ExpectedBytes 3032091584) -or
    (Test-PortableSetupContentRange -ContentRange "bytes 2267367250-3032091584/3032091584" -Offset 2267367250 -ExpectedBytes 3032091584)) {
    throw "An incompatible Content-Range must not be appended to a partial model."
}

$requests = [Collections.Generic.List[object]]::new()
function Send-PortableSetupHttpRequest {
    param([Uri]$Uri, [long]$Offset)
    $requests.Add(@($Uri.AbsoluteUri, $Offset))
    $response = if ($Uri.AbsolutePath -eq "/model") {
        [pscustomobject]@{ StatusCode = 308; Headers = @{ Location = "/storage/model" } }
    }
    else {
        [pscustomobject]@{ StatusCode = 206; Headers = @{} }
    }
    $response | Add-Member -MemberType ScriptMethod -Name Dispose -Value {}
    $response
}

$response = Open-PortableSetupAssetResponse -Uri "https://example.com/model" -Offset 454270380
if ($response.StatusCode -ne 206 -or $requests.Count -ne 2 -or
    $requests[1][0] -ne "https://example.com/storage/model" -or $requests[1][1] -ne 454270380) {
    throw "HTTP 308 must resolve the target without losing the existing download offset."
}

$testBase = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\') + '\'
$testRoot = Join-Path $testBase ("ai-setup-test-" + [Guid]::NewGuid().ToString("N").Substring(0, 12))
try {
    New-Item -ItemType Directory -Path $testRoot -Force | Out-Null
    $progress = Join-Path $testRoot "setup.json"
    Write-PortableSetupSnapshot -Path $progress -Stage "model" -Percent 40
    $reader = [IO.File]::Open($progress, [IO.FileMode]::Open, [IO.FileAccess]::Read,
        ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
    try {
        Write-PortableSetupSnapshot -Path $progress -Stage "success" -Percent 100
        if ((Read-PortableSetupSnapshot -Path $progress).stage -ne "success") {
            throw "A reader of the old progress must not block publication of a complete final record."
        }
    }
    finally { $reader.Dispose() }
    Copy-Item -LiteralPath (Join-Path $projectRoot "config.json") -Destination $testRoot
    $choice = $catalog | Where-Object id -eq "qwen3.5-4b"
    $before = Get-PortableConfig -ProjectRoot $testRoot
    $before.model.file = "previous.gguf"
    Save-PortableConfig -ProjectRoot $testRoot -Config $before | Out-Null
    Save-PortableFirstRunSelection -ProjectRoot $testRoot -FileName $choice.file -CatalogEntry $choice
    $selected = Get-PortableConfig -ProjectRoot $testRoot
    if ($selected.model.file -cne $choice.file -or $selected.generation.ctxSize -ne $choice.generation.ctxSize) {
        throw "Selecting a model did not persist the file and its generation profile."
    }
    $selected.generation.ctxSize = 3072
    Save-PortableConfig -ProjectRoot $testRoot -Config $selected | Out-Null
    Save-PortableFirstRunSelection -ProjectRoot $testRoot -FileName $choice.file -CatalogEntry $choice
    $selected = Get-PortableConfig -ProjectRoot $testRoot
    if ($selected.generation.ctxSize -ne 3072 -or @(Get-PortableModelOptions -Config $selected | Where-Object file -eq $choice.file).Count -ne 1) {
        throw "Reapplying the active model duplicated its catalog entry or lost a custom setting."
    }

    $worker = Join-Path $projectRoot "scripts\Install-PortableSetupModel.ps1"
    $workerAst = [Management.Automation.Language.Parser]::ParseFile($worker, [ref]$null, [ref]$null)
    $receiveAsset = $workerAst.Find({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq "Receive-SetupAsset" }, $false)
    . ([scriptblock]::Create($receiveAsset.Extent.Text))
    function Assert-SetupNotCancelled {}
    function Write-SetupStatus { param($Stage, $Percent, $Detail) }
    $payload = [Text.Encoding]::ASCII.GetBytes("Ofnet checksum fixture")
    $sample = Join-Path $testRoot "sample.gguf"
    [IO.File]::WriteAllBytes($sample, $payload)
    $hash = Get-PortableFileSha256 -Path $sample
    Remove-Item -LiteralPath $sample
    $partial = Get-PortableSetupPartialPath -Destination $sample -Sha256 $hash
    [IO.File]::WriteAllBytes($partial, [byte[]]$payload[0..5])
    $offsets = [Collections.Generic.List[long]]::new()
    function Open-PortableSetupAssetResponse {
        param($Uri, $Offset, $StopRequested)
        $offsets.Add($Offset)
        if ($offsets.Count -eq 1) { throw [Net.WebException]::new("Fixture timeout", [Net.WebExceptionStatus]::Timeout) }
        $result = [pscustomobject]@{
            StatusCode = if ($offsets.Count -eq 2) { 200 } else { 206 }
            Headers = @{ "Content-Range" = "bytes 6-$($payload.Length - 1)/$($payload.Length)" }
            Data = [byte[]]$payload[6..($payload.Length - 1)]
        }
        $result | Add-Member -MemberType ScriptMethod -Name Dispose -Value {}
        $result | Add-Member -MemberType ScriptMethod -Name GetResponseStream -Value { [IO.MemoryStream]::new($this.Data) }
        $result
    }
    Receive-SetupAsset -Urls "https://example.com/mirror", "https://example.com/origin" -Path $sample -SizeBytes $payload.Length -Sha256 $hash -Stage "model"
    if (($offsets -join ",") -ne "6,6,6" -or (Get-PortableFileSha256 -Path $sample) -ne $hash) {
        throw "Timeout and a non-resumable source must retain the existing bytes until a valid range completes the file."
    }
}
finally {
    if (Test-Path -LiteralPath $testRoot -PathType Container) {
        $resolved = (Resolve-Path -LiteralPath $testRoot).ProviderPath
        if ($resolved.StartsWith($testBase, [StringComparison]::OrdinalIgnoreCase) -and
            (Split-Path -Leaf $resolved) -match '^ai-setup-test-[a-f0-9]{12}$') {
            Remove-Item -LiteralPath $resolved -Recurse -Force
        }
    }
}
Write-Host "First-run catalog, model selection, timeout retry and verified resume passed."
