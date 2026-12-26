# Favorites, Recent and the last selected file (SPEC 16.2, 6). WPF-free.
#
# Everything is keyed by the source ('github:owner/repo' or 'local:<repo root>') plus the path inside the repo,
# so entries survive ref changes and different -Path folders. Entries whose file isn't in the current tree are
# hidden, not deleted. Recent comes from history.jsonl; "Remove from Recent" / "Clear Recent" only record a
# time in settings.json (runs before it are hidden), so the run log itself is never rewritten.

function Get-ScriptHubSourceKey {
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory = $true)][pscustomobject]$Source)

    if ($Source.Kind -eq 'GitHub') { return ('github:{0}/{1}' -f $Source.Owner, $Source.Repo).ToLowerInvariant() }
    return ('local:' + ([string]$Source.RepoRoot).TrimEnd('\', '/')).ToLowerInvariant()
}

function ConvertTo-ScriptHubRepoPath {
    # Tree-relative path -> path inside the repo ('cloudscripts/x.ps1' when browsing -Path cloudscripts).
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true)][pscustomobject]$Source,
        [Parameter(Mandatory = $true)][string]$RelativePath
    )

    $sub = ([string]$Source.SubPath).Trim('/', '\').Replace('\', '/')
    if ($sub) { return ($sub + '/' + $RelativePath) }
    return $RelativePath
}

function ConvertFrom-ScriptHubRepoPath {
    # Path inside the repo -> tree-relative path, or $null when it is outside the folder being browsed.
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true)][pscustomobject]$Source,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$RepoPath
    )

    $path = $RepoPath.Replace('\', '/').Trim('/')
    if (-not $path) { return $null }
    $sub = ([string]$Source.SubPath).Trim('/', '\').Replace('\', '/')
    if (-not $sub) { return $path }
    if ($path.StartsWith($sub + '/', [System.StringComparison]::OrdinalIgnoreCase)) { return $path.Substring($sub.Length + 1) }
    return $null
}

function Get-ScriptHubSettingMap {
    # A settings value that is a key -> value map. settings.json gives PSCustomObjects back; this returns
    # (and stores) a hashtable so callers can add keys.
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Settings,
        [Parameter(Mandatory = $true)][string]$Name
    )

    $value = $null
    if ($Settings.ContainsKey($Name)) { $value = $Settings[$Name] }
    if ($value -is [hashtable]) { return $value }
    $map = @{}
    if ($null -ne $value -and $value -is [System.Management.Automation.PSCustomObject]) {
        foreach ($prop in $value.PSObject.Properties) { $map[$prop.Name] = $prop.Value }
    }
    $Settings[$Name] = $map
    return $map
}

function Get-ScriptHubFavoritePath {
    # Tree-relative paths of the favorites for this source, in the order they were added.
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Settings,
        [Parameter(Mandatory = $true)][pscustomobject]$Source
    )

    $map = Get-ScriptHubSettingMap -Settings $Settings -Name 'Favorites'
    $key = Get-ScriptHubSourceKey -Source $Source
    if (-not $map.ContainsKey($key)) { return }
    foreach ($repoPath in @($map[$key])) {
        if (-not $repoPath) { continue }
        $relative = ConvertFrom-ScriptHubRepoPath -Source $Source -RepoPath ([string]$repoPath)
        if ($relative) { $relative }
    }
}

function Set-ScriptHubFavorite {
    # Adds or removes one favorite. Returns $true when the file is a favorite afterwards.
    [CmdletBinding(SupportsShouldProcess = $true)]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Settings,
        [Parameter(Mandatory = $true)][pscustomobject]$Source,
        [Parameter(Mandatory = $true)][string]$RelativePath,
        [Parameter(Mandatory = $true)][bool]$Favorite
    )

    $map = Get-ScriptHubSettingMap -Settings $Settings -Name 'Favorites'
    $key = Get-ScriptHubSourceKey -Source $Source
    $repoPath = ConvertTo-ScriptHubRepoPath -Source $Source -RelativePath $RelativePath
    $list = New-Object System.Collections.Generic.List[string]
    if ($map.ContainsKey($key)) {
        foreach ($item in @($map[$key])) {
            if ($item -and -not ([string]$item).Equals($repoPath, [System.StringComparison]::OrdinalIgnoreCase)) { $list.Add([string]$item) }
        }
    }
    if ($Favorite) { $list.Add($repoPath) }
    if ($PSCmdlet.ShouldProcess($repoPath, $(if ($Favorite) { 'Add favorite' } else { 'Remove favorite' }))) {
        $map[$key] = [string[]]$list.ToArray()
    }
    return $Favorite
}

