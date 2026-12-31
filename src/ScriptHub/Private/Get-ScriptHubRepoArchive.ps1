# GitHub download: the repo zip is fetched (GitHub hosts only), extracted safely and cached under
# %LOCALAPPDATA%\ScriptHub\cache\<owner>-<repo>\<ref>. The cached copy is used when GitHub can't be reached.
# WPF-free: runs on a background runspace for the window, and directly for -Headless.

$script:GitHubHosts = @('github.com', 'codeload.github.com', 'api.github.com')
$script:CacheKeepRefs = 3

function Assert-ScriptHubRepoName {
    # Owner/repo/ref go into URLs and folder names: allow GitHub's characters only.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Owner,
        [Parameter(Mandatory = $true)][string]$Repo,
        [AllowEmptyString()][string]$Ref
    )

    if ($Owner -notmatch '^[A-Za-z0-9](?:[A-Za-z0-9-]{0,38})$') { throw "'$Owner' is not a valid GitHub user or organization name." }
    if ($Repo -notmatch '^[A-Za-z0-9._-]{1,100}$' -or $Repo -eq '.' -or $Repo -eq '..') { throw "'$Repo' is not a valid GitHub repository name." }
    if ($Ref) {
        if ($Ref -notmatch '^[A-Za-z0-9._/-]{1,200}$' -or $Ref.Contains('..') -or $Ref.StartsWith('/') -or $Ref.EndsWith('/')) {
            throw "'$Ref' is not a valid branch, tag or commit."
        }
    }
}

function Enable-ScriptHubTlsProtocol {
    # Windows PowerShell 5.1 may default to TLS 1.0; GitHub needs 1.2. Adds (never removes) protocols.
    [CmdletBinding()]
    param()

    try {
        $protocols = [System.Net.ServicePointManager]::SecurityProtocol
        $protocols = $protocols -bor [System.Net.SecurityProtocolType]::Tls12
        $names = [Enum]::GetNames([System.Net.SecurityProtocolType])
        if ($names -contains 'Tls13') { $protocols = $protocols -bor [System.Net.SecurityProtocolType]'Tls13' }
        [System.Net.ServicePointManager]::SecurityProtocol = $protocols
    }
    catch { Write-Verbose "Could not adjust TLS settings: $($_.Exception.Message)" }
}

function Get-ScriptHubUserAgent {
    [CmdletBinding()]
    [OutputType([string])]
    param()

    return ('ScriptHub/{0}' -f $script:ModuleVersionText)
}

function Save-ScriptHubDownload {
    # GET Uri. With -OutFile streams to a file and returns the file path; otherwise returns the body as UTF-8 text.
    # Every response (after redirects) must come from AllowedHost (default: GitHub). Errors are rethrown with a readable message
    # and Data['Kind'] = 'NotFound' | 'Auth' | 'RateLimit' | 'Network' | 'Server' | 'Other'.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Uri,
        [string]$OutFile,
        [AllowNull()][AllowEmptyString()][string]$Token,
        [string]$Accept = '*/*',
        [int]$TimeoutSec = 60,
        [string[]]$AllowedHost = $script:GitHubHosts,
        [AllowNull()][hashtable]$Progress
    )

    Enable-ScriptHubTlsProtocol
    $request = [System.Net.WebRequest]::Create($Uri)
    $request.Method = 'GET'
    $request.Timeout = $TimeoutSec * 1000
    if ($request -is [System.Net.HttpWebRequest]) {
        $request.UserAgent = Get-ScriptHubUserAgent
        $request.Accept = $Accept
        $request.ReadWriteTimeout = $TimeoutSec * 1000
        $request.AllowAutoRedirect = $true
        $request.AutomaticDecompression = [System.Net.DecompressionMethods]::GZip -bor [System.Net.DecompressionMethods]::Deflate
        if ($Token) { $request.Headers['Authorization'] = 'Bearer ' + $Token }
        if ($request.Proxy) { $request.Proxy.Credentials = [System.Net.CredentialCache]::DefaultCredentials }
    }

    $response = $null
    try {
        try {
            $response = $request.GetResponse()
        }
        catch [System.Net.WebException] {
            throw (ConvertTo-ScriptHubDownloadError -Exception $_.Exception)
        }

        $finalUri = $response.ResponseUri
        if ($finalUri.Scheme -eq 'https' -or $finalUri.Scheme -eq 'http') {
            if ($finalUri.Scheme -ne 'https' -or $AllowedHost -notcontains $finalUri.Host.ToLowerInvariant()) {
                $hostError = New-Object System.InvalidOperationException -ArgumentList ('Refusing a download that was redirected away from GitHub (to {0}).' -f $finalUri.Host)
                $hostError.Data['Kind'] = 'Other'
                throw $hostError
            }
        }

        $total = [long]$response.ContentLength
        if ($Progress) { $Progress['Total'] = $total; $Progress['Bytes'] = [long]0 }
        $stream = $response.GetResponseStream()
        try {
            if ($OutFile) {
                $file = [System.IO.File]::Create($OutFile)
                try {
                    $buffer = New-Object byte[] 81920
                    $done = [long]0
                    while (($read = $stream.Read($buffer, 0, $buffer.Length)) -gt 0) {
                        $file.Write($buffer, 0, $read)
                        $done += $read
                        if ($Progress) { $Progress['Bytes'] = $done }
                    }
                }
                finally { $file.Dispose() }
                return $OutFile
            }
            $reader = New-Object System.IO.StreamReader -ArgumentList $stream, ([System.Text.Encoding]::UTF8)
            try { return $reader.ReadToEnd() } finally { $reader.Dispose() }
        }
        finally { $stream.Dispose() }
    }
    finally {
        if ($response) { $response.Dispose() }
    }
}

