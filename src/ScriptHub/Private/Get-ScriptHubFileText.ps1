# Reads a file for display. WPF-free.
# Never uses Get-Content (5.1 defaults to ANSI): decodes as UTF-8 unless a BOM says otherwise,
# strips the BOM, and reports binary files instead of returning garbage.

function Get-ScriptHubFileText {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)][string]$Path
    )

    $info = New-Object System.IO.FileInfo -ArgumentList $Path
    if (-not $info.Exists) { throw "File not found: $Path" }

    $result = [pscustomobject]@{
        Path     = $info.FullName
        Size     = [long]$info.Length
        IsBinary = $false
        Encoding = 'utf-8'
        Text     = ''
    }
    if ($info.Length -eq 0) { return $result }

    $stream = [System.IO.File]::Open($info.FullName, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
    try {
        $probeLength = [int][Math]::Min([long]8000, $info.Length)
        $probe = New-Object byte[] $probeLength
        $read = 0
        while ($read -lt $probeLength) {
            $n = $stream.Read($probe, $read, $probeLength - $read)
            if ($n -le 0) { break }
            $read += $n
        }

        $hasUtf16Bom = ($read -ge 2) -and (($probe[0] -eq 0xFF -and $probe[1] -eq 0xFE) -or ($probe[0] -eq 0xFE -and $probe[1] -eq 0xFF))
        if (-not $hasUtf16Bom) {
            for ($i = 0; $i -lt $read; $i++) {
                if ($probe[$i] -eq 0) {
                    $result.IsBinary = $true
                    return $result
                }
            }
        }

        $null = $stream.Seek(0, [System.IO.SeekOrigin]::Begin)
        $reader = New-Object System.IO.StreamReader -ArgumentList $stream, (New-Object System.Text.UTF8Encoding -ArgumentList $false), $true
        try {
            $result.Text = $reader.ReadToEnd()
            $result.Encoding = $reader.CurrentEncoding.WebName
        }
        finally {
            $reader.Dispose()
        }
    }
    finally {
        $stream.Dispose()
    }

    return $result
}

function Format-ScriptHubFileSize {
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory = $true)][long]$Bytes)

    $culture = [System.Globalization.CultureInfo]::InvariantCulture
    if ($Bytes -lt 1024) { return ('{0} B' -f $Bytes) }
    if ($Bytes -lt 1048576) { return [string]::Format($culture, '{0:0.#} KB', ($Bytes / 1024.0)) }
    return [string]::Format($culture, '{0:0.#} MB', ($Bytes / 1048576.0))
}
