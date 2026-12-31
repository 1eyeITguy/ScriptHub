# About dialog (toolbar info button / F1). The info and the "Copy details" text are built WPF-free.

function Get-ScriptHubAboutInfo {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param([pscustomobject]$Environment)

    $projectUri = $script:ModuleInfo.ProjectUri
    $isDev = ($script:ModuleVersion -eq [version]'0.0.0')
    $versionText = 'Development build (not a release)'
    $releaseUri = $projectUri + '/releases'
    if (-not $isDev) {
        $versionText = 'Version {0}' -f $script:ModuleVersionText
        $releaseUri = '{0}/releases/tag/v{1}' -f $projectUri, $script:ModuleVersionText
    }
    $build = $script:ModuleBuild
    if ($build -and $build.Kind -eq 'Branch') {
        # Not a release: the latest code from a branch. Link to the commit, not to an older release.
        $versionText = 'Latest code from {0}, commit {1} (not a release; newer than {2})' -f $build.Branch, $build.Commit, (Get-ScriptHubVersionLabel -Release)
        $releaseUri = '{0}/commits/{1}' -f $projectUri, $build.Branch
    }

    if ($null -eq $Environment) { $Environment = Get-ScriptHubEnvironment }
    $psText = $(if ($Environment.PSEdition -eq 'Core') { 'PowerShell {0}' } else { 'Windows PowerShell {0}' }) -f $Environment.PSVersion
    if ($Environment.PSEdition -ne 'Core') {
        $psText += $(if ($Environment.PwshVersion) { ' (PowerShell {0} also installed)' -f $Environment.PwshVersion } else { ' (PowerShell 7 not installed)' })
    }

    return [pscustomobject]@{
        Version     = $(if ($isDev) { 'dev' } else { $script:ModuleVersionText })
        Maturity    = $script:ModuleMaturity
        VersionText = $versionText
        Description = 'Browse a folder of scripts in a GitHub repo, a network share or on disk, read them with syntax highlighting, and run one in a new PowerShell window with a single click. Runs on Windows PowerShell 5.1 and PowerShell 7.'
        Author      = $script:ModuleInfo.Author
        Copyright   = $script:ModuleInfo.Copyright
        ProjectUri  = $projectUri
        ReleaseUri  = $releaseUri
        IssuesUri   = $projectUri + '/issues'
        LicenseUri  = $script:ModuleInfo.LicenseUri
        PowerShell  = $psText
        Windows     = [string][System.Environment]::OSVersion.Version
        ModulePath  = [string]$script:ModuleRoot
    }
}

function ConvertTo-ScriptHubAboutText {
    # "Copy details": plain text for a bug report.
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true)][pscustomobject]$Info,
        [string]$Source
    )

    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add(('ScriptHub {0}' -f $Info.VersionText))
    $lines.Add(('PowerShell: {0}' -f $Info.PowerShell))
    $lines.Add(('Windows: {0}' -f $Info.Windows))
    if ($Source) { $lines.Add(('Source: {0}' -f $Source)) }
    $lines.Add(('Module: {0}' -f $Info.ModulePath))
    $lines.Add($Info.ProjectUri)
    return ($lines.ToArray() -join [Environment]::NewLine)
}

function Show-ScriptHubAbout {
    [CmdletBinding()]
    param()

    $ui = $script:UI
    $info = Get-ScriptHubAboutInfo -Environment $ui.Environment
    $dialog = Import-ScriptHubXaml -Path (Join-Path $script:ModuleRoot 'UI\About.xaml')
    Initialize-ScriptHubResourceDictionary -Window $dialog -Theme $ui.Theme
    $dialog.Owner = $ui.Window

    $dialog.FindName('TxtAboutVersion').Text = $info.VersionText
    $dialog.FindName('TxtAboutDescription').Text = $info.Description
    $dialog.FindName('TxtAboutCopyright').Text = $info.Copyright
    $grid = $dialog.FindName('GridAboutInfo')
    Add-ScriptHubInfoRow -Grid $grid -Label 'Author' -Value $info.Author
    Add-ScriptHubInfoRow -Grid $grid -Label 'Project' -Value ($info.ProjectUri -replace '^https://', '') -Url $info.ProjectUri
    $releaseText = $(if ($info.Version -eq 'dev') { 'All releases' } else { 'What''s new in ' + $info.Version })
    if ($script:ModuleBuild -and $script:ModuleBuild.Kind -eq 'Branch') { $releaseText = 'Latest changes on ' + $script:ModuleBuild.Branch }
    Add-ScriptHubInfoRow -Grid $grid -Label 'Release notes' -Value $releaseText -Url $info.ReleaseUri
    Add-ScriptHubInfoRow -Grid $grid -Label 'Issues' -Value 'Report a bug or ask for a feature' -Url $info.IssuesUri
    Add-ScriptHubInfoRow -Grid $grid -Label 'License' -Value 'MIT' -Url $info.LicenseUri
    Add-ScriptHubInfoRow -Grid $grid -Label 'Running in' -Value $info.PowerShell

    $sourceLabel = ''
    if ($ui.Source) { $sourceLabel = ('{0}: {1}' -f $ui.Source.Kind, $ui.Source.Label) }
    $dialog.FindName('BtnAboutCopy').Tag = (ConvertTo-ScriptHubAboutText -Info $info -Source $sourceLabel)
    $dialog.FindName('BtnAboutCopy').Add_Click({
            try {
                [System.Windows.Clipboard]::SetText([string]$this.Tag)
                $this.Content.Children[1].Text = 'Copied'
            }
            catch { Write-Verbose "Could not copy: $($_.Exception.Message)" }
        })
    $dialog.FindName('BtnAboutUpdate').Add_Click({ try { Invoke-ScriptHubAboutUpdate -Dialog ([System.Windows.Window]::GetWindow($this)) } catch { Show-ScriptHubUiError -ErrorRecord $_ } })
    $dialog.FindName('BtnAboutClose').Add_Click({ [System.Windows.Window]::GetWindow($this).Close() })
    $null = $dialog.ShowDialog()

    if ($ui.AboutTimer) { $ui.AboutTimer.Stop(); $ui.AboutTimer = $null }
    if ($ui.AboutJob) { Stop-ScriptHubBackgroundJob -Job $ui.AboutJob; $ui.AboutJob = $null }
    if ($dialog.Tag) { Show-ScriptHubUpdateWindow -Version ([string]$dialog.Tag) }
}