function ConvertTo-ScriptHubDownloadError {
    [CmdletBinding()]
    [OutputType([System.Exception])]
    param(
        [Parameter(Mandatory = $true)][System.Net.WebException]$Exception
    )

    $kind = 'Network'
    $message = $Exception.Message
    $response = $Exception.Response
    if ($response -is [System.Net.HttpWebResponse]) {
        $status = [int]$response.StatusCode
        $remaining = $response.Headers['X-RateLimit-Remaining']
        if ($status -eq 404) { $kind = 'NotFound'; $message = 'Not found (check the owner, repo and ref; a private repo needs -Token).' }
        elseif ($status -eq 401) { $kind = 'Auth'; $message = 'The token was rejected (401). Check -Token or GITHUB_TOKEN.' }
        elseif ($status -eq 403 -and $remaining -eq '0') { $kind = 'RateLimit'; $message = 'GitHub API rate limit reached. Try again later, or pass -Token.' }
        elseif ($status -eq 403) { $kind = 'Auth'; $message = 'Access denied (403). A private repo needs a token with read access.' }
        elseif ($status -eq 429) { $kind = 'RateLimit'; $message = 'GitHub is rate limiting requests (429). Try again later.' }
        elseif ($status -ge 500) { $kind = 'Server'; $message = ('GitHub returned an error ({0}). Try again later.' -f $status) }
        else { $kind = 'Other'; $message = ('Download failed (HTTP {0}).' -f $status) }
    }
    elseif ($Exception.Status -eq [System.Net.WebExceptionStatus]::NameResolutionFailure) {
        $message = 'No network connection (could not resolve github.com).'
    }
    elseif ($Exception.Status -eq [System.Net.WebExceptionStatus]::ConnectFailure -or $Exception.Status -eq [System.Net.WebExceptionStatus]::ProxyNameResolutionFailure) {
        $message = 'Could not connect to GitHub (offline, or blocked by a proxy or firewall).'
    }
    elseif ($Exception.Status -eq [System.Net.WebExceptionStatus]::TrustFailure -or $Exception.Status -eq [System.Net.WebExceptionStatus]::SecureChannelFailure) {
        $message = 'The secure connection to GitHub failed (TLS). A proxy that inspects HTTPS may be interfering.'
    }
    elseif ($Exception.Status -eq [System.Net.WebExceptionStatus]::Timeout) {
        $message = 'The connection to GitHub timed out.'
    }
    $result = New-Object System.Exception -ArgumentList $message, $Exception
    $result.Data['Kind'] = $kind
    return $result
}

function Get-ScriptHubErrorKind {
    [CmdletBinding()]
    [OutputType([string])]
    param($ErrorRecord)

    $exception = $ErrorRecord
    if ($ErrorRecord -is [System.Management.Automation.ErrorRecord]) { $exception = $ErrorRecord.Exception }
    while ($exception) {
        if ($exception.Data -and $exception.Data.Contains('Kind')) { return [string]$exception.Data['Kind'] }
        $exception = $exception.InnerException
    }
    return 'Other'
}

