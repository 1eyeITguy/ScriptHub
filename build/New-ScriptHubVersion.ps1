<#
.SYNOPSIS
    Computes the next date-based version (YY.M.D.N, UTC), updates the module manifest and moves the
    CHANGELOG [Unreleased] notes under the new version heading (SPEC 17.1).

.DESCRIPTION
    N is one more than the highest existing git tag vYY.M.D.* for today's UTC date (starting at 1).
    Nobody types a version by hand: run this, review the diff, commit, then tag v<version>.

.EXAMPLE
    ./build/New-ScriptHubVersion.ps1 -WhatIf
    ./build/New-ScriptHubVersion.ps1
#>
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '', Justification = 'Console build tool.')]
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    # Override the date (UTC) - for testing.
    [datetime]$Date = [datetime]::UtcNow
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$manifestPath = Join-Path $repoRoot 'src\ScriptHub\ScriptHub.psd1'
$changelogPath = Join-Path $repoRoot 'CHANGELOG.md'
$repoUrl = 'https://github.com/1eyeITguy/ScriptHub'

$prefix = '{0:yy}.{1}.{2}' -f $Date, $Date.Month, $Date.Day
$existing = @(& git -C $repoRoot tag --list "v$prefix.*" 2>$null)
$next = 1
foreach ($tag in $existing) {
    $m = [regex]::Match($tag, '^v\d+\.\d+\.\d+\.(\d+)$')
    if ($m.Success -and [int]$m.Groups[1].Value -ge $next) { $next = [int]$m.Groups[1].Value + 1 }
}
$version = '{0}.{1}' -f $prefix, $next

$utf8NoBom = New-Object System.Text.UTF8Encoding -ArgumentList $false

# Manifest
$manifestText = [System.IO.File]::ReadAllText($manifestPath, [System.Text.Encoding]::UTF8)
$manifestPattern = "(?m)^(\s*ModuleVersion\s*=\s*)'[^']*'"
if (-not [regex]::IsMatch($manifestText, $manifestPattern)) { throw 'ModuleVersion not found in the manifest.' }
$newManifest = [regex]::Replace($manifestText, $manifestPattern, ('${1}' + "'$version'"))

# CHANGELOG
$changelog = [System.IO.File]::ReadAllText($changelogPath, [System.Text.Encoding]::UTF8)
$unreleased = [regex]::Match($changelog, '(?ms)^## \[Unreleased\]\s*(.*?)(?=^## \[|^\[Unreleased\]:|\z)')
if (-not $unreleased.Success) { throw 'CHANGELOG.md has no ## [Unreleased] section.' }
if ([string]::IsNullOrWhiteSpace($unreleased.Groups[1].Value)) {
    Write-Warning 'The [Unreleased] section is empty; the release notes will be empty.'
}

$previous = [regex]::Match($changelog, '(?m)^## \[(\d+\.\d+\.\d+\.\d+)\]')
$heading = '## [Unreleased]' + "`n`n" + ('## [{0}] - {1:yyyy-MM-dd}' -f $version, $Date)
$newChangelog = [regex]::Replace($changelog, '(?m)^## \[Unreleased\]', $heading.Replace('$', '$$'), 1)

$unreleasedLink = '[Unreleased]: {0}/compare/v{1}...HEAD' -f $repoUrl, $version
$versionLink = if ($previous.Success) {
    '[{0}]: {1}/compare/v{2}...v{0}' -f $version, $repoUrl, $previous.Groups[1].Value
}
else {
    '[{0}]: {1}/releases/tag/v{0}' -f $version, $repoUrl
}
if ([regex]::IsMatch($newChangelog, '(?m)^\[Unreleased\]:.*$')) {
    $newChangelog = [regex]::Replace($newChangelog, '(?m)^\[Unreleased\]:.*$', ($unreleasedLink + "`n" + $versionLink).Replace('$', '$$'), 1)
}
else {
    $newChangelog = $newChangelog.TrimEnd() + "`n`n" + $unreleasedLink + "`n" + $versionLink + "`n"
}

if ($PSCmdlet.ShouldProcess("ScriptHub.psd1 and CHANGELOG.md", "Set version $version")) {
    [System.IO.File]::WriteAllText($manifestPath, $newManifest, $utf8NoBom)
    [System.IO.File]::WriteAllText($changelogPath, $newChangelog, $utf8NoBom)
    Write-Host "Version set to $version. Review, commit, then: git tag v$version"
}
$version
