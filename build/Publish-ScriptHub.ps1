<#
.SYNOPSIS
    Publishes the module to the PowerShell Gallery. Run by .github/workflows/publish.yml for a GitHub Release.

.DESCRIPTION
    Checks that the release tag, its pre-release flag and the manifest agree, then publishes src/ScriptHub with the
    license. A version on the Gallery can never be deleted or replaced, only unlisted.
    Needs Microsoft.PowerShell.PSResourceGet (included in PowerShell 7.4 and later).

.PARAMETER Repository
    A repository registered with Register-PSResourceRepository. Use a local folder repository to rehearse.

.EXAMPLE
    ./build/Publish-ScriptHub.ps1 -Tag v1.0.0-beta1 -IsPrerelease true -Repository MyLocalTest
#>
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '', Justification = 'Console build tool.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseCompatibleCommands', '', Justification = 'Release tool for PowerShell 7 only.')]
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Tag,
    # A string, because GitHub Actions passes 'true' / 'false'.
    [Parameter(Mandatory = $true)][ValidateSet('true', 'false')][string]$IsPrerelease,
    [string]$Repository = 'PSGallery',
    [string]$ApiKey
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$source = Join-Path $repoRoot 'src/ScriptHub'

$info = Test-ModuleManifest -Path (Join-Path $source 'ScriptHub.psd1')
$label = [string]$info.PrivateData.PSData['Prerelease']
$version = [string]$info.Version
if ($label) { $version += '-' + $label }
if ($version -notmatch '^\d+\.\d+\.\d+(-(alpha|beta|rc)[1-9])?$') { throw "The manifest version $version can't be published." }
if ($Tag -cne "v$version") { throw "The tag $Tag doesn't match the manifest version $version." }
if (($IsPrerelease -eq 'true') -ne [bool]$label) { throw "The GitHub Release's pre-release flag ($IsPrerelease) doesn't match version $version." }
if ($Repository -eq 'PSGallery' -and -not $ApiKey) { throw 'No API key: add the PSGALLERY_API_KEY secret to the release environment.' }

$work = Join-Path ([System.IO.Path]::GetTempPath()) ('shub-publish-' + [guid]::NewGuid().ToString('N'))
try {
    $null = New-Item -ItemType Directory -Path $work
    Copy-Item -LiteralPath $source -Destination $work -Recurse
    $package = Join-Path $work 'ScriptHub'
    Copy-Item -LiteralPath (Join-Path $repoRoot 'LICENSE') -Destination (Join-Path $package 'LICENSE.txt')
    $arguments = @{ Path = $package; Repository = $Repository }
    if ($ApiKey) { $arguments['ApiKey'] = $ApiKey }
    Publish-PSResource @arguments
    Write-Host "Published ScriptHub $version to $Repository."
}
finally { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