function Get-ScriptHubZipComment {
    # Reads the zip archive comment from the end-of-central-directory record (GitHub stores the commit SHA there).
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory = $true)][string]$Path)

    $stream = [System.IO.File]::OpenRead($Path)
    try {
        $length = [int][Math]::Min($stream.Length, 65557)
        if ($length -lt 22) { return '' }
        $buffer = New-Object byte[] $length
        $null = $stream.Seek(-$length, [System.IO.SeekOrigin]::End)
        $read = 0
        while ($read -lt $length) {
            $n = $stream.Read($buffer, $read, $length - $read)
            if ($n -le 0) { break }
            $read += $n
        }
        for ($i = $length - 22; $i -ge 0; $i--) {
            if ($buffer[$i] -eq 0x50 -and $buffer[$i + 1] -eq 0x4B -and $buffer[$i + 2] -eq 0x05 -and $buffer[$i + 3] -eq 0x06) {
                $commentLength = [int]$buffer[$i + 20] + 256 * [int]$buffer[$i + 21]
                if ($i + 22 + $commentLength -gt $length) { return '' }
                return [System.Text.Encoding]::ASCII.GetString($buffer, $i + 22, $commentLength)
            }
        }
        return ''
    }
    finally { $stream.Dispose() }
}

function Expand-ScriptHubArchive {
    # Extracts every entry under Destination. Rejects entries that would land outside it (zip-slip), and strips
    # the single top folder GitHub archives have ("repo-main/"). Returns @{ FileCount; Skipped (too long paths) }.
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)][string]$ZipPath,
        [Parameter(Mandatory = $true)][string]$Destination
    )

    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
    $root = [System.IO.Path]::GetFullPath($Destination).TrimEnd('\') + '\'
    $null = [System.IO.Directory]::CreateDirectory($root)
    $skipped = New-Object System.Collections.Generic.List[string]
    $count = 0

    $zip = [System.IO.Compression.ZipFile]::OpenRead($ZipPath)
    try {
        $entries = @($zip.Entries)
        # Common top folder?
        $prefix = $null
        foreach ($entry in $entries) {
            $name = $entry.FullName.Replace('\', '/')
            $slash = $name.IndexOf('/')
            if ($slash -le 0) { $prefix = $null; break }
            $first = $name.Substring(0, $slash + 1)
            if ($null -eq $prefix) { $prefix = $first }
            elseif ($prefix -ne $first) { $prefix = $null; break }
        }

        foreach ($entry in $entries) {
            $name = $entry.FullName.Replace('\', '/')
            if ($prefix) { $name = $name.Substring($prefix.Length) }
            if (-not $name) { continue }
            $segments = $name.Split('/')
            if ($name.StartsWith('/') -or $name.Contains(':') -or ($segments -contains '..')) {
                throw ('Unsafe path in archive: {0}' -f $entry.FullName)
            }
            $target = [System.IO.Path]::GetFullPath($root + $name.Replace('/', '\'))
            if (-not $target.StartsWith($root, [System.StringComparison]::OrdinalIgnoreCase)) {
                throw ('Unsafe path in archive: {0}' -f $entry.FullName)
            }
            try {
                if ($name.EndsWith('/')) {
                    $null = [System.IO.Directory]::CreateDirectory($target)
                    continue
                }
                $null = [System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($target))
                [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $target, $true)
                $count++
            }
            catch [System.IO.PathTooLongException] {
                $skipped.Add($name)
            }
        }
    }
    finally { $zip.Dispose() }

    return [pscustomobject]@{ FileCount = $count; Skipped = $skipped.ToArray() }
}

# ---------------------------------------------------------------- cache

function Get-ScriptHubCacheRoot {
    [CmdletBinding()]
    [OutputType([string])]
    param()

    $root = Join-Path -Path (Get-ScriptHubDataDirectory) -ChildPath 'cache'
    $null = [System.IO.Directory]::CreateDirectory($root)
    return $root
}

function Get-ScriptHubCacheName {
    # Folder-safe, short name: readable prefix + 6-char hash (keeps paths well under MAX_PATH on 5.1).
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory = $true)][string]$Text, [int]$MaxPrefix = 24)

    $safe = ($Text -replace '[^A-Za-z0-9._-]', '_').ToLowerInvariant()
    if ($safe.Length -gt $MaxPrefix) { $safe = $safe.Substring(0, $MaxPrefix) }
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { $hash = [System.BitConverter]::ToString($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($Text.ToLowerInvariant()))).Replace('-', '').Substring(0, 6).ToLowerInvariant() }
    finally { $sha.Dispose() }
    return ('{0}-{1}' -f $safe, $hash)
}

