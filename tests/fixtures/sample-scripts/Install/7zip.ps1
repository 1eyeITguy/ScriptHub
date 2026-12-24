<#
.SYNOPSIS
    Installs 7-Zip with WinGet.

.DESCRIPTION
    Installs or upgrades 7-Zip silently from the winget source.

.PARAMETER Scope
    Install for the current user or the whole machine.
#>
#Requires -RunAsAdministrator
[CmdletBinding()]
param(
    [ValidateSet('User', 'Machine')]
    [string]$Scope = 'Machine',

    [switch]$Force
)

$arguments = @('install', '--id', '7zip.7zip', '--exact', '--silent', '--scope', $Scope.ToLowerInvariant())
if ($Force) { $arguments += '--force' }
Write-Host "Running: winget $($arguments -join ' ')"
& winget @arguments
