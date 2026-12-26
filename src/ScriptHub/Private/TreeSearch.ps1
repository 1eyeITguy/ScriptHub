# Tree search (names, tag: filter, file contents) and the tree's display model, Favorites and Recent included.
# WPF-free so it can be unit tested. The window binds the TreeView to display nodes built here; the data
# nodes from Get-ScriptTree are never changed, so clearing a search restores the tree exactly.
#
# Display node shape (every node has every property: the module runs under Set-StrictMode 2):
#   Kind ('file' / 'folder' / 'favorites' / 'recent'), Name, RelativePath, FullPath, IsFolder, Extension, Size,
#   FileCount, Children (object[]), TreeBadges (shared with the data node, or $null), IsExpanded,
#   Detail (muted text after the name), IsFavorite, Key (expansion state key), Node (the data node or $null),
#   Icon / HasIcon (folder icon from scripthub.json), Tip (tooltip: path, plus the folder description)

function ConvertTo-ScriptHubSearchQuery {
    # 'wifi tag:admin' -> @{ Terms = @('wifi'); Tags = @('admin'); Text = 'wifi tag:admin'; IsEmpty = $false }
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param([AllowNull()][AllowEmptyString()][string]$Text)

    $terms = New-Object System.Collections.Generic.List[string]
    $tags = New-Object System.Collections.Generic.List[string]
    $clean = ''
    if ($Text) { $clean = $Text.Trim() }
    foreach ($word in ($clean -split '\s+')) {
        if (-not $word) { continue }
        $lower = $word.ToLowerInvariant()
        if ($lower.StartsWith('tag:')) {
            $tag = $lower.Substring(4)
            if ($tag) { $tags.Add($tag) }
        }
        else { $terms.Add($lower) }
    }
    return [pscustomobject]@{
        Text    = $clean
        Terms   = [string[]]$terms.ToArray()
        Tags    = [string[]]$tags.ToArray()
        IsEmpty = ($terms.Count -eq 0 -and $tags.Count -eq 0)
    }
}

function Get-ScriptHubSearchTag {
    # Words 'tag:' matches for a script's badges: admin, reboot, readonly, ps7 / ps5 / 5.1, and custom tags.
    [CmdletBinding()]
    [OutputType([string])]
    param([AllowNull()][object[]]$Badges)

    foreach ($badge in @($Badges)) {
        if ($null -eq $badge) { continue }
        $kind = [string]$badge.Kind
        $name = ([string]$badge.Name).ToLowerInvariant()
        if ($kind -eq 'shell') {
            if ($name -match '7') { 'ps7'; 'pwsh' } else { 'ps5'; '5.1'; 'desktop' }
        }
        elseif ($kind -eq 'tag') { $name }
        else {
            $kind
            $name.Replace(' ', '').Replace('-', '')
        }
    }
}

function Test-ScriptHubSearchMatch {
    # Every term must appear in the file name, relative path or synopsis; every tag must match a badge word.
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory = $true)]$Node,
        [Parameter(Mandatory = $true)][pscustomobject]$Query
    )

    if ($Query.IsEmpty) { return $true }
    $synopsis = ''
    $tags = @()
    if ($Node.PSObject.Properties['SearchSynopsis']) { $synopsis = [string]$Node.SearchSynopsis }
    if ($Node.PSObject.Properties['SearchTags']) { $tags = @($Node.SearchTags) }

    $haystack = ($Node.RelativePath + "`n" + $synopsis).ToLowerInvariant()
    foreach ($term in $Query.Terms) {
        if ($haystack.IndexOf($term, [System.StringComparison]::Ordinal) -lt 0) { return $false }
    }
    foreach ($wanted in $Query.Tags) {
        $found = $false
        foreach ($tag in $tags) {
            if (([string]$tag).StartsWith($wanted, [System.StringComparison]::Ordinal)) { $found = $true; break }
        }
        if (-not $found) { return $false }
    }
    return $true
}

