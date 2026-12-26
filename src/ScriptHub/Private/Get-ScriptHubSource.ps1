# Source resolution: a local folder or a downloaded GitHub repo, plus its scripthub.json and
# scripthub.hashes.json. WPF-free.

function Get-ScriptHubJsonValue {
    # Property of a ConvertFrom-Json object, or $null when missing (no ?. in 5.1).
    [CmdletBinding()]
    param($Object, [Parameter(Mandatory = $true)][string]$Name)

    if ($null -eq $Object) { return $null }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -eq $property) { return $null }
    return $property.Value
}

function ConvertTo-ScriptHubUtcDate {
    # ISO 8601 text (5.1's ConvertFrom-Json) or a DateTime (7's ConvertFrom-Json) -> UTC DateTime; $null if neither.
    [CmdletBinding()]
    param($Value)

    if ($Value -is [datetime]) { return $Value.ToUniversalTime() }
    $parsed = [datetime]::MinValue
    if ($Value -and [datetime]::TryParse([string]$Value, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind, [ref]$parsed)) {
        return $parsed.ToUniversalTime()
    }
    return $null
}

function ConvertTo-ScriptHubUncPath {
    # Z:\scripts on a mapped network drive -> \\server\share\scripts. Elevated windows don't see the
    # user's mapped drives, so a script run "as admin" from Z: would fail with "path not found".
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [string]$RemoteRoot
    )

    if ($Path -notmatch '^([A-Za-z]):(\\|$)') { return $Path }
    $letter = $Matches[1].ToUpperInvariant() + ':'
    if (-not $PSBoundParameters.ContainsKey('RemoteRoot')) {
        $RemoteRoot = $null
        try {
            $drive = New-Object System.IO.DriveInfo -ArgumentList $letter
            if ($drive.DriveType -eq [System.IO.DriveType]::Network) {
                $disk = Get-CimInstance -ClassName Win32_LogicalDisk -Filter ("DeviceID='{0}'" -f $letter) -ErrorAction Stop
                if ($disk) { $RemoteRoot = [string]$disk.ProviderName }
            }
        }
        catch { $RemoteRoot = $null }
    }
    if (-not $RemoteRoot -or -not $RemoteRoot.StartsWith('\\')) { return $Path }
    return $RemoteRoot.TrimEnd('\') + $Path.Substring(2)
}

