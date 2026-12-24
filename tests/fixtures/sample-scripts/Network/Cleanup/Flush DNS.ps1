<#
.SYNOPSIS
    Flushes the DNS resolver cache.
#>
#Requires -Version 5.1
Clear-DnsClientCache
Write-Host 'DNS cache flushed.' -ForegroundColor Green
