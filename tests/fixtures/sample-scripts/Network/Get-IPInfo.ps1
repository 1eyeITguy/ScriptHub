<#
.SYNOPSIS
    Shows the IPv4 configuration of every connected adapter.
#>
# scripthub: tags=readonly
Get-NetIPConfiguration |
    Where-Object { $_.NetAdapter.Status -eq 'Up' } |
    Select-Object InterfaceAlias, IPv4Address, IPv4DefaultGateway, DNSServer |
    Format-List