function Get-ScriptHubRepoCacheDirectory {
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory = $true)][string]$Owner, [Parameter(Mandatory = $true)][string]$Repo, [string]$CacheRoot)

    if (-not $CacheRoot) { $CacheRoot = Get-ScriptHubCacheRoot }
    return (Join-Path -Path $CacheRoot -ChildPath (Get-ScriptHubCacheName -Text ('{0}-{1}' -f $Owner, $Repo)))
}

function Get-ScriptHubCachedRepo {
    # Cached copy for owner/repo at Ref (or the newest cached ref when Ref is empty). $null when none.
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)][string]$Owner,
        [Parameter(Mandatory = $true)][string]$Repo,
        [AllowEmptyString()][string]$Ref,
        [string]$CacheRoot
    )

    $repoDir = Get-ScriptHubRepoCacheDirectory -Owner $Owner -Repo $Repo -CacheRoot $CacheRoot
    if (-not [System.IO.Directory]::Exists($repoDir)) { return $null }
    $best = $null
    foreach ($dir in [System.IO.Directory]::GetDirectories($repoDir)) {
        $info = Read-ScriptHubCacheInfo -Directory $dir
        if ($null -eq $info) { continue }
        if ($Ref -and $info.Ref -ne $Ref) { continue }
        if ($null -eq $best -or $info.DownloadedAt -gt $best.DownloadedAt) { $best = $info }
    }
    return $best
}

function Read-ScriptHubCacheInfo {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param([Parameter(Mandatory = $true)][string]$Directory)

    $jsonPath = Join-Path -Path $Directory -ChildPath 'cache.json'
    $files = Join-Path -Path $Directory -ChildPath 'files'
    if (-not [System.IO.File]::Exists($jsonPath) -or -not [System.IO.Directory]::Exists($files)) { return $null }
    try {
        $data = ConvertFrom-Json -InputObject ([System.IO.File]::ReadAllText($jsonPath, [System.Text.Encoding]::UTF8))
        $downloaded = ConvertTo-ScriptHubUtcDate -Value $data.downloadedAt
        if ($null -eq $downloaded) { throw 'cache.json has no valid downloadedAt' }
        return [pscustomobject]@{
            Directory    = $Directory
            Root         = $files
            Owner        = [string]$data.owner
            Repo         = [string]$data.repo
            Ref          = [string]$data.ref
            Sha          = [string]$data.sha
            DownloadedAt = $downloaded
        }
    }
    catch {
        Write-Verbose "Ignoring a damaged cache entry in ${Directory}: $($_.Exception.Message)"
        return $null
    }
}

function Save-ScriptHubCacheEntry {
    # Moves a finished extraction (Staging, with a files\ folder) into place for owner/repo/ref, replacing the
    # previous copy when possible, writes cache.json and prunes old refs. Returns the cache info.
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)][string]$Staging,
        [Parameter(Mandatory = $true)][string]$Owner,
        [Parameter(Mandatory = $true)][string]$Repo,
        [Parameter(Mandatory = $true)][string]$Ref,
        [AllowEmptyString()][string]$Sha,
        [string]$CacheRoot
    )

    $info = [ordered]@{
        owner            = $Owner
        repo             = $Repo
        ref              = $Ref
        sha              = $Sha
        downloadedAt     = [datetime]::UtcNow.ToString('o', [System.Globalization.CultureInfo]::InvariantCulture)
        scriptHubVersion = $script:ModuleVersionText
    }
    $utf8 = New-Object System.Text.UTF8Encoding -ArgumentList $false
    [System.IO.File]::WriteAllText((Join-Path -Path $Staging -ChildPath 'cache.json'), (ConvertTo-Json -InputObject $info -Depth 5), $utf8)

    $repoDir = Get-ScriptHubRepoCacheDirectory -Owner $Owner -Repo $Repo -CacheRoot $CacheRoot
    $target = Join-Path -Path $repoDir -ChildPath (Get-ScriptHubCacheName -Text $Ref -MaxPrefix 20)
    $final = $Staging
    try {
        if ([System.IO.Directory]::Exists($target)) { [System.IO.Directory]::Delete($target, $true) }
        [System.IO.Directory]::Move($Staging, $target)
        $final = $target
    }
    catch {
        # The old copy is in use (a script is still running from it): keep the new one in its staging folder.
        Write-Verbose "Keeping the new copy in ${Staging}: $($_.Exception.Message)"
    }

    Remove-ScriptHubOldCacheEntry -Owner $Owner -Repo $Repo -CacheRoot $CacheRoot -Keep $final
    return (Read-ScriptHubCacheInfo -Directory $final)
}

