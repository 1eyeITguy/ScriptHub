<#
.SYNOPSIS
    Sets the version for a release: updates the module manifest and moves the CHANGELOG [Unreleased] notes under
    the new version heading.

.DESCRIPTION
    Versions are X.Y.Z (https://semver.org): Z for fixes, Y for new features, X when existing launchers,
    scripthub.json files or parameters need a change. A pre-release adds -alpha1, -beta1 or -rc1. The number is one
    digit because the PowerShell Gallery sorts the label as text (beta10 would come before beta2).

    Run this, review the diff, commit, then tag v<version>.

.EXAMPLE
    ./build/New-ScriptHubVersion.ps1 -Version 1.0.0-beta1 -WhatIf
    ./build/New-ScriptHubVersion.ps1 -Version 1.0.0-beta1
#>
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '', Justification = 'Console build tool.')]
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [Parameter(Mandatory = $true)]
    [ValidatePattern('^\d+\.\d+\.\d+(-(alpha|beta|rc)[1-9])?$')]
    [string]$Version,

    # Override the date (UTC) - for testing.
    [datetime]$Date = [datetime]::UtcNow
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$manifestPath = Join-Path $repoRoot 'src\ScriptHub\ScriptHub.psd1'
$changelogPath = Join-Path $repoRoot 'CHANGELOG.md'
$repoUrl = 'https://github.com/1eyeITguy/ScriptHub'
$core, $label = $Version -split '-', 2

function Get-SortKey ([string]$Text) {
    # The date-based alphas (26.12.26.3) sort before everything; a stable release sorts after its pre-releases.
    if ($Text -notmatch '^(\d+\.\d+\.\d+)(-([a-z]+)(\d+))?$') { return [version]'0.0.0.0' }
    $rank = 9000
    if ($Matches[2]) { $rank = @{ alpha = 1000; beta = 2000; rc = 3000 }[$Matches[3]] + [int]$Matches[4] }
    return [version]('{0}.{1}' -f $Matches[1], $rank)
}

$utf8NoBom = New-Object System.Text.UTF8Encoding -ArgumentList $false

# CHANGELOG
$changelog = [System.IO.File]::ReadAllText($changelogPath, [System.Text.Encoding]::UTF8)
$previous = [regex]::Match($changelog, '(?m)^## \[(\d[^\]]*)\]').Groups[1].Value
if ($previous -and (Get-SortKey $Version) -le (Get-SortKey $previous)) { throw "$Version is not newer than $previous." }

$unreleased = [regex]::Match($changelog, '(?ms)^## \[Unreleased\]\s*(.*?)(?=^## \[|^\[Unreleased\]:|\z)')
if (-not $unreleased.Success) { throw 'CHANGELOG.md has no ## [Unreleased] section.' }
if ([string]::IsNullOrWhiteSpace($unreleased.Groups[1].Value)) {
    Write-Warning 'The [Unreleased] section is empty; the release notes will be empty.'
}

$heading = '## [Unreleased]' + "`n`n" + ('## [{0}] - {1:yyyy-MM-dd}' -f $Version, $Date)
$newChangelog = ([regex]'(?m)^## \[Unreleased\]').Replace($changelog, $heading, 1)

$links = '[Unreleased]: {0}/compare/v{1}...HEAD' -f $repoUrl, $Version
if ($previous) { $links += "`n" + ('[{0}]: {1}/compare/v{2}...v{0}' -f $Version, $repoUrl, $previous) }
else { $links += "`n" + ('[{0}]: {1}/releases/tag/v{0}' -f $Version, $repoUrl) }
$linkLine = [regex]'(?m)^\[Unreleased\]:[^\r\n]*'
if ($linkLine.IsMatch($newChangelog)) { $newChangelog = $linkLine.Replace($newChangelog, $links, 1) }
else { $newChangelog = $newChangelog.TrimEnd() + "`n`n" + $links + "`n" }

# Manifest: ModuleVersion, and the Prerelease label (no line at all for a stable release).
$manifestText = [System.IO.File]::ReadAllText($manifestPath, [System.Text.Encoding]::UTF8)
$versionPattern = "(?m)^(\s*ModuleVersion\s*=\s*)'[^']*'"
$psDataPattern = '(?m)^(\s*PSData = @\{)(\r?\n)'
if (-not [regex]::IsMatch($manifestText, $versionPattern)) { throw 'ModuleVersion not found in the manifest.' }
if (-not [regex]::IsMatch($manifestText, $psDataPattern)) { throw 'PSData not found in the manifest.' }
$newManifest = [regex]::Replace($manifestText, $versionPattern, ('${1}' + "'$core'"))
$newManifest = [regex]::Replace($newManifest, "(?m)^[ \t]*Prerelease\s*=[^\r\n]*\r?\n", '')
$newManifest = $newManifest.Replace("@('Alpha', ", '@(')   # the maturity tag of the date-based alphas
if ($label) { $newManifest = [regex]::Replace($newManifest, $psDataPattern, ('${1}${2}' + "            Prerelease   = '$label'" + '${2}')) }

if ($PSCmdlet.ShouldProcess('ScriptHub.psd1 and CHANGELOG.md', "Set version $Version")) {
    [System.IO.File]::WriteAllText($manifestPath, $newManifest, $utf8NoBom)
    [System.IO.File]::WriteAllText($changelogPath, $newChangelog, $utf8NoBom)
    Write-Host "Version set to $Version. Review, commit, then: git tag v$Version"
}
$Version
