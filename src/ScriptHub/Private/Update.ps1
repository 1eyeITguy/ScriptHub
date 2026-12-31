# Update window (the banner's Update button). It shows and copies the commands; ScriptHub installs nothing itself.
# The commands are built WPF-free. Only Install-Module, Update-Module and Uninstall-Module are used.

function Get-ScriptHubModuleInstall {
    # How a module folder was installed: @{ Version; ByInstallModule }. Install-Module and Install-PSResource both
    # leave a PSGetModuleInfo.xml, but Update-Module and Uninstall-Module only accept copies from Install-Module.
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param([Parameter(Mandatory = $true)][string]$Path)

    $text = ''
    try { $text = [System.IO.File]::ReadAllText((Join-Path $Path 'PSGetModuleInfo.xml')) }
    catch { Write-Verbose "No install information: $($_.Exception.Message)" }
    return [pscustomobject]@{
        Version         = [regex]::Match($text, '<S N="Version">([^<]+)</S>').Groups[1].Value
        ByInstallModule = ($text.Contains('N="PackageManagementProvider"') -and -not $text.Contains('<T>Microsoft.PowerShell.PSResourceGet.'))
    }
}

function Get-ScriptHubStartCommand {
    # The Start-ScriptHub line that opens the same scripts again. Never contains the token.
    [CmdletBinding()]
    [OutputType([string])]
    param([AllowNull()][hashtable]$SourceArguments, [switch]$ClearCacheOnExit)

    $line = 'Start-ScriptHub'
    if ($null -eq $SourceArguments) { return $line }
    foreach ($name in 'Owner', 'Repo', 'Ref', 'LocalPath', 'Path', 'Include') {
        $values = @($SourceArguments[$name] | Where-Object { $_ })
        if ($values.Count -eq 0) { continue }
        $quoted = foreach ($value in $values) {
            if ($value -match '^[A-Za-z0-9][A-Za-z0-9._/-]*$') { $value }
            else { "'" + [System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent($value) + "'" }
        }
        $line += ' -{0} {1}' -f $name, (@($quoted) -join ', ')
    }
    if ($ClearCacheOnExit) { $line += ' -ClearCacheOnExit' }
    return $line
}

function Get-ScriptHubUpdatePlan {
    # Commands that update an installed copy to Version: @{ Commands; Cleanup; Start; OldVersions; Replaces; AllUsers }.
    # - The exact version, so a stable user can't get a pre-release, and a failed update can be recognized.
    # - -Force: no prompts, which would swallow the next pasted line.
    # - X.Y.Z-beta1, -beta2 and X.Y.Z share the folder X.Y.Z, so those replace each other. Other versions are
    #   installed side by side; Cleanup removes them, but only once the new version is really there.
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)][ValidatePattern('^\d+\.\d+\.\d+(-[a-z]+\d+)?$')][string]$Version,
        [string]$ModuleRoot = $script:ModuleRoot,
        [string]$CurrentVersion = $script:ModuleVersionText,
        [string]$StartCommand = 'Start-ScriptHub'
    )

    $core = ($Version -split '-')[0]
    $prerelease = $(if ($Version.Contains('-')) { ' -AllowPrerelease' } else { '' })
    $allUsers = $false
    foreach ($folder in @($env:ProgramFiles, ${env:ProgramFiles(x86)})) {
        if ($folder -and $ModuleRoot.StartsWith($folder.TrimEnd('\') + '\', [System.StringComparison]::OrdinalIgnoreCase)) { $allUsers = $true }
    }

    if ((Get-ScriptHubModuleInstall -Path $ModuleRoot).ByInstallModule) {
        $update = 'Update-Module ScriptHub -RequiredVersion {0}{1} -Force' -f $Version, $prerelease
    }
    else {
        $update = 'Install-Module ScriptHub -RequiredVersion {0}{1} -Scope {2} -Force' -f $Version, $prerelease, $(if ($allUsers) { 'AllUsers' } else { 'CurrentUser' })
    }

    # Installed copies are in <modules>\ScriptHub\<X.Y.Z>.
    $old = @()
    $parent = Split-Path -Parent $ModuleRoot
    if ((Split-Path -Leaf $parent) -eq 'ScriptHub') {
        $old = @(Get-ChildItem -LiteralPath $parent -Directory -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -match '^\d+\.\d+\.\d+$' -and [version]$_.Name -lt [version]$core } |
                Sort-Object { [version]$_.Name } |
                ForEach-Object { Get-ScriptHubModuleInstall -Path $_.FullName } |
                Where-Object { $_.ByInstallModule -and $_.Version -match '^\d+\.\d+\.\d+(-[A-Za-z0-9]+)?$' } |
                ForEach-Object { $_.Version })
    }
    $cleanup = ''
    if ($old.Count -gt 0) {
        $lines = foreach ($item in $old) { '    Uninstall-Module ScriptHub -RequiredVersion {0}{1} -Force' -f $item, $(if ($item.Contains('-')) { ' -AllowPrerelease' } else { '' }) }
        $cleanup = @(
            'if (Get-InstalledModule ScriptHub -RequiredVersion {0}{1} -ErrorAction SilentlyContinue) {{' -f $Version, $prerelease
            $lines
            '}'
        ) -join [Environment]::NewLine
    }

    return [pscustomobject]@{
        Commands    = ('Remove-Module ScriptHub -ErrorAction SilentlyContinue', $update) -join [Environment]::NewLine
        Cleanup     = $cleanup
        Start       = $StartCommand
        OldVersions = [string[]]$old
        Replaces    = $(if (($CurrentVersion -split '-')[0] -eq $core) { $CurrentVersion } else { '' })
        AllUsers    = $allUsers
    }
}

function Join-ScriptHubUpdatePlan {
    # The text to paste, ending with a line break so the last command runs too.
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory = $true)][pscustomobject]$Plan, [switch]$RemoveOld)

    $parts = @($Plan.Commands)
    if ($RemoveOld -and $Plan.Cleanup) { $parts += $Plan.Cleanup }
    $parts += $Plan.Start
    return (($parts -join [Environment]::NewLine) + [Environment]::NewLine)
}