function New-ScriptHubDisplayNode {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Builds an in-memory object only.')]
    param(
        [Parameter(Mandatory = $true)][ValidateSet('file', 'folder', 'favorites', 'recent')][string]$Kind,
        $Node,
        [string]$Name,
        [object[]]$Children = @(),
        [bool]$IsExpanded = $false,
        [string]$Detail = '',
        [bool]$IsFavorite = $false,
        [AllowNull()]$FolderInfo
    )

    $badges = $null
    if ($Node -and $Node.PSObject.Properties['TreeBadges']) { $badges = $Node.TreeBadges }
    $relative = ''
    $full = ''
    $extension = ''
    $size = [long]0
    $fileCount = @($Children).Count
    if ($Node) {
        $relative = [string]$Node.RelativePath
        $full = [string]$Node.FullPath
        $extension = [string]$Node.Extension
        $size = [long]$Node.Size
        if (-not $Name) { $Name = [string]$Node.Name }
        if ($Kind -eq 'folder' -or $Kind -eq 'file') { $fileCount = [int]$Node.FileCount }
    }
    $icon = ''
    $tip = $relative
    if ($FolderInfo) {
        $icon = [string]$FolderInfo.Icon
        if ($FolderInfo.Description) { $tip = $(if ($relative) { "{0}`n{1}" -f $relative, $FolderInfo.Description } else { $FolderInfo.Description }) }
    }
    return [pscustomobject]@{
        Kind         = $Kind
        Name         = $Name
        RelativePath = $relative
        FullPath     = $full
        IsFolder     = ($Kind -ne 'file')
        Extension    = $extension
        Size         = $size
        FileCount    = $fileCount
        Children     = [object[]]@($Children)
        TreeBadges   = $badges
        IsExpanded   = $IsExpanded
        Detail       = $Detail
        IsFavorite   = $IsFavorite
        Key          = $(if ($Kind -eq 'favorites' -or $Kind -eq 'recent') { $Kind + ':' } else { 'tree:' + $relative })
        Node         = $Node
        Icon         = $icon
        HasIcon      = [bool]$icon
        Tip          = $(if ($tip) { $tip } else { $null })
    }
}

function Get-ScriptHubTreeDisplay {
    # Builds the TreeView's items: Favorites and Recent (when not searching), then the folder tree, filtered by
    # the query (name / path / synopsis / tag:) or by content-search results (relative path -> match count).
    # Returns @{ Items; MatchCount; FileCount }.
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)][pscustomobject]$Tree,
        [pscustomobject]$Query,
        [hashtable]$ContentMatches,
        [hashtable]$Expanded = @{},
        [string[]]$Favorites = @(),
        [string[]]$Recent = @(),
        [hashtable]$Folders = @{}   # scripthub.json "folders" (Manifest.Folders)
    )

    $searching = ($null -ne $ContentMatches) -or ($Query -and -not $Query.IsEmpty)
    $favoriteSet = New-Object 'System.Collections.Generic.HashSet[string]' -ArgumentList ([StringComparer]::OrdinalIgnoreCase)
    foreach ($path in @($Favorites)) { if ($path) { $null = $favoriteSet.Add($path) } }

    $state = @{ Matches = 0 }
    $items = New-Object System.Collections.Generic.List[object]

    if (-not $searching) {
        $byPath = @{}
        foreach ($file in @(Get-ScriptTreeNode -Tree $Tree -FilesOnly)) { $byPath[$file.RelativePath.ToLowerInvariant()] = $file }
        foreach ($group in @(@{ Kind = 'favorites'; Name = 'Favorites'; Paths = @($Favorites) }, @{ Kind = 'recent'; Name = 'Recent'; Paths = @($Recent) })) {
            $children = New-Object System.Collections.Generic.List[object]
            $seen = New-Object 'System.Collections.Generic.HashSet[string]' -ArgumentList ([StringComparer]::OrdinalIgnoreCase)
            foreach ($path in $group.Paths) {
                if (-not $path -or -not $seen.Add($path)) { continue }
                $file = $byPath[$path.ToLowerInvariant()]
                if ($null -eq $file) { continue }   # missing in this ref / folder: hidden, not deleted
                $folder = ''
                $slash = $file.RelativePath.LastIndexOf('/')
                if ($slash -gt 0) { $folder = $file.RelativePath.Substring(0, $slash) }
                $children.Add((New-ScriptHubDisplayNode -Kind 'file' -Node $file -Detail $folder -IsFavorite $favoriteSet.Contains($file.RelativePath)))
            }
            if ($children.Count -eq 0) { continue }
            $key = $group.Kind + ':'
            $open = $true
            if ($Expanded.ContainsKey($key)) { $open = [bool]$Expanded[$key] }
            $items.Add((New-ScriptHubDisplayNode -Kind $group.Kind -Name $group.Name -Children $children.ToArray() -IsExpanded $open -Detail ([string]$children.Count)))
        }
    }

    foreach ($child in @(ConvertTo-ScriptHubDisplayChildren -Folder $Tree -Query $Query -ContentMatches $ContentMatches -Expanded $Expanded -FavoriteSet $favoriteSet -Searching $searching -State $state -Folders $Folders)) {
        $items.Add($child)
    }
    return [pscustomobject]@{
        Items      = $items.ToArray()
        MatchCount = $state.Matches
        Searching  = $searching
    }
}