function Remove-ScriptHubOldCacheEntry {
    # Keeps the newest $script:CacheKeepRefs refs per repo; removes the rest and stale staging folders.
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [Parameter(Mandatory = $true)][string]$Owner,
        [Parameter(Mandatory = $true)][string]$Repo,
        [string]$CacheRoot,
        [string]$Keep
    )

    $repoDir = Get-ScriptHubRepoCacheDirectory -Owner $Owner -Repo $Repo -CacheRoot $CacheRoot
    if (-not [System.IO.Directory]::Exists($repoDir)) { return }
    $byRef = @{}
    foreach ($dir in [System.IO.Directory]::GetDirectories($repoDir)) {
        $info = Read-ScriptHubCacheInfo -Directory $dir
        if ($null -eq $info) {
            # Unfinished/damaged (e.g. an interrupted download): remove once it is an hour old.
            if ([System.IO.Directory]::GetCreationTimeUtc($dir) -lt [datetime]::UtcNow.AddHours(-1) -and $dir -ne $Keep) {
                if ($PSCmdlet.ShouldProcess($dir, 'Remove unfinished cache folder')) {
                    try { [System.IO.Directory]::Delete($dir, $true) } catch { Write-Verbose "Could not remove ${dir}: $($_.Exception.Message)" }
                }
            }
            continue
        }
        # Several folders for one ref (a copy kept in staging): only the newest counts.
        if ($byRef.ContainsKey($info.Ref)) {
            $other = $byRef[$info.Ref]
            $older = $(if ($info.DownloadedAt -gt $other.DownloadedAt) { $other } else { $info })
            $byRef[$info.Ref] = $(if ([object]::ReferenceEquals($older, $info)) { $other } else { $info })
            if ($older.Directory -ne $Keep -and $PSCmdlet.ShouldProcess($older.Directory, 'Remove older cached copy')) {
                try { [System.IO.Directory]::Delete($older.Directory, $true) } catch { Write-Verbose "Could not remove $($older.Directory): $($_.Exception.Message)" }
            }
            continue
        }
        $byRef[$info.Ref] = $info
    }
    $sorted = @($byRef.Values | Sort-Object -Property DownloadedAt -Descending)
    for ($i = $script:CacheKeepRefs; $i -lt $sorted.Count; $i++) {
        $dir = $sorted[$i].Directory
        if ($dir -eq $Keep) { continue }
        if ($PSCmdlet.ShouldProcess($dir, 'Remove old cached ref')) {
            try { [System.IO.Directory]::Delete($dir, $true) } catch { Write-Verbose "Could not remove ${dir}: $($_.Exception.Message)" }
        }
    }
}

