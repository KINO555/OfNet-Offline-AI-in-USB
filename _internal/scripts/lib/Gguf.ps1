function New-PortableGgufIntegrityResult {
    param(
        [ValidateSet("Pass", "Warn", "Fail")]
        [string]$Status,

        [Parameter(Mandatory = $true)]
        [string]$Detail,

        [string]$Path = "",

        [UInt64]$TensorCount = 0,

        [UInt64]$MetadataCount = 0
    )

    return [pscustomobject]@{
        Valid = ($Status -ne "Fail")
        Status = $Status
        Detail = $Detail
        Path = $Path
        TensorCount = $TensorCount
        MetadataCount = $MetadataCount
    }
}

function Read-PortableGgufString {
    param([Parameter(Mandatory = $true)] [IO.BinaryReader]$Reader)

    $length = $Reader.ReadUInt64()
    if ($length -gt [int]::MaxValue) {
        throw "GGUF string is too large to read safely: $length bytes."
    }

    $bytes = $Reader.ReadBytes([int]$length)
    if ($bytes.Length -ne [int]$length) {
        throw "GGUF file ended while reading a string."
    }

    return [Text.Encoding]::UTF8.GetString($bytes)
}

function Skip-PortableGgufBytes {
    param(
        [Parameter(Mandatory = $true)] [IO.BinaryReader]$Reader,
        [Parameter(Mandatory = $true)] [UInt64]$Count
    )

    if ($Count -gt [Int64]::MaxValue) {
        throw "GGUF skip length is too large: $Count bytes."
    }

    $stream = $Reader.BaseStream
    $next = $stream.Seek([Int64]$Count, [IO.SeekOrigin]::Current)
    if ($next -gt $stream.Length) {
        throw "GGUF file ended while skipping metadata."
    }
}

function Get-PortableGgufMetadataScalarSize {
    param([UInt32]$Type)

    switch ($Type) {
        0 { return 1 }  # uint8
        1 { return 1 }  # int8
        2 { return 2 }  # uint16
        3 { return 2 }  # int16
        4 { return 4 }  # uint32
        5 { return 4 }  # int32
        6 { return 4 }  # float32
        7 { return 1 }  # bool
        10 { return 8 } # uint64
        11 { return 8 } # int64
        12 { return 8 } # float64
        default { return 0 }
    }
}

function Read-PortableGgufNumericValue {
    param(
        [Parameter(Mandatory = $true)] [IO.BinaryReader]$Reader,
        [Parameter(Mandatory = $true)] [UInt32]$Type
    )

    switch ($Type) {
        0 { return [UInt64]$Reader.ReadByte() }
        1 { return [Int64]$Reader.ReadSByte() }
        2 { return [UInt64]$Reader.ReadUInt16() }
        3 { return [Int64]$Reader.ReadInt16() }
        4 { return [UInt64]$Reader.ReadUInt32() }
        5 { return [Int64]$Reader.ReadInt32() }
        10 { return $Reader.ReadUInt64() }
        11 { return $Reader.ReadInt64() }
        default {
            throw "GGUF metadata type is not an integer type: $Type."
        }
    }
}

function Skip-PortableGgufMetadataValue {
    param(
        [Parameter(Mandatory = $true)] [IO.BinaryReader]$Reader,
        [Parameter(Mandatory = $true)] [UInt32]$Type
    )

    if ($Type -eq 8) {
        Skip-PortableGgufBytes -Reader $Reader -Count ($Reader.ReadUInt64())
        return
    }

    if ($Type -eq 9) {
        $arrayType = $Reader.ReadUInt32()
        $count = $Reader.ReadUInt64()
        $scalarSize = Get-PortableGgufMetadataScalarSize -Type $arrayType
        if ($scalarSize -gt 0) {
            Skip-PortableGgufBytes -Reader $Reader -Count ([UInt64]$scalarSize * $count)
            return
        }
        if ($arrayType -eq 8) {
            # Vocabulary and merge tables may contain hundreds of thousands of strings.
            # The format check needs their bounds, without decoding each string.
            $stream = $Reader.BaseStream
            $end = $stream.Length
            if ($count -gt [UInt64][Math]::Floor(($end - $stream.Position) / 8)) {
                throw "GGUF string array count exceeds the remaining metadata bytes."
            }
            for ($index = [UInt64]0; $index -lt $count; $index++) {
                $length = $Reader.ReadUInt64()
                if ($length -gt [UInt64]($end - $stream.Position)) {
                    throw "GGUF file ended in a metadata string array."
                }
                $stream.Position += [Int64]$length
            }
            return
        }

        for ($i = [UInt64]0; $i -lt $count; $i++) {
            Skip-PortableGgufMetadataValue -Reader $Reader -Type $arrayType
        }
        return
    }

    $size = Get-PortableGgufMetadataScalarSize -Type $Type
    if ($size -gt 0) {
        Skip-PortableGgufBytes -Reader $Reader -Count $size
        return
    }

    throw "Unsupported GGUF metadata type: $Type."
}