function Test-ScriptHubRelativePath {
    # True for a relative path that stays inside its root ('scripts', 'a/b'); false for '..', 'C:\x', '/x'.
    [CmdletBinding()]
    [OutputType([bool])]
    param([AllowEmptyString()][string]$Path)

    if (-not $Path) { return $true }
    $normal = $Path.Replace('\', '/')
    if ($normal.StartsWith('/') -or $normal.Contains(':')) { return $false }
    foreach ($segment in $normal.Split('/')) { if ($segment -eq '..') { return $false } }
    return $true
}

function Read-ScriptHubManifest {
    # Returns a normalized object; invalid values are ignored and described in .Warnings (never fatal).
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param([Parameter(Mandatory = $true)][string]$Root)

    $manifest = [pscustomobject]@{
        Found            = $false
        Title            = ''
        Path             = ''
        Include          = [string[]]@()
        Exclude          = [string[]]@()
        DefaultShell     = $null
        Elevate          = $null
        ConfirmBeforeRun = $true
        RequirePinnedRef = $false
        RequireHashes    = $false
        Folders          = @{}   # tree-relative folder path (lower case, '/') -> @{ Icon; Description }
        Warnings         = [string[]]@()
    }
    $file = Join-Path -Path $Root -ChildPath 'scripthub.json'
    if (-not [System.IO.File]::Exists($file)) { return $manifest }
    $manifest.Found = $true
    $warnings = New-Object System.Collections.Generic.List[string]

    try {
        $data = ConvertFrom-Json -InputObject ([System.IO.File]::ReadAllText($file, [System.Text.Encoding]::UTF8))
    }
    catch {
        $manifest.Warnings = [string[]]@(('scripthub.json could not be read and was ignored: {0}' -f $_.Exception.Message))
        return $manifest
    }

    $title = Get-ScriptHubJsonValue -Object $data -Name 'title'
    if ($title -is [string]) { $manifest.Title = $title.Trim() }

    $path = Get-ScriptHubJsonValue -Object $data -Name 'path'
    if ($null -ne $path) {
        if ($path -is [string] -and (Test-ScriptHubRelativePath -Path $path)) { $manifest.Path = $path.Trim().Trim('/', '\') }
        else { $warnings.Add('scripthub.json: "path" must be a folder inside the repo; ignored.') }
    }

    foreach ($key in 'include', 'exclude') {
        $value = Get-ScriptHubJsonValue -Object $data -Name $key
        if ($null -eq $value) { continue }
        $items = @(@($value) | Where-Object { $_ -is [string] -and $_.Trim() } | ForEach-Object { $_.Trim() })
        if ($items.Count -ne @($value).Count) { $warnings.Add(('scripthub.json: "{0}" must be a list of globs; invalid entries ignored.' -f $key)) }
        if ($key -eq 'include') { $manifest.Include = [string[]]$items } else { $manifest.Exclude = [string[]]$items }
    }

    $shell = Get-ScriptHubJsonValue -Object $data -Name 'defaultShell'
    if ($null -ne $shell) {
        if ([string]$shell -match '^(?i)(pwsh|pwsh7|ps7|7)$') { $manifest.DefaultShell = 'pwsh' }
        elseif ([string]$shell -match '^(?i)(powershell|windowspowershell|ps5|5\.1)$') { $manifest.DefaultShell = 'powershell' }
        else { $warnings.Add('scripthub.json: "defaultShell" must be "pwsh" or "powershell"; ignored.') }
    }

    foreach ($pair in @(@('elevate', 'Elevate'), @('confirmBeforeRun', 'ConfirmBeforeRun'))) {
        $value = Get-ScriptHubJsonValue -Object $data -Name $pair[0]
        if ($null -eq $value) { continue }
        if ($value -is [bool]) { $manifest.($pair[1]) = $value }
        else { $warnings.Add(('scripthub.json: "{0}" must be true or false; ignored.' -f $pair[0])) }
    }

    $integrity = Get-ScriptHubJsonValue -Object $data -Name 'integrity'
    if ($null -ne $integrity) {
        foreach ($pair in @(@('requirePinnedRef', 'RequirePinnedRef'), @('requireHashes', 'RequireHashes'))) {
            $value = Get-ScriptHubJsonValue -Object $integrity -Name $pair[0]
            if ($null -eq $value) { continue }
            if ($value -is [bool]) { $manifest.($pair[1]) = $value }
            else { $warnings.Add(('scripthub.json: "integrity.{0}" must be true or false; ignored.' -f $pair[0])) }
        }
    }

    # "folders": { "Install": { "icon": "\uE896", "description": "..." } }, paths relative to the folder shown.
    $folders = Get-ScriptHubJsonValue -Object $data -Name 'folders'
    if ($folders -is [System.Management.Automation.PSCustomObject]) {
        foreach ($entry in $folders.PSObject.Properties) {
            $key = $entry.Name.Trim().Replace('\', '/').Trim('/')
            $icon = Get-ScriptHubJsonValue -Object $entry.Value -Name 'icon'
            $description = Get-ScriptHubJsonValue -Object $entry.Value -Name 'description'
            if (-not $key -or -not (Test-ScriptHubRelativePath -Path $key) -or $entry.Value -isnot [System.Management.Automation.PSCustomObject]) {
                $warnings.Add(('scripthub.json: folders["{0}"] must be a folder path with an icon and/or description; ignored.' -f $entry.Name))
                continue
            }
            $glyph = ''
            if ($null -ne $icon) {
                $glyph = ConvertTo-ScriptHubGlyph -Value ([string]$icon)
                if (-not $glyph) { $warnings.Add(('scripthub.json: folders["{0}"].icon must be one Segoe icon character, e.g. "\uE896" or "E896"; ignored.' -f $entry.Name)) }
            }
            $manifest.Folders[$key.ToLowerInvariant()] = [pscustomobject]@{ Icon = $glyph; Description = ([string]$description).Trim() }
        }
    }
    elseif ($null -ne $folders) { $warnings.Add('scripthub.json: "folders" must be an object of folder paths; ignored.') }

    $manifest.Warnings = $warnings.ToArray()
    return $manifest
}

function ConvertTo-ScriptHubGlyph {
    # A folder icon from scripthub.json: the character itself ("\uE896" in JSON) or its code ("E896", "U+E896",
    # "0xE896", "&#xE896;"). Returns '' when it isn't a single character.
    [CmdletBinding()]
    [OutputType([string])]
    param([AllowEmptyString()][string]$Value)

    $text = $Value.Trim()
    if ($text -match '^(?:U\+|0x|\\u|&#x)?(?<hex>[0-9A-Fa-f]{4,5});?$') {
        try { return [char]::ConvertFromUtf32([Convert]::ToInt32($Matches['hex'], 16)) } catch { return '' }   # surrogate range
    }
    if ($text.Length -eq 1 -or ($text.Length -eq 2 -and [char]::IsSurrogatePair($text, 0))) { return $text }
    return ''
}

function Get-ScriptHubContentHash {
    # SHA256 (upper-case hex). Text files (no NUL byte) are hashed with CRLF -> LF so the value is the same
    # for a Windows checkout, a Linux checkout and a GitHub archive. Binary files are hashed as-is.
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory = $true)][string]$Path)

    $bytes = [System.IO.File]::ReadAllBytes($Path)
    $isText = ([Array]::IndexOf($bytes, [byte]0) -lt 0)
    if ($isText -and [Array]::IndexOf($bytes, [byte]13) -ge 0) {
        $buffer = New-Object System.IO.MemoryStream -ArgumentList $bytes.Length
        $last = $bytes.Length - 1
        for ($i = 0; $i -le $last; $i++) {
            if ($bytes[$i] -eq 13 -and $i -lt $last -and $bytes[$i + 1] -eq 10) { continue }
            $buffer.WriteByte($bytes[$i])
        }
        $bytes = $buffer.ToArray()
        $buffer.Dispose()
    }
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { return ([System.BitConverter]::ToString($sha.ComputeHash($bytes)) -replace '-', '') }
    finally { $sha.Dispose() }
}

function Read-ScriptHubHashFile {
    # Looks for scripthub.hashes.json in ContentRoot (-Path), then Root. Keys are relative to the file's folder.
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param([Parameter(Mandatory = $true)][string]$Root, [string]$ContentRoot)

    $result = [pscustomobject]@{ Found = $false; Path = ''; BaseDirectory = ''; Generated = ''; Files = @{}; Error = '' }
    $candidates = New-Object System.Collections.Generic.List[string]
    if ($ContentRoot) { $candidates.Add($ContentRoot) }
    if (-not $candidates.Contains($Root)) { $candidates.Add($Root) }

    foreach ($directory in $candidates) {
        $file = Join-Path -Path $directory -ChildPath 'scripthub.hashes.json'
        if (-not [System.IO.File]::Exists($file)) { continue }
        $result.Found = $true
        $result.Path = $file
        $result.BaseDirectory = [System.IO.Path]::GetFullPath($directory).TrimEnd('\')
        try {
            $data = ConvertFrom-Json -InputObject ([System.IO.File]::ReadAllText($file, [System.Text.Encoding]::UTF8))
            $algorithm = [string](Get-ScriptHubJsonValue -Object $data -Name 'algorithm')
            if ($algorithm -and $algorithm -ne 'SHA256') { throw ('unsupported algorithm "{0}" (only SHA256)' -f $algorithm) }
            $result.Generated = [string](Get-ScriptHubJsonValue -Object $data -Name 'generated')
            $files = @{}   # case-insensitive, like Windows paths
            $list = Get-ScriptHubJsonValue -Object $data -Name 'files'
            if ($null -ne $list) {
                foreach ($property in $list.PSObject.Properties) {
                    $key = $property.Name.Replace('\', '/')
                    if ($key.StartsWith('./')) { $key = $key.Substring(2) }
                    $files[$key] = ([string]$property.Value).ToUpperInvariant()
                }
            }
            $result.Files = $files
        }
        catch {
            $result.Error = ('scripthub.hashes.json could not be read: {0}' -f $_.Exception.Message)
        }
        return $result
    }
    return $result
}

function Get-ScriptHubIntegrity {
    # Status of one file against the hash file: Verified, Mismatch, NotListed or NoHashFile.
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [AllowNull()]$HashInfo,
        [Parameter(Mandatory = $true)][string]$FullPath
    )

    $result = [pscustomobject]@{ Status = 'NoHashFile'; RelativePath = ''; Expected = ''; Actual = '' }
    if ($null -eq $HashInfo -or -not $HashInfo.Found) { return $result }
    if ($HashInfo.Error) { $result.Status = 'NotListed'; return $result }

    $full = [System.IO.Path]::GetFullPath($FullPath)
    $base = $HashInfo.BaseDirectory + '\'
    if (-not $full.StartsWith($base, [System.StringComparison]::OrdinalIgnoreCase)) { $result.Status = 'NotListed'; return $result }
    $relative = $full.Substring($base.Length).Replace('\', '/')
    $result.RelativePath = $relative
    if (-not $HashInfo.Files.ContainsKey($relative)) { $result.Status = 'NotListed'; return $result }

    $result.Expected = $HashInfo.Files[$relative]
    $result.Actual = Get-ScriptHubContentHash -Path $full
    $result.Status = $(if ($result.Actual -eq $result.Expected) { 'Verified' } else { 'Mismatch' })
    return $result
}

function Test-ScriptHubTagRef {
    # True when Ref names a tag in owner/repo (asked of the GitHub API). False on any doubt.
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory = $true)][string]$Owner, [Parameter(Mandatory = $true)][string]$Repo, [Parameter(Mandatory = $true)][string]$Ref, [AllowNull()][AllowEmptyString()][string]$Token)

    try {
        $null = Save-ScriptHubDownload -Uri ('https://api.github.com/repos/{0}/{1}/git/ref/tags/{2}' -f $Owner, $Repo, $Ref) -Token $Token -Accept 'application/vnd.github+json' -TimeoutSec 15
        return $true
    }
    catch { return $false }
}

