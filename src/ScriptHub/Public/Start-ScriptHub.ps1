function Start-ScriptHub {
    <#
    .SYNOPSIS
        Opens the ScriptHub script browser.

    .DESCRIPTION
        Browse a GitHub repo (or a local folder) of scripts as a tree, read the code, and run a script
        in a new, optionally elevated, PowerShell window. Works on Windows PowerShell 5.1 and PowerShell 7.

        GitHub repos are downloaded as a zip (no git needed) into %LOCALAPPDATA%\ScriptHub\cache. When
        GitHub can't be reached, the last downloaded copy is shown with an "offline" banner.

    .PARAMETER Owner
        GitHub user or organization that owns the scripts repo.

    .PARAMETER Repo
        Name of the scripts repo. 'repo/folder' is a shortcut for -Repo repo -Path folder.

    .PARAMETER Ref
        Branch, tag or commit SHA. Defaults to the repo's default branch.

    .PARAMETER Path
        Subfolder to treat as the root of the tree (for example 'scripts'). Alias: -Folder.

    .PARAMETER Token
        GitHub token for private repos (read access to contents is enough). Defaults to $env:GITHUB_TOKEN.
        Only sent to github.com / api.github.com, never stored.

    .PARAMETER LocalPath
        Browse a local folder or network share (\\server\share\folder) instead of GitHub. A mapped drive
        (Z:\scripts) is converted to its UNC path, because elevated windows can't see mapped drives.

    .PARAMETER Theme
        Dark, Light or System. Defaults to the last theme used, or Dark.

    .PARAMETER Include
        File name globs to show. Default: *.ps1, *.md, *.sh, *.xml, *.json

    .PARAMETER NoUpdateCheck
        Disables the update notice. Also set by $env:SCRIPTHUB_NO_UPDATE_CHECK = 1.

    .PARAMETER ClearCacheOnExit
        Removes the downloaded copies of this repo and the temporary run files (edited copies, parameter values)
        when the window closes, so they don't stay on the machine. The repo can't be opened offline afterwards.
        If a PowerShell window started by Run is still open, they are kept (with a warning) because the script may
        need them; the next exit with this switch removes them. Other repos, settings, the run log and copies
        opened in VS Code are kept. No effect with -Headless.

    .PARAMETER Headless
        Builds the tree and parses the files without opening a window, and returns a summary object.

    .PARAMETER PassThru
        Returns the summary object (with -Headless, or after the window closes).

    .EXAMPLE
        Start-ScriptHub -Owner contoso -Repo it-scripts

    .EXAMPLE
        Start-ScriptHub -Owner contoso -Repo it-scripts -Ref v2.1 -Path scripts

    .EXAMPLE
        Start-ScriptHub -Owner contoso -Repo it-scripts/cloudscripts

        Same as -Repo it-scripts -Path cloudscripts.

    .EXAMPLE
        Start-ScriptHub -Owner contoso -Repo it-scripts -ClearCacheOnExit

        Removes the downloaded copy of the repo when the window closes.

    .EXAMPLE
        Start-ScriptHub -LocalPath C:\MyScripts

    .EXAMPLE
        Start-ScriptHub -LocalPath \\fileserver\it\scripts

    .EXAMPLE
        Start-ScriptHub -LocalPath .\tests\fixtures\sample-scripts -Headless -PassThru
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Opens a window; changes no system state.')]

    [CmdletBinding(DefaultParameterSetName = 'GitHub')]
    param(
        [Parameter(Mandatory = $true, ParameterSetName = 'GitHub')]
        [ValidateNotNullOrEmpty()]
        [string]$Owner,

        [Parameter(Mandatory = $true, ParameterSetName = 'GitHub')]
        [ValidateNotNullOrEmpty()]
        [string]$Repo,

        [Parameter(ParameterSetName = 'GitHub')]
        [string]$Ref,

        [Alias('Folder')]
        [string]$Path,

        [Parameter(ParameterSetName = 'GitHub')]
        [string]$Token = $env:GITHUB_TOKEN,

        [Parameter(Mandatory = $true, ParameterSetName = 'Local')]
        [ValidateNotNullOrEmpty()]
        [string]$LocalPath,

        [ValidateSet('Dark', 'Light', 'System')]
        [string]$Theme,

        [string[]]$Include,

        [switch]$NoUpdateCheck,

        [Parameter(ParameterSetName = 'GitHub')]
        [switch]$ClearCacheOnExit,

        [switch]$Headless,

        [switch]$PassThru
    )

    # Get-ScriptHubSource arguments (also kept by the window for Refresh / Retry).
    $sourceArguments = @{}
    if ($PSCmdlet.ParameterSetName -eq 'GitHub') {
        # -Repo 'repo/folder' (or 'repo\folder') is a shortcut for -Repo repo -Path folder.
        $repoParts = $Repo.Trim('/', '\') -split '[/\\]', 2
        if ($repoParts.Count -gt 1 -and $repoParts[1]) {
            if ($Path) {
                $PSCmdlet.ThrowTerminatingError((New-ScriptHubErrorRecord -Id 'InvalidArgument' -Target $Repo -Message ('Give the folder once: either -Repo {0} or -Path {1}, not both.' -f $Repo, $Path)))
            }
            $Path = $repoParts[1]
        }
        $Repo = $repoParts[0]
        try { Assert-ScriptHubRepoName -Owner $Owner -Repo $Repo -Ref $Ref }
        catch {
            $PSCmdlet.ThrowTerminatingError((New-ScriptHubErrorRecord -Id 'InvalidRepo' -Target ('{0}/{1}' -f $Owner, $Repo) -Message $_.Exception.Message))
        }
        $sourceArguments['Owner'] = $Owner
        $sourceArguments['Repo'] = $Repo
        $sourceArguments['Ref'] = $Ref
        $sourceArguments['Token'] = $Token
    }
    else {
        $resolved = $null
        try { $resolved = (Resolve-Path -LiteralPath $LocalPath -ErrorAction Stop).ProviderPath } catch { $resolved = $null }
        if (-not $resolved -or -not [System.IO.Directory]::Exists($resolved)) {
            $PSCmdlet.ThrowTerminatingError((New-ScriptHubErrorRecord -Id 'FolderNotFound' -Target $LocalPath -Message "Folder not found: $LocalPath"))
        }
        $sourceArguments['LocalPath'] = ConvertTo-ScriptHubUncPath -Path $resolved
    }
    if ($Path) {
        if (-not (Test-ScriptHubRelativePath -Path $Path)) {
            $PSCmdlet.ThrowTerminatingError((New-ScriptHubErrorRecord -Id 'InvalidArgument' -Target $Path -Message "-Path must be a folder inside the repo: $Path"))
        }
        $sourceArguments['Path'] = $Path
    }
    if ($PSBoundParameters.ContainsKey('Include')) { $sourceArguments['Include'] = $Include }

    if ($Headless) {
        $source = $null
        try { $source = Get-ScriptHubSource @sourceArguments }
        catch { $PSCmdlet.ThrowTerminatingError((ConvertTo-ScriptHubSourceErrorRecord -Exception $_.Exception -Target ($Owner + $LocalPath))) }
        if ($source.Offline) { Write-Warning ('GitHub could not be reached ({0}); using the cached copy of {1} @ {2}.' -f $source.Error, $source.Label, $source.Ref) }
        foreach ($warning in @($source.Warnings)) { Write-Warning $warning }

        $tree = Get-ScriptTree -Root $source.Root -Include $source.Include -Exclude $source.Exclude
        $summary = Get-ScriptHubSummary -Tree $tree
        foreach ($property in @(
                @('Source', $source.Kind), @('Label', $source.Label), @('Ref', $source.Ref), @('Commit', $source.Sha),
                @('FromCache', [bool]$source.FromCache), @('ContentRoot', $source.Root),
                @('HashFile', $(if ($source.Hashes.Found) { $source.Hashes.Path } else { '' })),
                @('IntegrityMismatches', [string[]]@(Get-ScriptHubIntegrityMismatch -Source $source -Tree $tree)))) {
            $summary | Add-Member -NotePropertyName $property[0] -NotePropertyValue $property[1] -Force
        }
        foreach ($parseError in $summary.ParseErrors) {
            Write-Error -Message ('{0}:{1}:{2} {3}' -f $parseError.Path, $parseError.Line, $parseError.Column, $parseError.Message) -ErrorId 'ScriptHub.ParseError' -Category ParserError
        }
        foreach ($highlightError in $summary.HighlightErrors) {
            Write-Error -Message ('{0}: highlighting failed: {1}' -f $highlightError.Path, $highlightError.Message) -ErrorId 'ScriptHub.HighlightError' -Category InvalidResult
        }
        foreach ($metadataError in $summary.MetadataErrors) {
            Write-Error -Message ('{0}: reading script metadata failed: {1}' -f $metadataError.Path, $metadataError.Message) -ErrorId 'ScriptHub.MetadataError' -Category InvalidResult
        }
        foreach ($mismatch in $summary.IntegrityMismatches) {
            Write-Error -Message ('{0}: does not match scripthub.hashes.json' -f $mismatch) -ErrorId 'ScriptHub.IntegrityMismatch' -Category SecurityError
        }
        return $summary
    }
    if ($env:OS -ne 'Windows_NT') {
        throw 'The ScriptHub window needs Windows (WPF). Use -Headless on other platforms.'
    }

    # WPF needs an STA thread. Consoles are STA by default; hosts that aren't get a private STA runspace.
    if ([System.Threading.Thread]::CurrentThread.GetApartmentState() -ne [System.Threading.ApartmentState]::STA) {
        Write-Verbose 'Current thread is not STA; opening ScriptHub in an STA runspace.'
        $sessionState = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
        $sessionState.ExecutionPolicy = [Microsoft.PowerShell.ExecutionPolicy]::Bypass
        $runspace = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace($sessionState)
        $runspace.ApartmentState = [System.Threading.ApartmentState]::STA
        $runspace.ThreadOptions = [System.Management.Automation.Runspaces.PSThreadOptions]::ReuseThread
        $runspace.Open()
        $ps = [System.Management.Automation.PowerShell]::Create()
        try {
            $ps.Runspace = $runspace
            $null = $ps.AddCommand('Import-Module').AddParameter('Name', (Join-Path $script:ModuleRoot 'ScriptHub.psd1')).AddParameter('Force', $true)
            # The STA runspace has its own current location: pass the resolved folder.
            $forward = @{}
            foreach ($key in $PSBoundParameters.Keys) { $forward[$key] = $PSBoundParameters[$key] }
            if ($sourceArguments.ContainsKey('LocalPath')) { $forward['LocalPath'] = $sourceArguments['LocalPath'] }
            $null = $ps.AddStatement().AddCommand('Start-ScriptHub').AddParameters($forward)
            $output = $ps.Invoke()
            foreach ($record in $ps.Streams.Warning) { Write-Warning $record.Message }
            foreach ($record in $ps.Streams.Error) { Write-Error -ErrorRecord $record }
            return $output
        }
        finally {
            $ps.Dispose()
            $runspace.Dispose()
        }
    }

    try {
        $settings = Read-ScriptHubSetting
        if ($PSBoundParameters.ContainsKey('Theme')) { $settings.Theme = $Theme }

        $themeName = Resolve-ScriptHubTheme -Theme ([string]$settings.Theme)
        $source = $null
        try {
            if ($PSCmdlet.ParameterSetName -eq 'GitHub') {
                Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml
                # Failures are shown in the loading window with Retry; $null means the user cancelled or closed it.
                $source = Invoke-ScriptHubSourceLoad -SourceArguments $sourceArguments -Theme $themeName -AllowRetry
                if ($null -eq $source) {
                    Write-Verbose 'ScriptHub was closed before the scripts were downloaded.'
                    return
                }
            }
            else {
                $source = Get-ScriptHubSource @sourceArguments
            }
        }
        catch {
            $record = ConvertTo-ScriptHubSourceErrorRecord -Exception $_.Exception -Target ($Owner + $LocalPath)
            Add-Type -AssemblyName PresentationFramework
            $null = [System.Windows.MessageBox]::Show($record.Exception.Message, 'ScriptHub', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Warning)
            $PSCmdlet.ThrowTerminatingError($record)
        }

        $tree = Get-ScriptTree -Root $source.Root -Include $source.Include -Exclude $source.Exclude
        Show-ScriptHubWindow -Source $source -Tree $tree -Settings $settings -SourceArguments $sourceArguments -NoUpdateCheck:$NoUpdateCheck -ClearCacheOnExit:$ClearCacheOnExit
        Save-ScriptHubSetting -Settings $settings

        if ($PassThru) {
            return (Get-ScriptHubSummary -Tree $tree)
        }
    }
    finally {
        if ($ClearCacheOnExit -and $PSCmdlet.ParameterSetName -eq 'GitHub') { Clear-ScriptHubCacheOnExit -Owner $Owner -Repo $Repo }
    }
}