function ConvertTo-ScriptHubDisplayChildren {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'Returns the children of one folder.')]
    param(
        [Parameter(Mandatory = $true)][pscustomobject]$Folder,
        [pscustomobject]$Query,
        [hashtable]$ContentMatches,
        [hashtable]$Expanded,
        $FavoriteSet,
        [bool]$Searching,
        [hashtable]$State,
        [hashtable]$Folders = @{}
    )

    foreach ($child in @($Folder.Children)) {
        if ($child.IsFolder) {
            $kids = @(ConvertTo-ScriptHubDisplayChildren -Folder $child -Query $Query -ContentMatches $ContentMatches -Expanded $Expanded -FavoriteSet $FavoriteSet -Searching $Searching -State $State -Folders $Folders)
            if ($Searching -and $kids.Count -eq 0) { continue }
            $open = $Searching   # matching folders auto-expand
            if (-not $Searching) {
                $key = 'tree:' + $child.RelativePath
                $open = ($Expanded.ContainsKey($key) -and [bool]$Expanded[$key])
            }
            $display = New-ScriptHubDisplayNode -Kind 'folder' -Node $child -Children $kids -IsExpanded $open -FolderInfo $Folders[$child.RelativePath.ToLowerInvariant()]
            if ($Searching) {
                # Matching files at any depth below this folder.
                $matched = 0
                foreach ($kid in $kids) { if ($kid.IsFolder) { $matched += $kid.FileCount } else { $matched++ } }
                $display.FileCount = $matched
                $display.Detail = [string]$matched
            }
            $display
            continue
        }

        $detail = ''
        if ($null -ne $ContentMatches) {
            if (-not $ContentMatches.ContainsKey($child.RelativePath)) { continue }
            $count = [int]$ContentMatches[$child.RelativePath]
            $detail = $(if ($count -eq 1) { '1 match' } else { '{0} matches' -f $count })
        }
        elseif ($Searching -and -not (Test-ScriptHubSearchMatch -Node $child -Query $Query)) { continue }
        if ($Searching) { $State.Matches++ }
        New-ScriptHubDisplayNode -Kind 'file' -Node $child -Detail $detail -IsFavorite ($null -ne $FavoriteSet -and $FavoriteSet.Contains($child.RelativePath))
    }
}

function Find-ScriptHubContentMatch {
    # Repo-wide content search: files (relative paths under Root) containing Text, case-insensitive, with the
    # number of matches. Skips binary files and files over 1 MB. Cache (optional, synchronized) maps
    # 'path|lastWriteTicks' -> text so repeated searches don't re-read the disk. Runs in a background runspace,
    # so it uses nothing but .NET.
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)][string]$Root,
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][string[]]$Paths,
        [Parameter(Mandatory = $true)][string]$Text,
        [hashtable]$Cache
    )

    if (-not $Text) { return }
    foreach ($relative in $Paths) {
        $full = [System.IO.Path]::Combine($Root, $relative.Replace('/', '\'))
        try {
            $info = New-Object System.IO.FileInfo -ArgumentList $full
            if (-not $info.Exists -or $info.Length -gt 1MB) { continue }
            $key = $full + '|' + $info.LastWriteTimeUtc.Ticks
            $content = $null
            if ($Cache -and $Cache.ContainsKey($key)) { $content = [string]$Cache[$key] }
            else {
                $bytes = [System.IO.File]::ReadAllBytes($full)
                if ([Array]::IndexOf($bytes, [byte]0) -ge 0) { $content = '' }   # binary
                else {
                    $reader = New-Object System.IO.StreamReader -ArgumentList (New-Object System.IO.MemoryStream -ArgumentList (, $bytes)), ([System.Text.Encoding]::UTF8), $true
                    try { $content = $reader.ReadToEnd() } finally { $reader.Dispose() }
                }
                if ($Cache) { $Cache[$key] = $content }
            }
            $count = 0
            $index = $content.IndexOf($Text, [System.StringComparison]::OrdinalIgnoreCase)
            while ($index -ge 0) {
                $count++
                $index = $content.IndexOf($Text, $index + $Text.Length, [System.StringComparison]::OrdinalIgnoreCase)
            }
            if ($count -gt 0) { [pscustomobject]@{ Path = $relative; Count = $count } }
        }
        catch { Write-Verbose "Content search skipped ${relative}: $($_.Exception.Message)" }
    }
}
