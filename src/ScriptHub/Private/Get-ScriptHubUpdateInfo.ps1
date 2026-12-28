# Update notice. WPF-free. Only tells the user about a newer release; never downloads or installs anything,
# and failures are silent.

function ConvertTo-ScriptHubReleaseVersion {
    # 'v1.0.0-beta1' -> @{ Text = '1.0.0-beta1'; Key = [version] }. Compare the Keys: alpha < beta < rc < stable
    # ([semver] doesn't exist in 5.1). $null for anything else, including the first alphas' date versions
    # (26.12.26.3), which would otherwise count as newer than 1.0.0.
    [CmdletBinding()]
    param([AllowNull()][AllowEmptyString()][string]$Tag)

    if ([string]$Tag -notmatch '^\s*v?(?<core>\d{1,5}\.\d{1,5}\.\d{1,5})(-(?<label>alpha|beta|rc)(?<number>\d{1,3}))?\s*$') { return $null }
    $text = $Matches['core']
    $rank = 9000
    if ($Matches['label']) {
        $text += '-' + $Matches['label'].ToLowerInvariant() + $Matches['number']
        $rank = @{ alpha = 1000; beta = 2000; rc = 3000 }[$Matches['label']] + [int]$Matches['number']
    }
    return [pscustomobject]@{ Text = $text; Key = [version]('{0}.{1}' -f $Matches['core'], $rank) }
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
        if ($null -eq $best -or $version.Key -gt $best.Key) {
            $best = [pscustomobject]@{
                Version      = $version.Text
                Key          = $version.Key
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

function Get-ScriptHubUpdateCommand {
    # The update command of the tool that installed this copy. Both tools leave PSGetModuleInfo.xml in the module
    # folder; the one from Install-PSResource names a PSResourceGet type.
    [CmdletBinding()]
    [OutputType([string])]
    param([string]$ModuleRoot = $script:ModuleRoot, [switch]$Prerelease)

    $text = ''
    try { $text = [System.IO.File]::ReadAllText((Join-Path $ModuleRoot 'PSGetModuleInfo.xml')) }
    catch { Write-Verbose "No install information: $($_.Exception.Message)" }
    if ($text.Contains('<T>Microsoft.PowerShell.PSResourceGet.')) {
        return 'Update-PSResource ScriptHub' + $(if ($Prerelease) { ' -Prerelease' } else { '' })
    }
    return 'Update-Module ScriptHub' + $(if ($Prerelease) { ' -AllowPrerelease' } else { '' })
}

function Get-ScriptHubUpdateInfo {
    # Returns @{ Version; Url; IsPrerelease; Current; Hint } when a newer release should be offered, else $null.
    # Asks GitHub at most once per 24 hours (results are kept in Settings); never throws.
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)][hashtable]$Settings,
        [string]$CurrentVersion = $script:ModuleVersionText,
        [string]$Maturity = $script:ModuleMaturity,
        [string]$InstallKind = '',
        [switch]$Force,
        [string]$ReleasesJson
    )

    try {
        if ($CurrentVersion -eq '0.0.0' -and -not $Force) { return $null }   # development build
        $current = ConvertTo-ScriptHubReleaseVersion -Tag $CurrentVersion
        $currentKey = $(if ($current) { $current.Key } else { [version]'0.0.0.0' })   # date version: older than any release

        $lastCheck = ConvertTo-ScriptHubUtcDate -Value $Settings['LastUpdateCheck']
        if ($null -eq $lastCheck) { $lastCheck = [datetime]::MinValue }
        $due = ($Force -or $ReleasesJson -or ([datetime]::UtcNow - $lastCheck).TotalHours -ge 24)

        if ($due) {
            $Settings['LastUpdateCheck'] = [datetime]::UtcNow.ToString('o', [System.Globalization.CultureInfo]::InvariantCulture)
            $json = $ReleasesJson
            if (-not $json) {
                $repo = $script:ModuleInfo.ProjectUri -replace '^https://github\.com/', ''
                $json = Save-ScriptHubDownload -Uri ('https://api.github.com/repos/{0}/releases?per_page=30' -f $repo) -Accept 'application/vnd.github+json' -TimeoutSec 3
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
        if ($null -eq $latestVersion -or $latestVersion.Key -le $currentKey) { return $null }
        if ([string]$Settings['SkippedVersion'] -eq $latestVersion.Text) { return $null }
        if ($Settings['LatestIsPrerelease'] -eq $true -and $Maturity -eq 'Stable') { return $null }

        if (-not $InstallKind) { $InstallKind = Get-ScriptHubInstallKind }
        $hint = 'Update $HubVer in your launcher to v{0}.' -f $latestVersion.Text
        if ($InstallKind -eq 'Gallery') {
            $hint = 'Run {0} to update.' -f (Get-ScriptHubUpdateCommand -Prerelease:($Settings['LatestIsPrerelease'] -eq $true))
        }
        return [pscustomobject]@{
            Version      = $latestVersion.Text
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
