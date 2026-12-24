function Start-ScriptHub {
    <#
    .SYNOPSIS
        Opens the ScriptHub script browser.

    .DESCRIPTION
        Browse a scripts folder as a tree, read the code, and (in later builds) run a script
        elevated with one click. Works on Windows PowerShell 5.1 and PowerShell 7.

        This Alpha build supports -LocalPath only; the GitHub source (-Owner/-Repo) arrives in phase 4.

    .PARAMETER Owner
        GitHub user or organization that owns the scripts repo.

    .PARAMETER Repo
        Name of the scripts repo.

    .PARAMETER Ref
        Branch, tag or commit SHA. Defaults to the repo's default branch.

    .PARAMETER Path
        Subfolder to treat as the root of the tree (for example 'scripts').

    .PARAMETER Token
        GitHub token for private repos. Defaults to $env:GITHUB_TOKEN.

    .PARAMETER LocalPath
        Browse a local folder instead of GitHub.

    .PARAMETER Theme
        Dark, Light or System. Defaults to the last theme used, or Dark.

    .PARAMETER Include
        File name globs to show. Default: *.ps1, *.md, *.sh, *.xml, *.json

    .PARAMETER NoUpdateCheck
        Disables the update notice. Also set by $env:SCRIPTHUB_NO_UPDATE_CHECK = 1.

    .PARAMETER Headless
        Builds the tree and parses the files without opening a window, and returns a summary object.

    .PARAMETER PassThru
        Returns the summary object (with -Headless, or after the window closes).

    .EXAMPLE
        Start-ScriptHub -LocalPath C:\MyScripts

    .EXAMPLE
        Start-ScriptHub -LocalPath .\tests\fixtures\sample-scripts -Headless -PassThru
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Opens a window; changes no system state.')]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', '', Justification = 'GitHub and update-check parameters are part of the public contract; implemented in later phases.')]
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

        [string]$Path,

        [Parameter(ParameterSetName = 'GitHub')]
        [string]$Token = $env:GITHUB_TOKEN,

        [Parameter(Mandatory = $true, ParameterSetName = 'Local')]
        [ValidateNotNullOrEmpty()]
        [string]$LocalPath,

        [ValidateSet('Dark', 'Light', 'System')]
        [string]$Theme,

        [string[]]$Include = $script:DefaultInclude,

        [switch]$NoUpdateCheck,

        [switch]$Headless,

        [switch]$PassThru
    )

    if ($PSCmdlet.ParameterSetName -eq 'GitHub') {
        $exception = New-Object System.NotImplementedException -ArgumentList 'The GitHub source (-Owner/-Repo) is not available in this Alpha build yet. Use -LocalPath to browse a local folder.'
        $PSCmdlet.ThrowTerminatingError((New-Object System.Management.Automation.ErrorRecord -ArgumentList $exception, 'ScriptHub.GitHubNotImplemented', ([System.Management.Automation.ErrorCategory]::NotImplemented), $Owner))
    }

    # Resolve the folder to browse (relative paths are relative to the current PowerShell location).
    $resolved = $null
    try {
        $resolved = (Resolve-Path -LiteralPath $LocalPath -ErrorAction Stop).ProviderPath
        if ($Path) { $resolved = Join-Path $resolved $Path }
    }
    catch {
        $resolved = $null
    }
    if (-not $resolved -or -not [System.IO.Directory]::Exists($resolved)) {
        $shown = $LocalPath
        if ($Path) { $shown = Join-Path $LocalPath $Path }
        $exception = New-Object System.IO.DirectoryNotFoundException -ArgumentList "Folder not found: $shown"
        $PSCmdlet.ThrowTerminatingError((New-Object System.Management.Automation.ErrorRecord -ArgumentList $exception, 'ScriptHub.FolderNotFound', ([System.Management.Automation.ErrorCategory]::ObjectNotFound), $shown))
    }

    $tree = Get-ScriptTree -Root $resolved -Include $Include

    if ($Headless) {
        $summary = Get-ScriptHubSummary -Tree $tree
        foreach ($parseError in $summary.ParseErrors) {
            Write-Error -Message ('{0}:{1}:{2} {3}' -f $parseError.Path, $parseError.Line, $parseError.Column, $parseError.Message) -ErrorId 'ScriptHub.ParseError' -Category ParserError
        }
        foreach ($highlightError in $summary.HighlightErrors) {
            Write-Error -Message ('{0}: highlighting failed: {1}' -f $highlightError.Path, $highlightError.Message) -ErrorId 'ScriptHub.HighlightError' -Category InvalidResult
        }
        foreach ($metadataError in $summary.MetadataErrors) {
            Write-Error -Message ('{0}: reading script metadata failed: {1}' -f $metadataError.Path, $metadataError.Message) -ErrorId 'ScriptHub.MetadataError' -Category InvalidResult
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
            $null = $ps.AddStatement().AddCommand('Start-ScriptHub').AddParameters($PSBoundParameters)
            $output = $ps.Invoke()
            foreach ($record in $ps.Streams.Error) { Write-Error -ErrorRecord $record }
            return $output
        }
        finally {
            $ps.Dispose()
            $runspace.Dispose()
        }
    }

    $settings = Read-ScriptHubSetting
    if ($PSBoundParameters.ContainsKey('Theme')) { $settings.Theme = $Theme }

    $source = [pscustomobject]@{
        Kind    = 'Local'
        Label   = $resolved
        Root    = $resolved
        Include = $Include
    }

    Show-ScriptHubWindow -Source $source -Tree $tree -Settings $settings
    Save-ScriptHubSetting -Settings $settings

    if ($PassThru) {
        return (Get-ScriptHubSummary -Tree $tree)
    }
}
