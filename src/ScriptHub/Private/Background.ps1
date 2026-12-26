# Background work for the window (SPEC 5, 16.5): downloads and the update check run in a separate runspace
# so the UI thread keeps painting. The runspace imports this module by path and calls private functions
# through the module's scope. Results come back as live objects (same process, no serialization).

function Start-ScriptHubBackgroundJob {
    # Runs Command (a private function name) with Arguments in a new runspace. Returns a job object.
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Starts an in-process runspace only.')]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)][string]$Command,
        [hashtable]$Arguments = @{}
    )

    $sessionState = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
    if ($env:OS -eq 'Windows_NT') { $sessionState.ExecutionPolicy = [Microsoft.PowerShell.ExecutionPolicy]::Bypass }
    $runspace = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace($sessionState)
    $runspace.Open()
    $ps = [System.Management.Automation.PowerShell]::Create()
    $ps.Runspace = $runspace
    $script = @'
param($ModulePath, $Command, $Arguments)
$ErrorActionPreference = 'Stop'
try {
    $module = Import-Module -Name $ModulePath -Force -PassThru
    $value = & $module { param($c, $a) & $c @a } $Command $Arguments
    [pscustomobject]@{ Value = $value; Error = $null }
}
catch {
    [pscustomobject]@{ Value = $null; Error = $_.Exception }
}
'@
    $null = $ps.AddScript($script).AddArgument((Join-Path -Path $script:ModuleRoot -ChildPath 'ScriptHub.psd1')).AddArgument($Command).AddArgument($Arguments)
    $handle = $ps.BeginInvoke()
    return [pscustomobject]@{ PowerShell = $ps; Runspace = $runspace; Handle = $handle; Abandoned = $false }
}

function Receive-ScriptHubBackgroundJob {
    # Waits for the job and returns @{ Value; Error (an Exception or $null) }. Disposes the runspace.
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param([Parameter(Mandatory = $true)][pscustomobject]$Job)

    try {
        $output = @($Job.PowerShell.EndInvoke($Job.Handle))
        foreach ($item in $output) {
            if ($item -and $item.PSObject.Properties['Error'] -and $item.PSObject.Properties['Value']) { return $item }
        }
        return [pscustomobject]@{ Value = $null; Error = (New-Object System.InvalidOperationException -ArgumentList 'The background task returned nothing.') }
    }
    catch {
        return [pscustomobject]@{ Value = $null; Error = $_.Exception }
    }
    finally {
        $Job.PowerShell.Dispose()
        $Job.Runspace.Dispose()
    }
}

function Stop-ScriptHubBackgroundJob {
    # Cancel: stops the pipeline without blocking the UI (a network read may take a while to notice).
    [CmdletBinding(SupportsShouldProcess = $true)]
    param([Parameter(Mandatory = $true)][pscustomobject]$Job)

    if (-not $PSCmdlet.ShouldProcess('background task', 'Stop')) { return }
    $Job.Abandoned = $true
    try { $null = $Job.PowerShell.BeginStop($null, $null) } catch { Write-Verbose "Could not stop the background task: $($_.Exception.Message)" }
}

function Format-ScriptHubByteSize {
    [CmdletBinding()]
    [OutputType([string])]
    param([long]$Bytes)

    if ($Bytes -ge 1MB) { return ('{0:N1} MB' -f ($Bytes / 1MB)) }
    if ($Bytes -ge 1KB) { return ('{0:N0} KB' -f ($Bytes / 1KB)) }
    return ('{0} bytes' -f $Bytes)
}

function Get-ScriptHubProgressText {
    # "Downloading main... 1.2 MB of 3.4 MB" from the shared progress table.
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory = $true)][hashtable]$Progress)

    $stage = [string]$Progress['Stage']
    if ($stage -eq 'Downloading') {
        $text = 'Downloading'
        if ($Progress['Ref']) { $text += ' ' + [string]$Progress['Ref'] }
        $bytes = [long]$Progress['Bytes']
        $total = [long]$Progress['Total']
        if ($bytes -gt 0 -and $total -gt 0) { $text += ('... {0} of {1}' -f (Format-ScriptHubByteSize -Bytes $bytes), (Format-ScriptHubByteSize -Bytes $total)) }
        elseif ($bytes -gt 0) { $text += ('... {0}' -f (Format-ScriptHubByteSize -Bytes $bytes)) }
        else { $text += '...' }
        return $text
    }
    if ($stage -eq 'Extracting') { return 'Unpacking...' }
    return 'Connecting to GitHub...'
}

