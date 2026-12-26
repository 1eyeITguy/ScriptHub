# Update notice (SPEC 16.5). WPF-free. Never downloads or installs anything; failures are silent.

function Get-ScriptHubProjectRepo {
    # 'owner/repo' of ScriptHub itself, from the manifest's ProjectUri.
    [CmdletBinding()]
    [OutputType([string])]
    param()

    $uri = ''
    $module = Get-Module -Name 'ScriptHub' | Select-Object -First 1
    if ($module -and $module.PrivateData -is [hashtable] -and $module.PrivateData.ContainsKey('PSData')) {
        $psData = $module.PrivateData['PSData']
        if ($psData -is [hashtable] -and $psData.ContainsKey('ProjectUri')) { $uri = [string]$psData['ProjectUri'] }
    }
    if ($uri -match '^https://github\.com/(?<repo>[A-Za-z0-9-]+/[A-Za-z0-9._-]+?)/?$') { return $Matches['repo'] }
    return '1eyeITguy/ScriptHub'
}

function ConvertTo-ScriptHubReleaseVersion {
    # 'v26.12.24.2' -> [version]; $null when the tag isn't a version.
    [CmdletBinding()]
    param([AllowNull()][AllowEmptyString()][string]$Tag)

    if (-not $Tag) { return $null }
    $text = $Tag.Trim()
    if ($text.StartsWith('v') -or $text.StartsWith('V')) { $text = $text.Substring(1) }
    $version = $null
    if ([version]::TryParse($text, [ref]$version)) { return $version }
    return $null
}

function Select-ScriptHubLatestRelease {
    # Newest non-draft release with a version tag. Pre-releases only when AllowPrerelease (Alpha/Beta users).
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param([AllowNull()][object[]]$Releases, [switch]$AllowPrerelease)

    $best = $null
    foreach ($release in @($Releases)) {
        if ($null -eq $release) { continue }
        if ((Get-ScriptHubJsonValue -Object $release -Name 'draft') -eq $true) { continue }
        $prerelease = ((Get-ScriptHubJsonValue -Object $release -Name 'prerelease') -eq $true)
        if ($prerelease -and -not $AllowPrerelease) { continue }
        $version = ConvertTo-ScriptHubReleaseVersion -Tag ([string](Get-ScriptHubJsonValue -Object $release -Name 'tag_name'))
        if ($null -eq $version) { continue }
        if ($null -eq $best -or $version -gt $best.Version) {
            $best = [pscustomobject]@{
                Version      = $version
                Url          = [string](Get-ScriptHubJsonValue -Object $release -Name 'html_url')
                IsPrerelease = $prerelease
            }
        }
    }
    return $best
}

function Test-ScriptHubUpdateCheckDisabled {
    [CmdletBinding()]
    [OutputType([bool])]
    param([switch]$NoUpdateCheck)

    if ($NoUpdateCheck) { return $true }
    if ($env:SCRIPTHUB_NO_UPDATE_CHECK -and $env:SCRIPTHUB_NO_UPDATE_CHECK -ne '0') { return $true }
    return $false
}

function Get-ScriptHubInstallKind {
    # 'Gallery' when the module lives under a PSModulePath folder (installed with Install-Module), else 'Launcher'.
    [CmdletBinding()]
    [OutputType([string])]
    param()

    $base = $script:ModuleRoot
    foreach ($folder in @($env:PSModulePath -split ';')) {
        if (-not $folder) { continue }
        try { $full = [System.IO.Path]::GetFullPath($folder).TrimEnd('\') + '\' } catch { continue }
        if ($base.StartsWith($full, [System.StringComparison]::OrdinalIgnoreCase)) { return 'Gallery' }
    }
    return 'Launcher'
}

function Get-ScriptHubUpdateInfo {
    # Returns @{ Version; Url; IsPrerelease; Current; Hint } when a newer release should be offered, else $null.
    # Asks GitHub at most once per 24 hours (results are kept in Settings); never throws.
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Settings,
        [version]$CurrentVersion = $script:ModuleVersion,
        [string]$Maturity = $script:ModuleMaturity,
        [string]$InstallKind = '',
        [switch]$Force,
        [string]$ReleasesJson
    )

    try {
        if ($CurrentVersion -le [version]'0.0.0' -and -not $Force) { return $null }   # development build

        # PowerShell 7's ConvertFrom-Json turns the stored ISO string back into a DateTime; both are handled.
        $lastCheck = ConvertTo-ScriptHubUtcDate -Value $Settings['LastUpdateCheck']
        if ($null -eq $lastCheck) { $lastCheck = [datetime]::MinValue }
        $due = ($Force -or $ReleasesJson -or ([datetime]::UtcNow - $lastCheck).TotalHours -ge 24)

        if ($due) {
            $Settings['LastUpdateCheck'] = [datetime]::UtcNow.ToString('o', [System.Globalization.CultureInfo]::InvariantCulture)
            $json = $ReleasesJson
            if (-not $json) {
                $json = Save-ScriptHubDownload -Uri ('https://api.github.com/repos/{0}/releases?per_page=30' -f (Get-ScriptHubProjectRepo)) -Accept 'application/vnd.github+json' -TimeoutSec 3
            }
            $releases = @(ConvertFrom-Json -InputObject $json)
            if ($releases.Count -eq 1 -and $releases[0] -is [array]) { $releases = @($releases[0]) }
            $latest = Select-ScriptHubLatestRelease -Releases $releases -AllowPrerelease:($Maturity -ne 'Stable')
            if ($latest) {
                $Settings['LatestVersion'] = [string]$latest.Version
                $Settings['LatestVersionUrl'] = $latest.Url
                $Settings['LatestIsPrerelease'] = $latest.IsPrerelease
            }
            else {
                $Settings['LatestVersion'] = ''
                $Settings['LatestVersionUrl'] = ''
                $Settings['LatestIsPrerelease'] = $false
            }
        }

        $latestVersion = ConvertTo-ScriptHubReleaseVersion -Tag ([string]$Settings['LatestVersion'])
        if ($null -eq $latestVersion -or $latestVersion -le $CurrentVersion) { return $null }
        if ([string]$Settings['SkippedVersion'] -eq [string]$latestVersion) { return $null }
        if ($Settings['LatestIsPrerelease'] -eq $true -and $Maturity -eq 'Stable') { return $null }

        if (-not $InstallKind) { $InstallKind = Get-ScriptHubInstallKind }
        $hint = $(if ($InstallKind -eq 'Gallery') { 'Run Update-Module ScriptHub to update.' } else { ('Update $HubVer in your launcher to v{0}.' -f $latestVersion) })
        return [pscustomobject]@{
            Version      = $latestVersion
            Url          = [string]$Settings['LatestVersionUrl']
            IsPrerelease = ($Settings['LatestIsPrerelease'] -eq $true)
            Current      = $CurrentVersion
            Hint         = $hint
        }
    }
    catch {
        Write-Verbose "Update check failed (ignored): $($_.Exception.Message)"
        return $null
    }
}
