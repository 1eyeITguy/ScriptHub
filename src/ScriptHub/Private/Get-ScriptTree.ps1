# Folder -> tree model. WPF-free so it can run headless and be unit tested.
#
# Node shape (PSCustomObject):
#   Name, RelativePath ('Install/7zip.ps1', '' for the root), FullPath, IsFolder,
#   Extension ('.ps1', lower case, '' for folders), Size (bytes, 0 for folders),
#   FileCount (files at or below this node), Children (object[], folders first then files)

$script:DefaultInclude = @('*.ps1', '*.md', '*.sh', '*.xml', '*.json')

function Get-ScriptTree {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Root,

        [string[]]$Include = $script:DefaultInclude,

        # Globs on the relative path, e.g. '**/draft/**' or 'old/*' (from scripthub.json "exclude").
        [string[]]$Exclude = @()
    )

    $rootFull = [System.IO.Path]::GetFullPath($Root)
    if (-not [System.IO.Directory]::Exists($rootFull)) {
        throw "Folder not found: $Root"
    }
    $rootFull = $rootFull.TrimEnd('\', '/')
    if ($rootFull.Length -eq 2 -and $rootFull[1] -eq ':') { $rootFull += '\' }

    $patterns = New-Object System.Collections.Generic.List[System.Management.Automation.WildcardPattern]
    foreach ($glob in @($Include)) {
        if ([string]::IsNullOrWhiteSpace($glob)) { continue }
        $patterns.Add((New-Object System.Management.Automation.WildcardPattern -ArgumentList $glob.Trim(), ([System.Management.Automation.WildcardOptions]::IgnoreCase)))
    }

    $excludes = New-Object System.Collections.Generic.List[System.Management.Automation.WildcardPattern]
    foreach ($glob in @($Exclude)) {
        $pattern = ConvertTo-ScriptTreeExcludePattern -Glob $glob
        if ($pattern) { $excludes.Add((New-Object System.Management.Automation.WildcardPattern -ArgumentList $pattern, ([System.Management.Automation.WildcardOptions]::IgnoreCase))) }
    }

    $rootInfo = New-Object System.IO.DirectoryInfo -ArgumentList $rootFull
    $node = ConvertTo-ScriptTreeFolderNode -Directory $rootInfo -RelativePath '' -Patterns $patterns -Excludes $excludes
    return $node
}

function ConvertTo-ScriptTreeExcludePattern {
    # 'draft/**' -> '/draft/*'; '**/old/**' -> '*/old/*'. Paths are matched as '/<relative path>' (folders end in '/').
    # PowerShell's '*' already crosses '/', so '**' is just '*'.
    [CmdletBinding()]
    [OutputType([string])]
    param([AllowNull()][AllowEmptyString()][string]$Glob)

    if ([string]::IsNullOrWhiteSpace($Glob)) { return $null }
    $pattern = $Glob.Trim().Replace('\', '/')
    while ($pattern.Contains('**')) { $pattern = $pattern.Replace('**', '*') }
    if (-not $pattern.StartsWith('*') -and -not $pattern.StartsWith('/')) { $pattern = '/' + $pattern }
    return $pattern
}

function Test-ScriptTreeExclude {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory = $true)][string]$MatchPath,
        [AllowEmptyCollection()][System.Collections.Generic.List[System.Management.Automation.WildcardPattern]]$Excludes
    )

    if ($null -eq $Excludes) { return $false }
    foreach ($pattern in $Excludes) {
        if ($pattern.IsMatch($MatchPath)) { return $true }
    }
    return $false
}

function Test-ScriptTreeSkip {
    # True for entries the tree never shows: dot-names (.git, .github, .vscode: hidden by convention, and a GitHub
    # zip doesn't keep the Hidden attribute), hidden/system items and reparse points (avoids junction loops).
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory = $true)][System.IO.FileSystemInfo]$Item)

    if ($Item.Name.StartsWith('.')) { return $true }
    $attributes = $Item.Attributes
    $skipMask = [System.IO.FileAttributes]::Hidden -bor [System.IO.FileAttributes]::System -bor [System.IO.FileAttributes]::ReparsePoint
    return (($attributes -band $skipMask) -ne 0)
}