function Sync-ScriptHubUpdateWindow {
    # Shows the commands for the current choice and copies them.
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][System.Windows.Window]$Dialog)

    $text = Join-ScriptHubUpdatePlan -Plan $Dialog.Tag -RemoveOld:($Dialog.FindName('ChkUpdateCleanup').IsChecked -eq $true)
    $Dialog.FindName('TxtUpdateCommands').Text = $text.TrimEnd()
    $status = $Dialog.FindName('TxtUpdateCopied')
    try {
        [System.Windows.Clipboard]::SetText($text)
        $status.Text = 'Copied to your clipboard'
    }
    catch {
        Write-Verbose "Could not copy: $($_.Exception.Message)"
        $status.Text = 'Could not copy. Select the commands and press Ctrl+C.'
    }
}

function New-ScriptHubUpdateWindow {
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Creates a window object only.')]
    param(
        [Parameter(Mandatory = $true)][pscustomobject]$Plan,
        [Parameter(Mandatory = $true)][string]$Version,
        [Parameter(Mandatory = $true)][string]$Theme,
        [string]$CurrentVersion = $script:ModuleVersionText,
        [string]$Edition = $PSVersionTable.PSEdition,
        [switch]$TokenNeeded
    )

    $dialog = Import-ScriptHubXaml -Path (Join-Path $script:ModuleRoot 'UI\Update.xaml')
    Initialize-ScriptHubResourceDictionary -Window $dialog -Theme $Theme
    $dialog.Tag = $Plan

    $dialog.FindName('TxtUpdateTitle').Text = 'Update to ScriptHub {0}' -f $Version
    $dialog.FindName('TxtUpdateSubtitle').Text = $(if ($Plan.Replaces) { 'Replaces {0}.' -f $Plan.Replaces } else { 'You have {0}. It stays installed unless you remove it below.' -f $CurrentVersion })
    # 5.1 and 7 have separate module folders, so it has to be the same PowerShell.
    $shell = $(if ($Edition -eq 'Core') { 'PowerShell 7' } else { 'Windows PowerShell' })
    if ($Plan.AllUsers) { $shell += ' (as administrator: ScriptHub is installed for all users)' }
    $dialog.FindName('TxtUpdateStep2').Text = 'Paste the commands into {0} and press Enter.' -f $shell
    $notes = @('If PowerShell says it can''t find this version, the PowerShell Gallery doesn''t have it yet. Try again later.')
    if ($TokenNeeded) { $notes = @('Add -Token to the Start-ScriptHub line: ScriptHub never copies your token.') + $notes }
    $dialog.FindName('TxtUpdateNote').Text = $notes -join [Environment]::NewLine

    $check = $dialog.FindName('ChkUpdateCleanup')
    if ($Plan.OldVersions.Count -gt 0) {
        $check.Content.Text = 'Also remove older versions once the update has worked: {0}' -f ($Plan.OldVersions -join ', ')
        $check.Visibility = [System.Windows.Visibility]::Visible
    }
    return $dialog
}

function Show-ScriptHubUpdateWindow {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Version)

    $ui = $script:UI
    $start = Get-ScriptHubStartCommand -SourceArguments $ui.SourceArguments -ClearCacheOnExit:$ui.ClearCacheOnExit
    $token = ''
    if ($ui.SourceArguments) { $token = [string]$ui.SourceArguments['Token'] }
    $dialog = New-ScriptHubUpdateWindow -Plan (Get-ScriptHubUpdatePlan -Version $Version -StartCommand $start) -Version $Version -Theme $ui.Theme -TokenNeeded:($token -and $token -ne $env:GITHUB_TOKEN)
    $dialog.Owner = $ui.Window

    $sync = { try { Sync-ScriptHubUpdateWindow -Dialog ([System.Windows.Window]::GetWindow($this)) } catch { Write-Verbose "Could not show the commands: $($_.Exception.Message)" } }
    $dialog.FindName('ChkUpdateCleanup').Add_Click($sync)
    $dialog.FindName('BtnUpdateCopy').Add_Click($sync)
    $dialog.FindName('BtnUpdateExit').Add_Click({ [System.Windows.Window]::GetWindow($this).DialogResult = $true })
    Sync-ScriptHubUpdateWindow -Dialog $dialog
    # Closing the main window asks about unsaved edits first.
    if ($dialog.ShowDialog() -eq $true) { $ui.Window.Close() }
}
