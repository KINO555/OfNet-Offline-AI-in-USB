function Get-PortableFileQuickFingerprint {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,

        [int]$SampleBytes = 1048576
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "File not found while calculating fingerprint: $Path"
    }

    if ($SampleBytes -lt 4096) {
        throw "SampleBytes must be at least 4096."
    }

    $stream = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        if ($stream.Length -le ([int64]$SampleBytes * 3)) {
            $hash = $sha.ComputeHash($stream)
        }
        else {
            $sample = New-Object IO.MemoryStream
            try {
                $positions = @(
                    [int64]0,
                    [int64][Math]::Floor(($stream.Length - $SampleBytes) / 2),
                    [int64]($stream.Length - $SampleBytes)
                )
                $buffer = New-Object byte[] $SampleBytes

                foreach ($position in $positions) {
                    [void]$stream.Seek($position, [IO.SeekOrigin]::Begin)
                    $remaining = $SampleBytes
                    while ($remaining -gt 0) {
                        $read = $stream.Read($buffer, 0, [Math]::Min($buffer.Length, $remaining))
                        if ($read -le 0) {
                            break
                        }

                        $sample.Write($buffer, 0, $read)
                        $remaining -= $read
                    }
                }

                $lengthBytes = [BitConverter]::GetBytes([int64]$stream.Length)
                $sample.Write($lengthBytes, 0, $lengthBytes.Length)
                $sample.Position = 0
                $hash = $sha.ComputeHash($sample)
            }
            finally {
                $sample.Dispose()
            }
        }

        return ([BitConverter]::ToString($hash) -replace "-", "").ToLowerInvariant()
    }
    finally {
        $sha.Dispose()
        $stream.Dispose()
    }
}

function Get-PortableFileSha256 {
    param([Parameter(Mandatory = $true)] [string]$Path)
    $stream = [IO.File]::OpenRead([IO.Path]::GetFullPath($Path))
    $sha = [Security.Cryptography.SHA256]::Create()
    try { [BitConverter]::ToString($sha.ComputeHash($stream)).Replace("-", "") }
    finally {
        $sha.Dispose()
        $stream.Dispose()
    }
}

function Get-PortableTextFingerprint {
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [string]$Text
    )

    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [Text.Encoding]::UTF8.GetBytes($Text)
        $hash = $sha.ComputeHash($bytes)
        return ([BitConverter]::ToString($hash) -replace "-", "").ToLowerInvariant()
    }
    finally {
        $sha.Dispose()
    }
}

function Publish-PortableFileAtomically {
    param(
        [Parameter(Mandatory = $true)]
        [string]$TemporaryPath,

        [Parameter(Mandatory = $true)]
        [string]$DestinationPath
    )

    if (-not (Test-Path -LiteralPath $TemporaryPath -PathType Leaf)) {
        throw "Temporary file not found: $TemporaryPath"
    }

    $destinationDir = Split-Path -Parent $DestinationPath
    New-Item -ItemType Directory -Force -Path $destinationDir | Out-Null
    if (-not (Test-Path -LiteralPath $DestinationPath -PathType Leaf)) {
        [IO.File]::Move($TemporaryPath, $DestinationPath)
        return
    }

    $backupPath = Join-Path $destinationDir ([IO.Path]::GetRandomFileName() + ".bak")
    try {
        [IO.File]::Replace($TemporaryPath, $DestinationPath, $backupPath, $true)
    }
    catch {
        Move-Item -LiteralPath $DestinationPath -Destination $backupPath -Force
        try {
            [IO.File]::Move($TemporaryPath, $DestinationPath)
        }
        catch {
            if ((-not (Test-Path -LiteralPath $DestinationPath)) -and (Test-Path -LiteralPath $backupPath)) {
                Move-Item -LiteralPath $backupPath -Destination $DestinationPath -Force
            }
            throw
        }
    }
    finally {
        Remove-Item -LiteralPath $backupPath -Force -ErrorAction SilentlyContinue
    }
}

function Set-PortableAtomicTextFile {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,

        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [string]$Value
    )

    $directory = Split-Path -Parent $Path
    New-Item -ItemType Directory -Force -Path $directory | Out-Null
    $temporaryPath = Join-Path $directory ([IO.Path]::GetRandomFileName() + ".tmp")
    $utf8 = New-Object Text.UTF8Encoding $false

    try {
        [IO.File]::WriteAllText($temporaryPath, $Value, $utf8)
        Publish-PortableFileAtomically -TemporaryPath $temporaryPath -DestinationPath $Path
    }
    finally {
        Remove-Item -LiteralPath $temporaryPath -Force -ErrorAction SilentlyContinue
    }
}

function Get-PortableAvailableFreeSpace {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    $fullPath = [IO.Path]::GetFullPath($Path)
    $root = [IO.Path]::GetPathRoot($fullPath)
    if ([string]::IsNullOrWhiteSpace($root)) {
        return $null
    }

    try {
        return [int64](New-Object IO.DriveInfo $root).AvailableFreeSpace
    }
    catch {
        return $null
    }
}