function Get-ScriptHubSource {
    # Resolves where the scripts come from. GitHub: downloads (or uses the offline cache). Local: the folder.
    # Throws when there is nothing to show (download failed with no cache, folder missing, -Path not found).
    [CmdletBinding(DefaultParameterSetName = 'Local')]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true, ParameterSetName = 'GitHub')][string]$Owner,
        [Parameter(Mandatory = $true, ParameterSetName = 'GitHub')][string]$Repo,
        [Parameter(ParameterSetName = 'GitHub')][AllowEmptyString()][string]$Ref,
        [Parameter(ParameterSetName = 'GitHub')][AllowNull()][AllowEmptyString()][string]$Token,
        [Parameter(Mandatory = $true, ParameterSetName = 'Local')][string]$LocalPath,
        [AllowEmptyString()][string]$Path,
        [string[]]$Include,
        [AllowNull()][hashtable]$Progress,
        [string]$CacheRoot
    )

    $source = [pscustomobject]@{
        Kind         = $PSCmdlet.ParameterSetName
        Owner        = ''
        Repo         = ''
        Ref          = ''
        Sha          = ''
        ShortSha     = ''
        RepoRoot     = ''
        Root         = ''
        SubPath      = ''
        Label        = ''
        Include      = [string[]]$script:DefaultInclude
        Exclude      = [string[]]@()
        Manifest     = $null
        Hashes       = $null
        FromCache    = $false
        Offline      = $false
        DownloadedAt = $null
        Error        = ''
        ErrorKind    = ''
        IsPinned     = $true
        Skipped      = [string[]]@()
        Warnings     = [string[]]@()
    }

    if ($source.Kind -eq 'GitHub') {
        $archive = Get-ScriptHubRepoArchive -Owner $Owner -Repo $Repo -Ref $Ref -Token $Token -Progress $Progress -CacheRoot $CacheRoot
        $source.Owner = $Owner
        $source.Repo = $Repo
        $source.Ref = $archive.Ref
        $source.Sha = $archive.Sha
        if ($archive.Sha) { $source.ShortSha = $archive.Sha.Substring(0, 7).ToLowerInvariant() }
        $source.RepoRoot = $archive.Root
        $source.FromCache = $archive.FromCache
        $source.Offline = $archive.Offline
        $source.DownloadedAt = $archive.DownloadedAt
        $source.Error = $archive.Error
        $source.ErrorKind = $archive.ErrorKind
        $source.Skipped = [string[]]@($archive.Skipped)
        $source.Label = '{0}/{1}' -f $Owner, $Repo
    }
    else {
        if (-not [System.IO.Directory]::Exists($LocalPath)) { throw (New-Object System.IO.DirectoryNotFoundException -ArgumentList "Folder not found: $LocalPath") }
        $source.RepoRoot = [System.IO.Path]::GetFullPath($LocalPath).TrimEnd('\')
        if ($source.RepoRoot.Length -eq 2) { $source.RepoRoot += '\' }
        $source.Label = $source.RepoRoot
    }

    $manifest = Read-ScriptHubManifest -Root $source.RepoRoot
    $source.Manifest = $manifest
    $warnings = New-Object System.Collections.Generic.List[string]
    foreach ($warning in $manifest.Warnings) { $warnings.Add($warning) }

    # Sub folder: -Path wins over scripthub.json "path".
    $sub = $Path
    if (-not $sub) { $sub = $manifest.Path }
    if ($sub) {
        if (-not (Test-ScriptHubRelativePath -Path $sub)) { throw (New-Object System.ArgumentException -ArgumentList "-Path must be a folder inside the repo: $sub") }
        $sub = $sub.Trim().Trim('/', '\')
    }
    $source.SubPath = $sub
    $root = $source.RepoRoot
    if ($sub) { $root = Join-Path -Path $source.RepoRoot -ChildPath $sub.Replace('/', '\') }
    if (-not [System.IO.Directory]::Exists($root)) {
        $where = $source.Label
        if ($source.Kind -eq 'GitHub') { $where = '{0} @ {1}' -f $source.Label, $source.Ref }
        throw (New-Object System.IO.DirectoryNotFoundException -ArgumentList ("Folder '{0}' not found in {1}." -f $sub, $where))
    }
    $source.Root = $root

    if ($Include -and @($Include).Count -gt 0) { $source.Include = [string[]]$Include }
    elseif ($manifest.Include.Count -gt 0) { $source.Include = $manifest.Include }
    $source.Exclude = $manifest.Exclude

    if ($source.Kind -eq 'GitHub') {
        $source.IsPinned = ($source.Ref -match '^[0-9a-fA-F]{40}$')
        if (-not $source.IsPinned -and $manifest.RequirePinnedRef -and -not $source.Offline) {
            $source.IsPinned = Test-ScriptHubTagRef -Owner $Owner -Repo $Repo -Ref $source.Ref -Token $Token
        }
        if (-not $source.IsPinned -and $manifest.RequirePinnedRef) {
            $warnings.Add(("This repo only allows running scripts from a tag or commit, and '{0}' is a branch. You can browse, but Run is disabled. Start ScriptHub with -Ref <tag or SHA>." -f $source.Ref))
        }
    }

    $hashes = Read-ScriptHubHashFile -Root $source.RepoRoot -ContentRoot $source.Root
    if ($hashes.Error) { $warnings.Add($hashes.Error) }
    $source.Hashes = $hashes
    $source.Warnings = $warnings.ToArray()
    return $source
}

function Get-ScriptHubRunBlock {
    # Why Run is not allowed for a file at all (repo policy), or '' when it is. A hash mismatch is not a block:
    # it needs an explicit "Run anyway" in the confirmation instead.
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory = $true)][pscustomobject]$Source, [AllowNull()][pscustomobject]$Integrity, [switch]$Edited)

    $manifest = $Source.Manifest
    if ($null -eq $manifest) { return '' }
    if ($manifest.RequirePinnedRef -and -not $Source.IsPinned) {
        return ('This repo only allows running scripts from a tag or commit. Start ScriptHub with -Ref <tag or SHA> (now: {0}).' -f $Source.Ref)
    }
    if ($manifest.RequireHashes -and $Edited) {
        return 'This repo only allows running scripts listed in scripthub.hashes.json, so an edited copy cannot be run. Revert (Ctrl+E) to run the original.'
    }
    if ($manifest.RequireHashes -and ($null -eq $Integrity -or $Integrity.Status -eq 'NotListed' -or $Integrity.Status -eq 'NoHashFile')) {
        return 'This repo only allows running scripts listed in scripthub.hashes.json, and this one is not.'
    }
    return ''
}

function Get-ScriptHubIntegrityMismatch {
    # Relative paths (from the content root) of files that don't match scripthub.hashes.json (headless check).
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory = $true)][pscustomobject]$Source, [Parameter(Mandatory = $true)][pscustomobject]$Tree)

    if ($null -eq $Source.Hashes -or -not $Source.Hashes.Found -or $Source.Hashes.Error) { return }
    foreach ($node in @(Get-ScriptTreeNode -Tree $Tree -FilesOnly)) {
        $integrity = Get-ScriptHubIntegrity -HashInfo $Source.Hashes -FullPath $node.FullPath
        if ($integrity.Status -eq 'Mismatch') { $node.RelativePath }
    }
}