function Get-PortableGgufTensorTypeLayout {
    param([UInt32]$Type)

    $layouts = @{
        0  = @(1, 4)     # F32
        1  = @(1, 2)     # F16
        2  = @(32, 18)   # Q4_0
        3  = @(32, 20)   # Q4_1
        6  = @(32, 22)   # Q5_0
        7  = @(32, 24)   # Q5_1
        8  = @(32, 34)   # Q8_0
        9  = @(32, 40)   # Q8_1
        10 = @(256, 84)  # Q2_K
        11 = @(256, 110) # Q3_K
        12 = @(256, 144) # Q4_K
        13 = @(256, 176) # Q5_K
        14 = @(256, 210) # Q6_K
        15 = @(256, 292) # Q8_K
    }

    if (-not $layouts.ContainsKey([int]$Type)) {
        return $null
    }

    $layout = $layouts[[int]$Type]
    return [pscustomobject]@{
        BlockSize = [UInt64]$layout[0]
        TypeSize = [UInt64]$layout[1]
    }
}

function Get-PortableGgufAlignedOffset {
    param(
        [Parameter(Mandatory = $true)] [UInt64]$Offset,
        [Parameter(Mandatory = $true)] [UInt64]$Alignment
    )

    if ($Alignment -le 1) {
        return $Offset
    }

    $remainder = $Offset % $Alignment
    if ($remainder -eq 0) {
        return $Offset
    }

    return $Offset + ($Alignment - $remainder)
}

function Get-PortableGgufTensorByteCount {
    param(
        [Parameter(Mandatory = $true)] [UInt64]$ElementCount,
        [Parameter(Mandatory = $true)] [UInt64]$BlockSize,
        [Parameter(Mandatory = $true)] [UInt64]$TypeSize
    )

    $blocks = [UInt64]([Math]::Floor(([double]($ElementCount + $BlockSize - 1)) / [double]$BlockSize))
    return $blocks * $TypeSize
}