function Invoke-ScriptHubAboutUpdate {
    # "Check for updates": asks GitHub now, without the 24-hour wait. Once an update is found for an installed copy the
    # same button is "Update...": it closes About, which then opens the update window.
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][System.Windows.Window]$Dialog)

    $ui = $script:UI
    $button = $Dialog.FindName('BtnAboutUpdate')
    if ($button.Tag) {
        $Dialog.Tag = [string]$button.Tag
        $Dialog.Close()
        return
    }
    $button.IsEnabled = $false
    Set-ScriptHubAboutStatus -Dialog $Dialog -Text 'Checking for updates...'
    $copy = @{}
    foreach ($key in $ui.Settings.Keys) { $copy[$key] = $ui.Settings[$key] }
    $ui.AboutDialog = $Dialog
    $ui.AboutSettings = $copy
    $ui.AboutJob = Start-ScriptHubBackgroundJob -Command 'Get-ScriptHubUpdateInfo' -Arguments @{
        Settings       = $copy
        CurrentVersion = $script:ModuleVersionText
        Maturity       = $script:ModuleMaturity
        InstallKind    = (Get-ScriptHubInstallKind)
        Force          = $true
    }
    $timer = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(150)
    $timer.Add_Tick({ try { Sync-ScriptHubAboutUpdate } catch { Write-Verbose "Update check failed: $($_.Exception.Message)" } })
    $ui.AboutTimer = $timer
    $timer.Start()
}

function Set-ScriptHubAboutStatus {
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Sets text in a window only.')]
    param([Parameter(Mandatory = $true)][System.Windows.Window]$Dialog, [Parameter(Mandatory = $true)][string]$Text)

    $status = $Dialog.FindName('TxtAboutUpdate')
    $status.Text = $Text
    $status.Visibility = [System.Windows.Visibility]::Visible
}

function Sync-ScriptHubAboutUpdate {
    [CmdletBinding()]
    param()

    $ui = $script:UI
    if ($null -eq $ui -or $null -eq $ui.AboutJob -or -not $ui.AboutJob.Handle.IsCompleted) { return }
    $ui.AboutTimer.Stop()
    $result = Receive-ScriptHubBackgroundJob -Job $ui.AboutJob
    $ui.AboutJob = $null
    $dialog = $ui.AboutDialog
    $button = $dialog.FindName('BtnAboutUpdate')
    $button.IsEnabled = $true
    if ($result.Error) {
        Set-ScriptHubAboutStatus -Dialog $dialog -Text ('Could not check for updates: {0}' -f $result.Error.Message)
        return
    }
    foreach ($key in 'LastUpdateCheck', 'LatestVersion', 'LatestVersionUrl', 'LatestIsPrerelease') {
        if ($ui.AboutSettings.ContainsKey($key)) { $ui.Settings[$key] = $ui.AboutSettings[$key] }
    }
    $info = $result.Value
    if ($null -eq $info -or $null -eq $info.PSObject.Properties['Version']) {
        Set-ScriptHubAboutStatus -Dialog $dialog -Text 'No newer version is available.'
        return
    }
    Set-ScriptHubAboutStatus -Dialog $dialog -Text ('ScriptHub {0} is available. {1}' -f $info.Version, $info.Hint).TrimEnd()
    if ($info.CanUpdate) {
        $button.Tag = [string]$info.Version
        $button.Content = 'Update...'
    }
    Show-ScriptHubUpdateNotice -Info $info
}
