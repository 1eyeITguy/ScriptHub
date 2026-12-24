<#
.SYNOPSIS
    Shows the values it receives. Safe demo for the parameter form.

.DESCRIPTION
    Prints every bound parameter with its .NET type. Changes nothing, so it is safe to run while
    trying out the form, the confirmation dialog and quoting (try O'Brien "quoted" $env:USERNAME).

.PARAMETER Name
    Any text. Quotes, spaces and $ arrive exactly as typed.

.PARAMETER Color
    One of a fixed set of values.

.PARAMETER Items
    One item per line.

.PARAMETER Detailed
    Only in the Detailed parameter set.
#>
# scripthub: tags=readonly,demo; elevate=false
[CmdletBinding(DefaultParameterSetName = 'Simple')]
param(
    [Parameter(Mandatory)]
    [string]$Name,

    [ValidateSet('Red', 'Green', 'Blue')]
    [string]$Color = 'Green',

    [int]$Count = 3,

    [double]$Ratio,

    [switch]$Loud,

    [bool]$Confirm = $true,

    [string[]]$Items,

    [datetime]$When,

    [securestring]$Secret,

    [Parameter(ParameterSetName = 'Detailed')]
    [switch]$Detailed
)

Write-Host ''
Write-Host ('Parameter set: {0}' -f $PSCmdlet.ParameterSetName) -ForegroundColor Cyan
foreach ($key in $PSBoundParameters.Keys) {
    $value = $PSBoundParameters[$key]
    $type = if ($null -eq $value) { 'null' } else { $value.GetType().Name }
    if ($value -is [array]) { $value = '{ ' + ($value -join ' | ') + ' }' }
    Write-Host ('  {0,-10} [{1}] {2}' -f $key, $type, $value)
}
Write-Host ''