function Start-ScriptHubSourceJob {
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Starts an in-process runspace only.')]
    param([Parameter(Mandatory = $true)][hashtable]$State)

    $State.Progress = [hashtable]::Synchronized(@{ Stage = 'Connecting'; Bytes = [long]0; Total = [long]-1; Ref = '' })
    $arguments = @{}
    foreach ($key in $State.SourceArguments.Keys) { $arguments[$key] = $State.SourceArguments[$key] }
    $arguments['Progress'] = $State.Progress
    $State.Job = Start-ScriptHubBackgroundJob -Command 'Get-ScriptHubSource' -Arguments $arguments
    $State.Started = [datetime]::UtcNow
}

function Invoke-ScriptHubSourceLoad {
    # GitHub source with a loading window (owned by Owner when given). Returns the source, or $null when the user
    # cancelled. With -AllowRetry a failure shows the reason in the window with Retry / Close (Close returns $null);
    # without it the error is thrown.
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)][hashtable]$SourceArguments,
        [Parameter(Mandatory = $true)][string]$Theme,
        $Owner,
        [switch]$AllowRetry
    )

    $window = Import-ScriptHubXaml -Path (Join-Path -Path $script:ModuleRoot -ChildPath 'UI\Loading.xaml')
    Initialize-ScriptHubResourceDictionary -Window $window -Theme $Theme
    if ($Owner) {
        $window.Owner = $Owner
        $window.WindowStartupLocation = [System.Windows.WindowStartupLocation]::CenterOwner
        $window.ShowInTaskbar = $false
    }
    $label = '{0}/{1}' -f $SourceArguments['Owner'], $SourceArguments['Repo']
    $window.FindName('TxtLoadingTitle').Text = $label
    $window.Title = 'ScriptHub - ' + $label

    # State the handlers share (module scope: no closures, see Show-ScriptHubWindow.ps1).
    $state = @{
        Window = $window; SourceArguments = $SourceArguments; AllowRetry = [bool]$AllowRetry
        Job = $null; Progress = $null; Started = [datetime]::UtcNow
        Result = $null; Error = $null; Done = $false; Cancelled = $false
        Showing = $false; Frame = (New-Object System.Windows.Threading.DispatcherFrame)
    }
    $script:LoadState = $state
    Start-ScriptHubSourceJob -State $state

    $timer = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(100)
    $timer.Add_Tick({
            try { Sync-ScriptHubSourceLoad } catch { Write-Verbose "Loading window update failed: $($_.Exception.Message)" }
        })
    $window.FindName('BtnLoadingCancel').Add_Click({
            $script:LoadState.Cancelled = $true
            [System.Windows.Window]::GetWindow($this).DialogResult = $false
        })
    $window.FindName('BtnLoadingRetry').Add_Click({
            try { Switch-ScriptHubLoadingState -Failed $false; Start-ScriptHubSourceJob -State $script:LoadState } catch { Write-Verbose "Retry failed: $($_.Exception.Message)" }
        })
    $window.Add_Closing({
            # Closing with the X button counts as Cancel.
            if (-not $script:LoadState.Done) { $script:LoadState.Cancelled = $true }
        })

    try {
        $timer.Start()
        # Quick loads (cached ref, fast network) finish before the window would appear: wait up to 400 ms first.
        [System.Windows.Threading.Dispatcher]::PushFrame($state.Frame)
        $finished = ($state.Done -or ($state.Error -and -not $AllowRetry))
        if (-not $finished) {
            $state.Showing = $true
            $null = $window.ShowDialog()
        }
    }
    finally {
        $timer.Stop()
        $script:LoadState = $null
    }

    if ($state.Job -and -not $state.Job.Handle.IsCompleted) {
        Stop-ScriptHubBackgroundJob -Job $state.Job -Confirm:$false
        return $null
    }
    if ($state.Done) { return $state.Result }
    if ($state.Error -and -not $AllowRetry) { throw $state.Error }
    return $null
}

function Sync-ScriptHubSourceLoad {
    # Loading window timer: progress text, then success (close) or failure (error state / close).
    [CmdletBinding()]
    param()

    $state = $script:LoadState
    if ($null -eq $state -or $null -eq $state.Job) { return }
    $window = $state.Window
    if ($state.Job.Handle.IsCompleted) {
        $result = Receive-ScriptHubBackgroundJob -Job $state.Job
        $state.Job = $null
        if (-not $result.Error) {
            $state.Result = $result.Value
            $state.Done = $true
            Close-ScriptHubLoading
            return
        }
        $state.Error = $result.Error
        if (-not $state.AllowRetry) {
            Close-ScriptHubLoading
            return
        }
        $message = $result.Error.Message
        if ((Get-ScriptHubErrorKind -ErrorRecord $result.Error) -eq 'Network') {
            $message += "`n`nNo copy of this repo has been downloaded on this PC yet. Connect to the internet (in OOBE: join a Wi-Fi network) and click Retry."
        }
        $window.FindName('TxtLoadingError').Text = $message
        Switch-ScriptHubLoadingState -Failed $true
        if (-not $state.Showing) { $state.Frame.Continue = $false }   # show the error
        return
    }
    if (-not $state.Showing -and ([datetime]::UtcNow - $state.Started).TotalMilliseconds -ge 400) { $state.Frame.Continue = $false }
    $window.FindName('TxtLoadingStage').Text = Get-ScriptHubProgressText -Progress $state.Progress
    $bar = $window.FindName('PbLoading')
    $total = [long]$state.Progress['Total']
    if ($state.Progress['Stage'] -eq 'Downloading' -and $total -gt 0) {
        $bar.IsIndeterminate = $false
        $bar.Value = [Math]::Min(100, 100.0 * [long]$state.Progress['Bytes'] / $total)
    }
    else { $bar.IsIndeterminate = $true }
}

