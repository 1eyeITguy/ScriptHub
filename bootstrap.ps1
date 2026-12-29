<#
    ScriptHub bootstrap - run ScriptHub without installing it.

        & ([scriptblock]::Create((irm https://raw.githubusercontent.com/1eyeITguy/ScriptHub/main/bootstrap.ps1))) -Owner contoso -Repo it-scripts

    (Plain "iex (irm ...)" can't pass parameters; a scriptblock can.) Downloads a ScriptHub release from GitHub
    into %TEMP%, imports it and calls Start-ScriptHub with the parameters you pass. -HubVer picks the release
    (default: the newest stable one). Pure ASCII, no BOM; runs on Windows PowerShell 5.1 and PowerShell 7.
    For a fixed setup (your own short URL, a pinned version) use launcher/launcher.ps1 instead.
#>
[CmdletBinding(DefaultParameterSetName = 'GitHub')]
param(
    [Parameter(Mandatory = $true, ParameterSetName = 'GitHub')][string]$Owner,
    [Parameter(Mandatory = $true, ParameterSetName = 'GitHub')][string]$Repo,
    [Parameter(ParameterSetName = 'GitHub')][string]$Ref,
    [Parameter(ParameterSetName = 'GitHub')][string]$Token,
    [Parameter(Mandatory = $true, ParameterSetName = 'Local')][string]$LocalPath,
    [string]$Path,
    [ValidateSet('Dark', 'Light', 'System')][string]$Theme,
    [string[]]$Include,
    [switch]$NoUpdateCheck,
    [Parameter(ParameterSetName = 'GitHub')][switch]$ClearCacheOnExit,

    # ScriptHub release tag (e.g. v1.0.0), or main for the latest code. Default: the newest stable release, else the
    # newest pre-release, else the main branch.
    [string]$HubVer
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
try { Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force } catch { Write-Verbose 'Execution policy is set by Group Policy.' }

$hubRepo = '1eyeITguy/ScriptHub'
$userAgent = 'ScriptHub-bootstrap'

if ($HubVer -and $HubVer -notmatch '^[A-Za-z0-9._-]+$') { throw "Invalid -HubVer: $HubVer" }
$archive = ''
if ($HubVer -eq 'main') {
    $archive = 'https://github.com/{0}/archive/refs/heads/main.zip' -f $hubRepo
}
elseif ($HubVer) {
    $archive = 'https://github.com/{0}/archive/refs/tags/{1}.zip' -f $hubRepo, $HubVer
}
else {
    try {
        $releases = @(Invoke-RestMethod -UseBasicParsing -Uri ('https://api.github.com/repos/{0}/releases?per_page=30' -f $hubRepo) -UserAgent $userAgent -TimeoutSec 15)
        if ($releases.Count -eq 1 -and $releases[0] -is [array]) { $releases = @($releases[0]) }
        $releases = @($releases | Where-Object { -not $_.draft })
        $latest = @(@($releases | Where-Object { -not $_.prerelease }) + $releases) | Select-Object -First 1
        if ($latest) { $HubVer = [string]$latest.tag_name }
    }
    catch { Write-Verbose "Could not list ScriptHub releases: $($_.Exception.Message)" }
    if ($HubVer) { $archive = 'https://github.com/{0}/archive/refs/tags/{1}.zip' -f $hubRepo, $HubVer }
    else {
        $HubVer = 'main'
        $archive = 'https://github.com/{0}/archive/refs/heads/main.zip' -f $hubRepo
    }
}
Write-Information -MessageData ('ScriptHub {0}' -f $HubVer) -InformationAction Continue

$work = Join-Path $env:TEMP ('shub-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
$zip = $work + '.zip'
try {
    Invoke-WebRequest -UseBasicParsing -Uri $archive -OutFile $zip -UserAgent $userAgent
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [System.IO.Compression.ZipFile]::ExtractToDirectory($zip, $work)   # .NET 4.6.2+ rejects paths outside $work
    $manifest = Get-ChildItem -LiteralPath $work -Filter 'ScriptHub.psd1' -Recurse | Select-Object -First 1
    if (-not $manifest) { throw 'ScriptHub.psd1 not found in the download.' }
    Get-ChildItem -LiteralPath $manifest.Directory.FullName -Recurse -File | Unblock-File
    Import-Module $manifest.FullName -Force

    $arguments = @{}
    foreach ($key in $PSBoundParameters.Keys) {
        if ($key -ne 'HubVer') { $arguments[$key] = $PSBoundParameters[$key] }
    }
    Start-ScriptHub @arguments
}
finally {
    # Unload it too: its files are deleted here, so a later Start-ScriptHub in this window would fail.
    Remove-Module ScriptHub -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $zip -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
