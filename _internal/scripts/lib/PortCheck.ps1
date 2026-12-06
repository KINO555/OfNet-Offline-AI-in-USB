function Test-PortablePortAvailable {
    param(
        [Parameter(Mandatory = $true)]
        [string]$HostName,

        [Parameter(Mandatory = $true)]
        [int]$Port
    )

    $listener = $null
    try {
        $address = [Net.IPAddress]::Parse($HostName)
        $listener = New-Object Net.Sockets.TcpListener($address, $Port)
        $listener.Start()
        return $true
    }
    catch {
        return $false
    }
    finally {
        if ($null -ne $listener) {
            $listener.Stop()
        }
    }
}

function Assert-PortablePortAvailable {
    param(
        [Parameter(Mandatory = $true)]
        [string]$HostName,

        [Parameter(Mandatory = $true)]
        [int]$Port
    )

    if (-not (Test-PortablePortAvailable -HostName $HostName -Port $Port)) {
        throw "Port is already in use: $HostName`:$Port`nClose the program using it or change app.port in config.json."
    }
}
