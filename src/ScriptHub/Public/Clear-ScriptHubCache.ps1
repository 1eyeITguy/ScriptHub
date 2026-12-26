function Clear-ScriptHubCache {
    <#
    .SYNOPSIS
        Removes ScriptHub's offline copies of GitHub repos.
    .DESCRIPTION
        Deletes the cached downloads in %LOCALAPPDATA%\ScriptHub\cache (or %TEMP%\ScriptHub\cache), for one
        repo (-Owner and -Repo) or all of them. The next launch downloads a fresh copy.
    .EXAMPLE
        Clear-ScriptHubCache
    .EXAMPLE
        Clear-ScriptHubCache -Owner contoso -Repo it-scripts
    #>
    [CmdletBinding(SupportsShouldProcess = $true, DefaultParameterSetName = 'All')]
    param(
        [Parameter(Mandatory = $true, ParameterSetName = 'Repo')][string]$Owner,
        [Parameter(Mandatory = $true, ParameterSetName = 'Repo')][string]$Repo
    )

    $root = Join-Path -Path (Get-ScriptHubDataDirectory) -ChildPath 'cache'
    if (-not [System.IO.Directory]::Exists($root)) { return }
    $targets = @()
    if ($PSCmdlet.ParameterSetName -eq 'Repo') { $targets = @(Get-ScriptHubRepoCacheDirectory -Owner $Owner -Repo $Repo -CacheRoot $root) }
    else { $targets = @([System.IO.Directory]::GetDirectories($root)) }
    foreach ($target in $targets) {
        if (-not [System.IO.Directory]::Exists($target)) { continue }
        if ($PSCmdlet.ShouldProcess($target, 'Remove cached repo')) {
            try { [System.IO.Directory]::Delete($target, $true) }
            catch { Write-Warning ('Could not remove {0} (a script may still be running from it): {1}' -f $target, $_.Exception.Message) }
        }
    }
}