function ConvertTo-ScriptHubSourceErrorRecord {
    # Source failures -> an ErrorRecord with a stable ErrorId for scripts and tests.
    [CmdletBinding()]
    [OutputType([System.Management.Automation.ErrorRecord])]
    param([Parameter(Mandatory = $true)][System.Exception]$Exception, [AllowEmptyString()][string]$Target)

    $inner = $Exception
    while ($inner -is [System.Management.Automation.MethodInvocationException] -or ($inner -is [System.Management.Automation.RuntimeException] -and $inner.InnerException -and $inner.GetType() -eq [System.Management.Automation.RuntimeException])) {
        $inner = $inner.InnerException
    }
    if ($inner -is [System.IO.DirectoryNotFoundException]) { return (New-ScriptHubErrorRecord -Exception $inner -Id 'FolderNotFound' -Target $Target) }
    if ($inner -is [System.ArgumentException]) { return (New-ScriptHubErrorRecord -Exception $inner -Id 'InvalidArgument' -Target $Target) }
    $kind = Get-ScriptHubErrorKind -ErrorRecord $inner
    $map = @{
        NotFound  = @('ScriptHub.RepoNotFound', [System.Management.Automation.ErrorCategory]::ObjectNotFound)
        Auth      = @('ScriptHub.AccessDenied', [System.Management.Automation.ErrorCategory]::PermissionDenied)
        RateLimit = @('ScriptHub.RateLimited', [System.Management.Automation.ErrorCategory]::LimitsExceeded)
        Network   = @('ScriptHub.Offline', [System.Management.Automation.ErrorCategory]::ConnectionError)
        Server    = @('ScriptHub.GitHubError', [System.Management.Automation.ErrorCategory]::ConnectionError)
    }
    $id = 'ScriptHub.DownloadFailed'
    $category = [System.Management.Automation.ErrorCategory]::NotSpecified
    if ($map.ContainsKey($kind)) { $id = $map[$kind][0]; $category = $map[$kind][1] }
    return (New-Object System.Management.Automation.ErrorRecord -ArgumentList $inner, $id, $category, $Target)
}

function New-ScriptHubErrorRecord {
    # -Id FolderNotFound wraps a DirectoryNotFoundException (ObjectNotFound); any other Id an ArgumentException.
    # Pass -Exception to wrap an existing one, or -Message to create it.
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Builds an in-memory object only.')]
    [OutputType([System.Management.Automation.ErrorRecord])]
    param(
        [Parameter(Mandatory = $true)][string]$Id,
        [string]$Message,
        [System.Exception]$Exception,
        [AllowEmptyString()][string]$Target
    )

    $category = [System.Management.Automation.ErrorCategory]::InvalidArgument
    if ($Id -eq 'FolderNotFound') {
        $category = [System.Management.Automation.ErrorCategory]::ObjectNotFound
        if (-not $Exception) { $Exception = New-Object System.IO.DirectoryNotFoundException -ArgumentList $Message }
    }
    elseif (-not $Exception) { $Exception = New-Object System.ArgumentException -ArgumentList $Message }
    return (New-Object System.Management.Automation.ErrorRecord -ArgumentList $Exception, ('ScriptHub.' + $Id), $category, $Target)
}