<#
.SYNOPSIS
    Runs the Pester tests. Use under both powershell.exe (5.1) and pwsh (7).

.EXAMPLE
    powershell.exe -NoProfile -File .\build\Invoke-Tests.ps1
    pwsh -NoProfile -File .\build\Invoke-Tests.ps1

.PARAMETER CI
    Exits with a non-zero code when tests fail and writes test results to TestResults.xml.
#>
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '', Justification = 'Console build tool.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseCompatibleCommands', '', Justification = 'Pester 5 is installed explicitly; the profiles only know the inbox Pester 3.')]
[CmdletBinding()]
param(
    [switch]$CI
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot

$pester = Get-Module -ListAvailable -Name Pester |
    Where-Object { $_.Version -ge [version]'5.5.0' -and $_.Version.Major -eq 5 } |
    Sort-Object Version -Descending |
    Select-Object -First 1
if (-not $pester) {
    throw 'Pester 5.5+ is required: Install-Module Pester -RequiredVersion 5.7.1 -Scope CurrentUser -SkipPublisherCheck'
}
Import-Module $pester.Path -Force

$config = New-PesterConfiguration
$config.Run.Path = Join-Path $repoRoot 'tests'
$config.Output.Verbosity = 'Detailed'
if ($CI) {
    $config.Run.Exit = $true
    $config.TestResult.Enabled = $true
    $config.TestResult.OutputFormat = 'NUnitXml'
    $config.TestResult.OutputPath = Join-Path $repoRoot ('TestResults-{0}.xml' -f $PSVersionTable.PSEdition)
}

Write-Host ('Pester {0} on PowerShell {1} ({2})' -f $pester.Version, $PSVersionTable.PSVersion, $PSVersionTable.PSEdition)
Invoke-Pester -Configuration $config