function Test-PortableGgufIntegrity {
    param([Parameter(Mandatory = $true)] [string]$Path)

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        return New-PortableGgufIntegrityResult -Status "Fail" -Path $Path -Detail "Model file was not found: $Path"
    }

    $item = Get-Item -LiteralPath $Path
    if ($item.Length -lt 32) {
        return New-PortableGgufIntegrityResult -Status "Fail" -Path $Path -Detail "Model file is too small to be a GGUF file: $Path"
    }

    $stream = $null
    $reader = $null
    try {
        $stream = [IO.File]::Open($item.FullName, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
        $reader = New-Object IO.BinaryReader([IO.BufferedStream]::new($stream, 1MB), [Text.Encoding]::UTF8)

        $magicBytes = $reader.ReadBytes(4)
        $magic = [Text.Encoding]::ASCII.GetString($magicBytes)
        if ($magic -ne "GGUF") {
            return New-PortableGgufIntegrityResult -Status "Fail" -Path $item.FullName -Detail "Model file is not a GGUF file: $($item.FullName)"
        }

        $version = $reader.ReadUInt32()
        if ($version -lt 2 -or $version -gt 3) {
            return New-PortableGgufIntegrityResult -Status "Warn" -Path $item.FullName -Detail "GGUF version $version is not fully recognized. Startup will still try llama.cpp."
        }

        $tensorCount = $reader.ReadUInt64()
        $metadataCount = $reader.ReadUInt64()
        $alignment = [UInt64]32

        for ($i = [UInt64]0; $i -lt $metadataCount; $i++) {
            $key = Read-PortableGgufString -Reader $reader
            $type = $reader.ReadUInt32()
            if ($key -eq "general.alignment" -and $type -in @(0, 2, 4, 10)) {
                $alignment = [UInt64](Read-PortableGgufNumericValue -Reader $reader -Type $type)
                if ($alignment -eq 0) {
                    $alignment = [UInt64]32
                }
            }
            else {
                Skip-PortableGgufMetadataValue -Reader $reader -Type $type
            }
        }

        $tensors = New-Object Collections.Generic.List[object]
        $unknownTypes = New-Object Collections.Generic.List[UInt32]
        for ($i = [UInt64]0; $i -lt $tensorCount; $i++) {
            $name = Read-PortableGgufString -Reader $reader
            $dimensionCount = $reader.ReadUInt32()
            if ($dimensionCount -eq 0 -or $dimensionCount -gt 16) {
                return New-PortableGgufIntegrityResult -Status "Fail" -Path $item.FullName -TensorCount $tensorCount -MetadataCount $metadataCount -Detail "GGUF tensor '$name' has an invalid dimension count: $dimensionCount"
            }

            $elements = [UInt64]1
            for ($d = [UInt32]0; $d -lt $dimensionCount; $d++) {
                $dimension = $reader.ReadUInt64()
                if ($dimension -eq 0) {
                    return New-PortableGgufIntegrityResult -Status "Fail" -Path $item.FullName -TensorCount $tensorCount -MetadataCount $metadataCount -Detail "GGUF tensor '$name' has a zero-sized dimension."
                }
                if ($elements -gt ([UInt64]::MaxValue / $dimension)) {
                    return New-PortableGgufIntegrityResult -Status "Fail" -Path $item.FullName -TensorCount $tensorCount -MetadataCount $metadataCount -Detail "GGUF tensor '$name' is too large to validate safely."
                }
                $elements *= $dimension
            }

            $tensorType = $reader.ReadUInt32()
            $offset = $reader.ReadUInt64()
            $layout = Get-PortableGgufTensorTypeLayout -Type $tensorType
            if ($null -eq $layout) {
                if ($unknownTypes -notcontains $tensorType) {
                    $unknownTypes.Add($tensorType)
                }
                continue
            }

            $bytes = Get-PortableGgufTensorByteCount -ElementCount $elements -BlockSize $layout.BlockSize -TypeSize $layout.TypeSize
            $tensors.Add([pscustomobject]@{
                Name = $name
                Offset = $offset
                Bytes = $bytes
            })
        }

        $dataStart = Get-PortableGgufAlignedOffset -Offset ([UInt64]$reader.BaseStream.Position) -Alignment $alignment
        if ($dataStart -gt [UInt64]$item.Length) {
            return New-PortableGgufIntegrityResult -Status "Fail" -Path $item.FullName -TensorCount $tensorCount -MetadataCount $metadataCount -Detail "GGUF metadata is larger than the file. The model is incomplete: $($item.FullName)"
        }

        foreach ($tensor in $tensors) {
            if ($tensor.Offset -gt ([UInt64]::MaxValue - $dataStart) -or $tensor.Bytes -gt ([UInt64]::MaxValue - ($dataStart + $tensor.Offset))) {
                return New-PortableGgufIntegrityResult -Status "Fail" -Path $item.FullName -TensorCount $tensorCount -MetadataCount $metadataCount -Detail "GGUF tensor '$($tensor.Name)' has an unsafe byte range."
            }

            $absoluteEnd = $dataStart + $tensor.Offset + $tensor.Bytes
            if ($absoluteEnd -gt [UInt64]$item.Length) {
                return New-PortableGgufIntegrityResult -Status "Fail" -Path $item.FullName -TensorCount $tensorCount -MetadataCount $metadataCount -Detail "GGUF model appears corrupted or incomplete. Tensor '$($tensor.Name)' needs byte $absoluteEnd, but file size is $($item.Length). Re-download or replace this model: $($item.FullName)"
            }
        }

        if ($unknownTypes.Count -gt 0) {
            return New-PortableGgufIntegrityResult -Status "Warn" -Path $item.FullName -TensorCount $tensorCount -MetadataCount $metadataCount -Detail "GGUF header is readable, but some tensor types are too new for this checker: $($unknownTypes -join ', '). Startup will still try llama.cpp."
        }

        return New-PortableGgufIntegrityResult -Status "Pass" -Path $item.FullName -TensorCount $tensorCount -MetadataCount $metadataCount -Detail "GGUF structure OK: $($item.FullName)"
    }
    catch {
        return New-PortableGgufIntegrityResult -Status "Fail" -Path $item.FullName -Detail "GGUF integrity check failed: $($_.Exception.Message)"
    }
    finally {
        if ($null -ne $reader) {
            $reader.Close()
        }
        elseif ($null -ne $stream) {
            $stream.Close()
        }
    }
}

function Get-PortableGgufIntegrityCachePath {
    param([Parameter(Mandatory = $true)] [string]$Path)

    return $Path + ".portable-gguf.json"
}

