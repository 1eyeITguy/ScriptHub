# Load/save settings.json. WPF-free.
# Location: %LOCALAPPDATA%\ScriptHub, falling back to %TEMP%\ScriptHub when the profile isn't writable (OOBE).
# $env:SCRIPTHUB_SETTINGS_DIR overrides the folder (used by tests).

function Get-ScriptHubDataDirectory {
    [CmdletBinding()]
    [OutputType([string])]
    param()

    $candidates = New-Object System.Collections.Generic.List[string]
    if ($env:SCRIPTHUB_SETTINGS_DIR) { $candidates.Add($env:SCRIPTHUB_SETTINGS_DIR) }
    if ($env:LOCALAPPDATA) { $candidates.Add((Join-Path $env:LOCALAPPDATA 'ScriptHub')) }
    $candidates.Add((Join-Path ([System.IO.Path]::GetTempPath()) 'ScriptHub'))

    foreach ($dir in $candidates) {
        try {
            if (-not [System.IO.Directory]::Exists($dir)) { $null = [System.IO.Directory]::CreateDirectory($dir) }
            $probe = Join-Path $dir ('.write-test-' + [guid]::NewGuid().ToString('N'))
            [System.IO.File]::WriteAllText($probe, '')
            [System.IO.File]::Delete($probe)
            return $dir
        }
        catch {
            Write-Verbose "Settings folder not writable: $dir ($($_.Exception.Message))"
        }
    }
    throw 'No writable folder found for ScriptHub settings.'
}

function Get-ScriptHubDefaultSetting {
    [CmdletBinding()]
    [OutputType([hashtable])]
    param()

    return @{
        Theme        = 'Dark'
        WindowLeft   = $null
        WindowTop    = $null
        WindowWidth  = 1200
        WindowHeight = 780
        WindowState  = 'Normal'
        TreeWidth    = 300
        MarkdownMode = 'Source'
        RunShell     = $null      # 'pwsh' / 'powershell': last Run bar choice
        LastUpdateCheck    = ''   # update notice (SPEC 16.5)
        LatestVersion      = ''
        LatestVersionUrl   = ''
        LatestIsPrerelease = $false
        SkippedVersion     = ''
        Favorites          = @{}  # source key -> repo paths (Favorites.ps1)
        RecentHidden       = @{}  # source key -> @{ repo path -> time } ("Remove from Recent")
        RecentClearedAt    = @{}  # source key -> time ("Clear Recent")
        LastFile           = @{}  # source key -> repo path of the last selected file
    }
}

function Read-ScriptHubSetting {
    # Returns a hashtable: defaults overlaid with whatever valid values settings.json holds.
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([string]$Directory)

    $settings = Get-ScriptHubDefaultSetting
    try {
        if (-not $Directory) { $Directory = Get-ScriptHubDataDirectory }
        $file = Join-Path $Directory 'settings.json'
        if (-not [System.IO.File]::Exists($file)) { return $settings }

        $json = [System.IO.File]::ReadAllText($file, [System.Text.Encoding]::UTF8)
        if ([string]::IsNullOrWhiteSpace($json)) { return $settings }
        $data = ConvertFrom-Json -InputObject $json
        if ($null -eq $data) { return $settings }

        # Copy every stored property, including ones newer builds added (forward compatible).
        foreach ($prop in $data.PSObject.Properties) {
            $settings[$prop.Name] = $prop.Value
        }
    }
    catch {
        Write-Verbose "Ignoring unreadable settings file: $($_.Exception.Message)"
        return (Get-ScriptHubDefaultSetting)
    }
    return $settings
}

function Save-ScriptHubSetting {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Settings,
        [string]$Directory
    )

    try {
        if (-not $Directory) { $Directory = Get-ScriptHubDataDirectory }
        $file = Join-Path $Directory 'settings.json'
        $json = ConvertTo-Json -InputObject $Settings -Depth 10
        [System.IO.File]::WriteAllText($file, $json, (New-Object System.Text.UTF8Encoding -ArgumentList $true))
    }
    catch {
        Write-Warning "Could not save ScriptHub settings: $($_.Exception.Message)"
    }
}