function Test-ScriptHubFavorite {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Settings,
        [Parameter(Mandatory = $true)][pscustomobject]$Source,
        [Parameter(Mandatory = $true)][string]$RelativePath
    )

    foreach ($path in @(Get-ScriptHubFavoritePath -Settings $Settings -Source $Source)) {
        if ($path.Equals($RelativePath, [System.StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return $false
}

function ConvertFrom-ScriptHubHistoryEntry {
    # A history.jsonl entry -> @{ Path (tree-relative); RepoPath; Time (UTC) } for this source, or $null.
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)][pscustomobject]$Source,
        [Parameter(Mandatory = $true)]$Entry
    )

    if (-not $Entry.PSObject.Properties['source'] -or -not $Entry.PSObject.Properties['script']) { return $null }
    $entrySource = [string]$Entry.source
    $script = ([string]$Entry.script).Replace('\', '/').Trim('/')
    if (-not $entrySource -or -not $script) { return $null }

    $relative = $null
    $repoPath = $null
    if ($Source.Kind -eq 'GitHub') {
        if (-not $entrySource.StartsWith('github:', [System.StringComparison]::OrdinalIgnoreCase)) { return $null }
        $parts = $entrySource.Substring(7).Split('/')
        if ($parts.Count -lt 2) { return $null }
        if (('github:{0}/{1}' -f $parts[0], $parts[1]).ToLowerInvariant() -ne (Get-ScriptHubSourceKey -Source $Source)) { return $null }
        $repoPath = $script
        if ($parts.Count -gt 2) { $repoPath = (($parts[2..($parts.Count - 1)]) -join '/') + '/' + $script }
        $relative = ConvertFrom-ScriptHubRepoPath -Source $Source -RepoPath $repoPath
    }
    else {
        # Local runs record the folder that was browsed; compare full paths.
        if ($entrySource.StartsWith('github:', [System.StringComparison]::OrdinalIgnoreCase)) { return $null }
        try { $full = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($entrySource, $script.Replace('/', '\'))) } catch { return $null }
        $root = ([string]$Source.Root).TrimEnd('\', '/') + '\'
        if (-not $full.StartsWith($root, [System.StringComparison]::OrdinalIgnoreCase)) { return $null }
        $relative = $full.Substring($root.Length).Replace('\', '/')
        $repoPath = ConvertTo-ScriptHubRepoPath -Source $Source -RelativePath $relative
    }
    if (-not $relative) { return $null }

    $time = $null
    if ($Entry.PSObject.Properties['timestamp']) { $time = ConvertTo-ScriptHubUtcDate -Value $Entry.timestamp }
    return [pscustomobject]@{ Path = $relative; RepoPath = $repoPath; Time = $time }
}

function Get-ScriptHubRecentPath {
    # Tree-relative paths of the last Count distinct scripts run from this source, newest first.
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Settings,
        [Parameter(Mandatory = $true)][pscustomobject]$Source,
        [AllowEmptyCollection()][object[]]$History = @(),
        [int]$Count = 10
    )

    $key = Get-ScriptHubSourceKey -Source $Source
    $clearedMap = Get-ScriptHubSettingMap -Settings $Settings -Name 'RecentClearedAt'
    $hiddenMap = Get-ScriptHubSettingMap -Settings $Settings -Name 'RecentHidden'
    $cleared = $null
    if ($clearedMap.ContainsKey($key)) { $cleared = ConvertTo-ScriptHubUtcDate -Value $clearedMap[$key] }
    $hidden = @{}
    if ($hiddenMap.ContainsKey($key)) {
        $value = $hiddenMap[$key]
        if ($value -is [hashtable]) { foreach ($k in $value.Keys) { $hidden[[string]$k] = $value[$k] } }
        elseif ($null -ne $value) { foreach ($prop in $value.PSObject.Properties) { $hidden[$prop.Name] = $prop.Value } }
    }

    $seen = New-Object 'System.Collections.Generic.HashSet[string]' -ArgumentList ([StringComparer]::OrdinalIgnoreCase)
    $found = 0
    foreach ($entry in @($History)) {   # newest first (Read-ScriptHubRunHistory)
        if ($found -ge $Count) { break }
        if ($null -eq $entry) { continue }
        $item = ConvertFrom-ScriptHubHistoryEntry -Source $Source -Entry $entry
        if ($null -eq $item) { continue }
        if ($null -ne $cleared -and ($null -eq $item.Time -or $item.Time -le $cleared)) { continue }
        foreach ($hiddenPath in $hidden.Keys) {
            if ($hiddenPath.Equals($item.RepoPath, [System.StringComparison]::OrdinalIgnoreCase)) {
                $hiddenAt = ConvertTo-ScriptHubUtcDate -Value $hidden[$hiddenPath]
                if ($null -ne $hiddenAt -and ($null -eq $item.Time -or $item.Time -le $hiddenAt)) { $item = $null }
                break
            }
        }
        if ($null -eq $item) { continue }
        if ($seen.Add($item.Path)) { $item.Path; $found++ }
    }
}

function Hide-ScriptHubRecent {
    # "Remove from Recent" (one script) or "Clear Recent" (-All): hides runs up to now.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Settings,
        [Parameter(Mandatory = $true)][pscustomobject]$Source,
        [string]$RelativePath,
        [switch]$All
    )

    $key = Get-ScriptHubSourceKey -Source $Source
    $now = [datetime]::UtcNow.ToString('o', [System.Globalization.CultureInfo]::InvariantCulture)
    if ($All) {
        $map = Get-ScriptHubSettingMap -Settings $Settings -Name 'RecentClearedAt'
        $map[$key] = $now
        return
    }
    $hiddenMap = Get-ScriptHubSettingMap -Settings $Settings -Name 'RecentHidden'
    $entries = @{}
    if ($hiddenMap.ContainsKey($key)) {
        $value = $hiddenMap[$key]
        if ($value -is [hashtable]) { $entries = $value }
        elseif ($null -ne $value) { foreach ($prop in $value.PSObject.Properties) { $entries[$prop.Name] = $prop.Value } }
    }
    $entries[(ConvertTo-ScriptHubRepoPath -Source $Source -RelativePath $RelativePath)] = $now
    $hiddenMap[$key] = $entries
}

function Get-ScriptHubLastFile {
    # Tree-relative path of the file last selected for this source, or $null.
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Settings,
        [Parameter(Mandatory = $true)][pscustomobject]$Source
    )

    $map = Get-ScriptHubSettingMap -Settings $Settings -Name 'LastFile'
    $key = Get-ScriptHubSourceKey -Source $Source
    if (-not $map.ContainsKey($key) -or -not $map[$key]) { return $null }
    return (ConvertFrom-ScriptHubRepoPath -Source $Source -RepoPath ([string]$map[$key]))
}

function Set-ScriptHubLastFile {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Settings,
        [Parameter(Mandatory = $true)][pscustomobject]$Source,
        [Parameter(Mandatory = $true)][string]$RelativePath
    )

    $map = Get-ScriptHubSettingMap -Settings $Settings -Name 'LastFile'
    if ($PSCmdlet.ShouldProcess($RelativePath, 'Remember last file')) {
        $map[(Get-ScriptHubSourceKey -Source $Source)] = ConvertTo-ScriptHubRepoPath -Source $Source -RelativePath $RelativePath
    }
}