function Test-PortableGgufIntegrityCached {
    param(
        [Parameter(Mandatory = $true)] [string]$Path,
        [switch]$Refresh
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        return New-PortableGgufIntegrityResult -Status "Fail" -Path $Path -Detail "Model file was not found: $Path"
    }

    $fingerprintCommand = Get-Command Get-PortableFileQuickFingerprint -ErrorAction SilentlyContinue
    if ($null -eq $fingerprintCommand) {
        return Test-PortableGgufIntegrity -Path $Path
    }

    $item = Get-Item -LiteralPath $Path
    $quickFingerprint = Get-PortableFileQuickFingerprint -Path $item.FullName
    $cachePath = Get-PortableGgufIntegrityCachePath -Path $item.FullName
    if (-not $Refresh -and (Test-Path -LiteralPath $cachePath -PathType Leaf)) {
        try {
            $cache = Get-Content -Raw -LiteralPath $cachePath -Encoding UTF8 | ConvertFrom-Json
            if ([int]$cache.schemaVersion -eq 1 -and
                [int64]$cache.length -eq [int64]$item.Length -and
                [string]$cache.quickFingerprint -eq $quickFingerprint -and
                [string]$cache.status -in @("Pass", "Warn")) {
                return New-PortableGgufIntegrityResult `
                    -Status ([string]$cache.status) `
                    -Path $item.FullName `
                    -TensorCount ([UInt64]$cache.tensorCount) `
                    -MetadataCount ([UInt64]$cache.metadataCount) `
                    -Detail "GGUF structure was previously validated and the quick fingerprint is unchanged."
            }
        }
        catch {
        }
    }

    $result = Test-PortableGgufIntegrity -Path $item.FullName
    if ($result.Status -ne "Fail") {
        try {
            $cacheObject = [ordered]@{
                schemaVersion = 1
                length = [int64]$item.Length
                quickFingerprint = $quickFingerprint
                status = [string]$result.Status
                tensorCount = [UInt64]$result.TensorCount
                metadataCount = [UInt64]$result.MetadataCount
                checkedAt = (Get-Date -Format "s")
            }
            $json = $cacheObject | ConvertTo-Json -Depth 4
            $atomicWriter = Get-Command Set-PortableAtomicTextFile -ErrorAction SilentlyContinue
            if ($null -ne $atomicWriter) {
                Set-PortableAtomicTextFile -Path $cachePath -Value $json
            }
            else {
                [IO.File]::WriteAllText($cachePath, $json, (New-Object Text.UTF8Encoding $false))
            }
        }
        catch {
        }
    }

    return $result
}

function Sync-PortableGgufIntegrityCache {
    param(
        [Parameter(Mandatory = $true)] [string]$SourcePath,
        [Parameter(Mandatory = $true)] [string]$DestinationPath,
        [string]$QuickFingerprint = ""
    )

    if ([IO.Path]::GetFullPath($SourcePath).Equals([IO.Path]::GetFullPath($DestinationPath), [StringComparison]::OrdinalIgnoreCase)) {
        return $true
    }
    if (-not (Test-Path -LiteralPath $SourcePath -PathType Leaf) -or -not (Test-Path -LiteralPath $DestinationPath -PathType Leaf)) {
        return $false
    }

    $sourceCachePath = Get-PortableGgufIntegrityCachePath -Path $SourcePath
    if (-not (Test-Path -LiteralPath $sourceCachePath -PathType Leaf)) {
        return $false
    }

    try {
        $sourceCache = Get-Content -Raw -LiteralPath $sourceCachePath -Encoding UTF8 | ConvertFrom-Json
        $sourceItem = Get-Item -LiteralPath $SourcePath
        $destinationItem = Get-Item -LiteralPath $DestinationPath
        if ([string]::IsNullOrWhiteSpace($QuickFingerprint)) {
            $QuickFingerprint = Get-PortableFileQuickFingerprint -Path $SourcePath
        }

        if ([int]$sourceCache.schemaVersion -ne 1 -or
            [string]$sourceCache.status -notin @("Pass", "Warn") -or
            [int64]$sourceCache.length -ne [int64]$sourceItem.Length -or
            [int64]$destinationItem.Length -ne [int64]$sourceItem.Length -or
            [string]$sourceCache.quickFingerprint -ne $QuickFingerprint) {
            return $false
        }

        $destinationCachePath = Get-PortableGgufIntegrityCachePath -Path $DestinationPath
        $json = $sourceCache | ConvertTo-Json -Depth 4
        $atomicWriter = Get-Command Set-PortableAtomicTextFile -ErrorAction SilentlyContinue
        if ($null -ne $atomicWriter) {
            Set-PortableAtomicTextFile -Path $destinationCachePath -Value $json
        }
        else {
            [IO.File]::WriteAllText($destinationCachePath, $json, (New-Object Text.UTF8Encoding $false))
        }
        return $true
    }
    catch {
        return $false
    }
}

function Assert-PortableGgufIntegrity {
    param(
        [Parameter(Mandatory = $true)] [string]$Path,
        [string]$Label = "Model"
    )

    $result = Test-PortableGgufIntegrityCached -Path $Path
    if ($result.Status -eq "Fail") {
        throw "$Label integrity check failed. $($result.Detail)"
    }

    return $result
}
