# About ScriptHub: version, author and links (toolbar info button / F1).
# Get-ScriptHubAboutInfo / ConvertTo-ScriptHubAboutText are WPF-free; Show-ScriptHubAbout is the dialog.

# Used when the module was loaded without its manifest (dev runs that import the .psm1 directly).
$script:AboutDefaults = @{
    Author     = 'Matthew Miles'
    Copyright  = '(c) 2026 Matthew Miles. MIT License.'
    ProjectUri = 'https://github.com/1eyeITguy/ScriptHub'
    LicenseUri = 'https://github.com/1eyeITguy/ScriptHub/blob/main/LICENSE'
}

function Get-ScriptHubAboutInfo {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param([pscustomobject]$Environment)

    $author = $script:AboutDefaults.Author
    $copyright = $script:AboutDefaults.Copyright
    $projectUri = $script:AboutDefaults.ProjectUri
    $licenseUri = $script:AboutDefaults.LicenseUri
    $module = $ExecutionContext.SessionState.Module
    if ($module -and $module.Version -gt [version]'0.0') {
        if ($module.Author) { $author = [string]$module.Author }
        if ($module.Copyright) { $copyright = [string]$module.Copyright }
        $psData = $null
        if ($module.PrivateData -is [hashtable] -and $module.PrivateData.ContainsKey('PSData')) { $psData = $module.PrivateData['PSData'] }
        if ($psData -is [hashtable]) {
            if ($psData['ProjectUri']) { $projectUri = ([string]$psData['ProjectUri']).TrimEnd('/') }
            if ($psData['LicenseUri']) { $licenseUri = [string]$psData['LicenseUri'] }
        }
    }

    $isDev = ($script:ModuleVersion -eq [version]'0.0.0')
    $versionText = 'Development build (not a release)'
    $releaseUri = $projectUri + '/releases'
    if (-not $isDev) {
        $versionText = 'Version {0}' -f $script:ModuleVersion
        if ($script:ModuleMaturity -ne 'Stable') { $versionText += ' ({0})' -f $script:ModuleMaturity }
        $releaseUri = '{0}/releases/tag/v{1}' -f $projectUri, $script:ModuleVersion
    }

    if ($null -eq $Environment) { $Environment = Get-ScriptHubEnvironment }
    $psText = $(if ($Environment.PSEdition -eq 'Core') { 'PowerShell {0}' } else { 'Windows PowerShell {0}' }) -f $Environment.PSVersion
    if ($Environment.PSEdition -ne 'Core') {
        $psText += $(if ($Environment.PwshVersion) { ' (PowerShell {0} also installed)' -f $Environment.PwshVersion } else { ' (PowerShell 7 not installed)' })
    }

    return [pscustomobject]@{
        Version     = $(if ($isDev) { 'dev' } else { [string]$script:ModuleVersion })
        Maturity    = $script:ModuleMaturity
        VersionText = $versionText
        Description = 'Browse a folder of scripts in a GitHub repo, a network share or on disk, read them with syntax highlighting, and run one in a new PowerShell window with a single click. Runs on Windows PowerShell 5.1 and PowerShell 7.'
        Author      = $author
        Copyright   = $copyright
        ProjectUri  = $projectUri
        ReleaseUri  = $releaseUri
        IssuesUri   = $projectUri + '/issues'
        LicenseUri  = $licenseUri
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
    Add-ScriptHubInfoRow -Grid $grid -Label 'Release notes' -Value $(if ($info.Version -eq 'dev') { 'All releases' } else { 'What''s new in ' + $info.Version }) -Url $info.ReleaseUri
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
    $dialog.FindName('BtnAboutClose').Add_Click({ [System.Windows.Window]::GetWindow($this).Close() })
    $null = $dialog.ShowDialog()
}