function Close-ScriptHubLoading {
    [CmdletBinding()]
    param()

    $state = $script:LoadState
    if ($state.Showing) { $state.Window.DialogResult = $state.Done }
    else { $state.Frame.Continue = $false }
}

function Switch-ScriptHubLoadingState {
    [CmdletBinding()]
    param([bool]$Failed)

    $window = $script:LoadState.Window
    $visible = [System.Windows.Visibility]::Visible
    $collapsed = [System.Windows.Visibility]::Collapsed
    $window.FindName('LoadingErrorHost').Visibility = $(if ($Failed) { $visible } else { $collapsed })
    $window.FindName('BtnLoadingRetry').Visibility = $(if ($Failed) { $visible } else { $collapsed })
    $window.FindName('PbLoading').Visibility = $(if ($Failed) { $collapsed } else { $visible })
    $window.FindName('TxtLoadingStage').Text = $(if ($Failed) { 'Could not download the scripts.' } else { 'Connecting to GitHub...' })
    $window.FindName('BtnLoadingCancel').Content = $(if ($Failed) { 'Close' } else { 'Cancel' })
    if ($Failed) { $null = $window.FindName('BtnLoadingRetry').Focus() }
}

function Start-ScriptHubUpdateCheck {
    # Starts the release check in the background (never blocks the window). Polled by Sync-ScriptHubUpdateCheck.
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Starts an in-process runspace only.')]
    param()

    $ui = $script:UI
    $copy = @{}
    foreach ($key in $ui.Settings.Keys) { $copy[$key] = $ui.Settings[$key] }
    $ui.UpdateJob = Start-ScriptHubBackgroundJob -Command 'Get-ScriptHubUpdateInfo' -Arguments @{
        Settings       = $copy
        CurrentVersion = $script:ModuleVersion
        Maturity       = $script:ModuleMaturity
        InstallKind    = (Get-ScriptHubInstallKind)
    }
    $ui.UpdateSettings = $copy

    $timer = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(250)
    $timer.Add_Tick({
            try { Sync-ScriptHubUpdateCheck } catch { Write-Verbose "Update check failed: $($_.Exception.Message)" }
        })
    $ui.UpdateTimer = $timer
    $timer.Start()
}

function Sync-ScriptHubUpdateCheck {
    [CmdletBinding()]
    param()

    $ui = $script:UI
    if ($null -eq $ui -or $null -eq $ui.UpdateJob -or -not $ui.UpdateJob.Handle.IsCompleted) { return }
    $ui.UpdateTimer.Stop()
    $result = Receive-ScriptHubBackgroundJob -Job $ui.UpdateJob
    $ui.UpdateJob = $null
    foreach ($key in 'LastUpdateCheck', 'LatestVersion', 'LatestVersionUrl', 'LatestIsPrerelease') {
        if ($ui.UpdateSettings.ContainsKey($key)) { $ui.Settings[$key] = $ui.UpdateSettings[$key] }
    }
    $info = $result.Value
    if ($null -eq $info -or $null -eq $info.PSObject.Properties['Version']) { return }
    Show-ScriptHubUpdateNotice -Info $info
}

function Show-ScriptHubUpdateNotice {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][pscustomobject]$Info)

    $ui = $script:UI
    $kind = $(if ($Info.IsPrerelease) { ' (pre-release)' } else { '' })
    $ui.TxtUpdateBanner.Text = 'ScriptHub {0}{1} is available (you have {2}). {3}' -f $Info.Version, $kind, $Info.Current, $Info.Hint
    $ui.BtnReleaseNotes.Tag = $Info.Url
    $ui.BtnReleaseNotes.Visibility = $(if ($Info.Url) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed })
    $ui.BtnSkipVersion.Tag = [string]$Info.Version
    $ui.UpdateBanner.Visibility = [System.Windows.Visibility]::Visible
}
