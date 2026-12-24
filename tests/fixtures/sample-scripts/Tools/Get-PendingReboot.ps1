<#
.SYNOPSIS
    Reports whether Windows is waiting for a restart.

.NOTES
    Read-only. Declares PowerShell 7 so the Run bar preselects it.
#>
#Requires -Version 7.0
# scripthub: tags=readonly
$keys = @(
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending',
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'
)
$pending = @($keys | Where-Object { Test-Path -LiteralPath $_ }).Count -gt 0
if ($pending) { Write-Host 'A restart is pending.' } else { Write-Host 'No restart pending.' }
