<#
.SYNOPSIS
    Runs PSScriptAnalyzer with the repo settings (including the Windows PowerShell 5.1 compatibility rules).
    Exits non-zero when anything is reported.
#>
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '', Justification = 'Console build tool.')]
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$settings = Join-Path $repoRoot 'PSScriptAnalyzerSettings.psd1'

Import-Module PSScriptAnalyzer -ErrorAction Stop

$paths = @('src', 'build', 'launcher', 'bootstrap.ps1') |
    ForEach-Object { Join-Path $repoRoot $_ } |
    Where-Object { Test-Path -LiteralPath $_ }

$results = @(foreach ($path in $paths) {
        Invoke-ScriptAnalyzer -Path $path -Recurse -Settings $settings
    })

if ($results.Count -gt 0) {
    $results | Sort-Object ScriptName, Line | Format-Table -AutoSize -Wrap RuleName, Severity, ScriptName, Line, Message | Out-String -Width 200 | Write-Host
    Write-Host ('PSScriptAnalyzer: {0} issue(s).' -f $results.Count) -ForegroundColor Red
    exit 1
}
Write-Host 'PSScriptAnalyzer: no issues.' -ForegroundColor Green