function Remove-ScriptHubCachedCopy {
    # "Clear downloaded copies": removes every cached ref of every repo except the one holding -Keep (the copy
    # on screen). Returns @{ Count; Bytes }.
    [CmdletBinding(SupportsShouldProcess = $true)]
    [OutputType([pscustomobject])]
    param([string]$CacheRoot, [AllowEmptyString()][string]$Keep)

    if (-not $CacheRoot) { $CacheRoot = Get-ScriptHubCacheRoot }
    $result = [pscustomobject]@{ Count = 0; Bytes = [long]0 }
    if (-not [System.IO.Directory]::Exists($CacheRoot)) { return $result }
    $keepPath = ''
    if ($Keep) { $keepPath = [System.IO.Path]::GetFullPath($Keep).TrimEnd('\') + '\' }
    foreach ($repoDir in [System.IO.Directory]::GetDirectories($CacheRoot)) {
        foreach ($copy in [System.IO.Directory]::GetDirectories($repoDir)) {
            if ($keepPath -and $keepPath.StartsWith($copy.TrimEnd('\') + '\', [System.StringComparison]::OrdinalIgnoreCase)) { continue }
            $bytes = [long]0
            try { foreach ($file in (New-Object System.IO.DirectoryInfo -ArgumentList $copy).GetFiles('*', [System.IO.SearchOption]::AllDirectories)) { $bytes += $file.Length } }
            catch { Write-Verbose "Could not measure ${copy}: $($_.Exception.Message)" }
            if (-not $PSCmdlet.ShouldProcess($copy, 'Remove cached copy')) { continue }
            try {
                [System.IO.Directory]::Delete($copy, $true)
                $result.Count++
                $result.Bytes += $bytes
            }
            catch { Write-Verbose "Could not remove ${copy} (a script may still be running from it): $($_.Exception.Message)" }
        }
        if (@([System.IO.Directory]::GetFileSystemEntries($repoDir)).Count -eq 0) {
            try { [System.IO.Directory]::Delete($repoDir) } catch { Write-Verbose "Could not remove ${repoDir}: $($_.Exception.Message)" }
        }
    }
    return $result
}

function Clear-ScriptHubCacheOnExit {
    # Start-ScriptHub -ClearCacheOnExit: removes every cached ref of the repo and the temporary run folders (edited
    # copies, parameter values), unless a script may still use them.
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Owner, [Parameter(Mandatory = $true)][string]$Repo)

    if (Test-ScriptHubRunActive) {
        Write-Warning ('The downloaded copy of {0}/{1} was kept: a script window started from ScriptHub is still open. Close it, then run: Clear-ScriptHubCache' -f $Owner, $Repo)
        return
    }
    Clear-ScriptHubCache -Owner $Owner -Repo $Repo -Confirm:$false
    Clear-ScriptHubRunFolder -RunRoot (Get-ScriptHubRunRoot)
}

# ---------------------------------------------------------------- orchestration

function Resolve-ScriptHubDefaultBranch {
    # GET /repos/{owner}/{repo} -> default_branch. $null when the API can't be reached (the caller tries main/master).
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory = $true)][string]$Owner, [Parameter(Mandatory = $true)][string]$Repo, [AllowNull()][AllowEmptyString()][string]$Token)

    try {
        $json = Save-ScriptHubDownload -Uri ('https://api.github.com/repos/{0}/{1}' -f $Owner, $Repo) -Token $Token -Accept 'application/vnd.github+json' -TimeoutSec 15
        $data = ConvertFrom-Json -InputObject $json
        if ($data.default_branch) { return [string]$data.default_branch }
    }
    catch {
        if (@('NotFound', 'Auth') -contains (Get-ScriptHubErrorKind -ErrorRecord $_)) { throw }
        Write-Verbose "Could not ask GitHub for the default branch: $($_.Exception.Message)"
    }
    return $null
}

function Get-ScriptHubArchiveUri {
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory = $true)][string]$Owner, [Parameter(Mandatory = $true)][string]$Repo, [Parameter(Mandatory = $true)][string]$Ref, [AllowNull()][AllowEmptyString()][string]$Token)

    if ($Token) { return ('https://api.github.com/repos/{0}/{1}/zipball/{2}' -f $Owner, $Repo, $Ref) }
    return ('https://github.com/{0}/{1}/archive/{2}.zip' -f $Owner, $Repo, $Ref)
}

