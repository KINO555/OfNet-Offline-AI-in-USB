param([string]$OutputPath = "")

$ErrorActionPreference = "Stop"
$internalRoot = Split-Path -Parent $PSScriptRoot
$projectRoot = Split-Path -Parent $internalRoot
if ([string]::IsNullOrWhiteSpace($OutputPath)) {
    $OutputPath = Join-Path $projectRoot "Ofnet.exe"
}
$compiler = Join-Path $env:WINDIR "Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if (-not (Test-Path -LiteralPath $compiler -PathType Leaf)) {
    throw "The Windows .NET Framework C# compiler is unavailable."
}
$source = Join-Path $internalRoot "launcher\PortableOfflineAI.cs"
$icon = Join-Path $internalRoot "brand\ofnet.ico"
& $compiler /nologo /target:winexe /platform:x64 /optimize+ /codepage:65001 `
    /reference:System.Windows.Forms.dll /reference:System.Drawing.dll /reference:System.Web.Extensions.dll `
    "/win32icon:$icon" "/out:$OutputPath" $source
if ($LASTEXITCODE -ne 0) { throw "Windows launcher compilation failed." }
Get-Item -LiteralPath $OutputPath