function ConvertTo-ScriptTreeFolderNode {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)][System.IO.DirectoryInfo]$Directory,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$RelativePath,
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][System.Collections.Generic.List[System.Management.Automation.WildcardPattern]]$Patterns,
        [AllowEmptyCollection()][System.Collections.Generic.List[System.Management.Automation.WildcardPattern]]$Excludes
    )

    $children = New-Object System.Collections.Generic.List[object]
    $fileCount = 0

    try {
        [System.IO.DirectoryInfo[]]$subDirs = $Directory.GetDirectories()
        [System.IO.FileInfo[]]$files = $Directory.GetFiles()
    }
    catch [System.UnauthorizedAccessException] {
        $subDirs = [System.IO.DirectoryInfo[]]@()
        $files = [System.IO.FileInfo[]]@()
    }

    # Ordinal, case-insensitive sort so 5.1 (NLS) and 7 (ICU) order names identically.
    if ($subDirs.Length -gt 1) {
        [string[]]$dirKeys = foreach ($d in $subDirs) { $d.Name }
        [Array]::Sort($dirKeys, $subDirs, [StringComparer]::OrdinalIgnoreCase)
    }
    if ($files.Length -gt 1) {
        [string[]]$fileKeys = foreach ($f in $files) { $f.Name }
        [Array]::Sort($fileKeys, $files, [StringComparer]::OrdinalIgnoreCase)
    }

    foreach ($sub in $subDirs) {
        if (Test-ScriptTreeSkip -Item $sub) { continue }
        $childRel = if ($RelativePath) { $RelativePath + '/' + $sub.Name } else { $sub.Name }
        if (Test-ScriptTreeExclude -MatchPath ('/' + $childRel + '/') -Excludes $Excludes) { continue }
        $childNode = ConvertTo-ScriptTreeFolderNode -Directory $sub -RelativePath $childRel -Patterns $Patterns -Excludes $Excludes
        # Hide folders that contain no matching files at any depth.
        if ($childNode.FileCount -gt 0) {
            $children.Add($childNode)
            $fileCount += $childNode.FileCount
        }
    }

    foreach ($file in $files) {
        if (Test-ScriptTreeSkip -Item $file) { continue }
        $matched = $false
        foreach ($pattern in $Patterns) {
            if ($pattern.IsMatch($file.Name)) { $matched = $true; break }
        }
        if (-not $matched) { continue }
        if ($file.Name -eq 'scripthub.hashes.json') { continue }   # generated integrity data, not content

        $childRel = if ($RelativePath) { $RelativePath + '/' + $file.Name } else { $file.Name }
        if (Test-ScriptTreeExclude -MatchPath ('/' + $childRel) -Excludes $Excludes) { continue }
        $children.Add([pscustomobject]@{
                Name         = $file.Name
                RelativePath = $childRel
                FullPath     = $file.FullName
                IsFolder     = $false
                Extension    = $file.Extension.ToLowerInvariant()
                Size         = [long]$file.Length
                FileCount    = 1
                Children     = [object[]]@()
            })
        $fileCount++
    }

    return [pscustomobject]@{
        Name         = $Directory.Name
        RelativePath = $RelativePath
        FullPath     = $Directory.FullName
        IsFolder     = $true
        Extension    = ''
        Size         = [long]0
        FileCount    = $fileCount
        Children     = $children.ToArray()
    }
}

function Get-ScriptTreeNode {
    # Flattens a tree (depth first, display order). -FilesOnly / -FoldersOnly filter the result.
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)][pscustomobject]$Tree,
        [switch]$FilesOnly,
        [switch]$FoldersOnly
    )

    $stack = New-Object System.Collections.Generic.Stack[object]
    $stack.Push($Tree)
    while ($stack.Count -gt 0) {
        $current = $stack.Pop()
        $isRoot = [object]::ReferenceEquals($current, $Tree)
        if (-not $isRoot) {
            if ($current.IsFolder) {
                if (-not $FilesOnly) { $current }
            }
            elseif (-not $FoldersOnly) {
                $current
            }
        }
        $kids = @($current.Children)
        for ($i = $kids.Count - 1; $i -ge 0; $i--) { $stack.Push($kids[$i]) }
    }
}