function Get-ScriptHubRepoArchive {
    # Returns @{ Root; Owner; Repo; Ref; Sha; DownloadedAt; FromCache; Offline; Error; Skipped }.
    # Throws only when the download failed and there is no cached copy to fall back to.
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)][string]$Owner,
        [Parameter(Mandatory = $true)][string]$Repo,
        [AllowEmptyString()][string]$Ref,
        [AllowNull()][AllowEmptyString()][string]$Token,
        [AllowNull()][hashtable]$Progress,
        [string]$CacheRoot
    )

    Assert-ScriptHubRepoName -Owner $Owner -Repo $Repo -Ref $Ref
    if (-not $CacheRoot) { $CacheRoot = Get-ScriptHubCacheRoot }
    $repoDir = Get-ScriptHubRepoCacheDirectory -Owner $Owner -Repo $Repo -CacheRoot $CacheRoot
    $null = [System.IO.Directory]::CreateDirectory($repoDir)
    $zipPath = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath ('scripthub-{0}.zip' -f [guid]::NewGuid().ToString('N'))
    $staging = Join-Path -Path $repoDir -ChildPath ('new-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    $resolvedRef = $Ref

    try {
        if ($Progress) { $Progress['Stage'] = 'Connecting' }
        $candidates = @()
        if ($Ref) { $candidates = @($Ref) }
        else {
            $default = Resolve-ScriptHubDefaultBranch -Owner $Owner -Repo $Repo -Token $Token
            if ($default) { $candidates = @($default) } else { $candidates = @('main', 'master') }
        }

        $downloaded = $false
        $lastError = $null
        foreach ($candidate in $candidates) {
            try {
                if ($Progress) { $Progress['Stage'] = 'Downloading'; $Progress['Ref'] = $candidate }
                $null = Save-ScriptHubDownload -Uri (Get-ScriptHubArchiveUri -Owner $Owner -Repo $Repo -Ref $candidate -Token $Token) -OutFile $zipPath -Token $Token -TimeoutSec 120 -Progress $Progress
                $resolvedRef = $candidate
                $downloaded = $true
                break
            }
            catch {
                $lastError = $_
                if ((Get-ScriptHubErrorKind -ErrorRecord $_) -ne 'NotFound') { break }
            }
        }
        if (-not $downloaded) { throw $lastError }

        if ($Progress) { $Progress['Stage'] = 'Extracting' }
        $sha = (Get-ScriptHubZipComment -Path $zipPath).Trim()
        if ($sha -notmatch '^[0-9a-fA-F]{40}$') { $sha = '' }
        $expanded = Expand-ScriptHubArchive -ZipPath $zipPath -Destination (Join-Path -Path $staging -ChildPath 'files')
        $cached = Save-ScriptHubCacheEntry -Staging $staging -Owner $Owner -Repo $Repo -Ref $resolvedRef -Sha $sha -CacheRoot $CacheRoot

        return [pscustomobject]@{
            Root         = $cached.Root
            Owner        = $Owner
            Repo         = $Repo
            Ref          = $resolvedRef
            Sha          = $sha
            DownloadedAt = $cached.DownloadedAt
            FromCache    = $false
            Offline      = $false
            Error        = ''
            ErrorKind    = ''
            Skipped      = $expanded.Skipped
        }
    }
    catch {
        $message = $_.Exception.Message
        $kind = Get-ScriptHubErrorKind -ErrorRecord $_
        if ([System.IO.Directory]::Exists($staging)) {
            try { [System.IO.Directory]::Delete($staging, $true) } catch { Write-Verbose "Could not remove ${staging}: $($_.Exception.Message)" }
        }
        # Don't leave an empty folder behind for a repo that was never downloaded (typo, no access).
        try {
            if ([System.IO.Directory]::Exists($repoDir) -and @([System.IO.Directory]::GetFileSystemEntries($repoDir)).Count -eq 0) { [System.IO.Directory]::Delete($repoDir) }
        }
        catch { Write-Verbose "Could not remove ${repoDir}: $($_.Exception.Message)" }
        $cachedCopy = Get-ScriptHubCachedRepo -Owner $Owner -Repo $Repo -Ref $Ref -CacheRoot $CacheRoot
        if ($cachedCopy) {
            return [pscustomobject]@{
                Root         = $cachedCopy.Root
                Owner        = $Owner
                Repo         = $Repo
                Ref          = $cachedCopy.Ref
                Sha          = $cachedCopy.Sha
                DownloadedAt = $cachedCopy.DownloadedAt
                FromCache    = $true
                Offline      = $true
                Error        = $message
                ErrorKind    = $kind
                Skipped      = [string[]]@()
            }
        }
        $failure = New-Object System.Exception -ArgumentList ('Could not download {0}/{1}: {2}' -f $Owner, $Repo, $message), $_.Exception
        $failure.Data['Kind'] = $kind
        throw $failure
    }
    finally {
        if ([System.IO.File]::Exists($zipPath)) { try { [System.IO.File]::Delete($zipPath) } catch { Write-Verbose 'Could not remove the downloaded zip.' } }
    }
}
