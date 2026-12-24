# Main window: load XAML, wire handlers, show modally.
# Event handlers use $script:UI (module scope) rather than closures: GetNewClosure() would detach them
# from the module and hide its private functions.

function Show-ScriptHubWindow {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][pscustomobject]$Source,
        [Parameter(Mandatory = $true)][pscustomobject]$Tree,
        [Parameter(Mandatory = $true)][hashtable]$Settings
    )

    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml

    $window = Import-ScriptHubXaml -Path (Join-Path $script:ModuleRoot 'UI\MainWindow.xaml')
    $theme = Resolve-ScriptHubTheme -Theme ([string]$Settings.Theme)
    Initialize-ScriptHubResourceDictionary -Window $window -Theme $theme

    $ui = @{
        Window      = $window
        Source      = $Source
        Tree        = $Tree
        Settings    = $Settings
        Theme       = $theme
        Environment = Get-ScriptHubEnvironment
        Current     = $null      # file shown in the viewer (see Viewer.ps1)
        ViewId      = 0          # bumps on every selection; stale deferred renders are dropped
        DocCache    = New-Object System.Collections.Specialized.OrderedDictionary
        MarkdownMode = $(if ([string]$Settings.MarkdownMode -eq 'Preview') { 'Preview' } else { 'Source' })
        SuppressModeEvents = $false
        MetaCache   = @{}        # path|stamp -> script metadata (RunPanel.ps1)
        FormState   = @{}        # relative path -> @{ Set; Values } for this session
        ParamControls = New-Object System.Collections.Generic.List[object]
        CurrentMeta = $null
        RunDefaults = $null
        SuppressRunEvents = $false
        SkipRunConfirm = $false  # "Don't ask again for this session"
        ParamExpanded = $true
        BadgeQueue  = New-Object 'System.Collections.Generic.Queue[object]'
        BadgeScanScheduled = $false
    }
    $names = @(
        'BtnTheme', 'TxtThemeGlyph', 'TxtSource', 'BtnRefresh', 'ColTree', 'TxtTreeHeader', 'TreeFiles', 'TxtTreeEmpty',
        'TxtFilePath', 'TxtFileSize', 'TxtFileNotice', 'MdModeHost', 'RbSource', 'RbPreview', 'BtnCopy',
        'CodeView', 'RtbGutter', 'RtbCode', 'TxtCode', 'MdPreview', 'TxtViewerMessage', 'Toast', 'TxtToast',
        'MetaRow', 'PnlBadges', 'TxtSynopsis', 'RunBar', 'BtnRun', 'RunOptions', 'RbShellPwsh', 'RbShellWinPS', 'ChkElevated',
        'TxtRunStatus', 'ParamHost', 'BtnParamToggle', 'TxtParamChevron', 'TxtParamHeader', 'ParamSetHost', 'CmbParamSet',
        'ParamScroll', 'GridParams',
        'TxtStatusCount', 'TxtStatusSource', 'TxtStatusVersion', 'TxtStatusShell', 'TxtStatusElevated'
    )
    foreach ($name in $names) {
        $element = $window.FindName($name)
        if ($null -eq $element) { throw "MainWindow.xaml is missing the element '$name'." }
        $ui[$name] = $element
    }
    $script:UI = $ui

    Restore-ScriptHubWindowPlacement
    Sync-ScriptHubThemeButton
    $ui.TxtSource.Text = $Source.Label
    $ui.TxtStatusSource.Text = 'Local: ' + $Source.Label
    $ui.TxtStatusVersion.Text = Get-ScriptHubVersionLabel
    $ui.TxtStatusShell.Text = $ui.Environment.ShellLabel
    $elevatedText = if ($ui.Environment.IsSystem) { 'SYSTEM' } elseif ($ui.Environment.IsElevated) { 'Yes' } else { 'No' }
    $ui.TxtStatusElevated.Text = 'Elevated: ' + $elevatedText
    Sync-ScriptHubTreeView

    # In .NET event handlers PowerShell sets $this = sender and $_ = event args.
    $ui.TreeFiles.Add_SelectedItemChanged({
            $evt = $_
            try { Show-ScriptHubFile -Node $evt.NewValue } catch { Show-ScriptHubUiError -ErrorRecord $_ }
        })
    $ui.BtnRefresh.Add_Click({
            try { Invoke-ScriptHubRefresh } catch { Show-ScriptHubUiError -ErrorRecord $_ }
        })
    $ui.BtnTheme.Add_Click({
            try { Invoke-ScriptHubThemeToggle } catch { Show-ScriptHubUiError -ErrorRecord $_ }
        })
    $ui.BtnCopy.Add_Click({
            try { Copy-ScriptHubCurrentFile } catch { Show-ScriptHubUiError -ErrorRecord $_ }
        })
    $ui.RbSource.Add_Checked({
            try { Switch-ScriptHubMarkdownMode -Mode 'Source' } catch { Show-ScriptHubUiError -ErrorRecord $_ }
        })
    $ui.RbPreview.Add_Checked({
            try { Switch-ScriptHubMarkdownMode -Mode 'Preview' } catch { Show-ScriptHubUiError -ErrorRecord $_ }
        })

    $ui.BtnRun.Add_Click({
            try { Invoke-ScriptHubRunCommand } catch { Show-ScriptHubUiError -ErrorRecord $_ }
        })
    $ui.RbShellPwsh.Add_Checked({
            try { Select-ScriptHubRunShell -Shell 'pwsh' } catch { Show-ScriptHubUiError -ErrorRecord $_ }
        })
    $ui.RbShellWinPS.Add_Checked({
            try { Select-ScriptHubRunShell -Shell 'powershell' } catch { Show-ScriptHubUiError -ErrorRecord $_ }
        })
    $ui.BtnParamToggle.Add_Click({
            try { Switch-ScriptHubParamPanel } catch { Show-ScriptHubUiError -ErrorRecord $_ }
        })
    $ui.CmbParamSet.Add_SelectionChanged({
            try { Switch-ScriptHubParameterSet } catch { Show-ScriptHubUiError -ErrorRecord $_ }
        })

    # Keep the line-number gutter scrolled with the code.
    $ui.RtbCode.AddHandler([System.Windows.Controls.ScrollViewer]::ScrollChangedEvent, [System.Windows.Controls.ScrollChangedEventHandler] {
            $script:UI.RtbGutter.ScrollToVerticalOffset($args[1].VerticalOffset)
        })

    $toastTimer = New-Object System.Windows.Threading.DispatcherTimer
    $toastTimer.Interval = [TimeSpan]::FromMilliseconds(1600)
    $toastTimer.Add_Tick({
            $script:UI.ToastTimer.Stop()
            $script:UI.Toast.Visibility = [System.Windows.Visibility]::Collapsed
        })
    $ui.ToastTimer = $toastTimer

    $window.Add_PreviewKeyDown({
            $evt = $_
            try {
                $ctrl = ([System.Windows.Input.Keyboard]::Modifiers -eq [System.Windows.Input.ModifierKeys]::Control)
                if ($evt.Key -eq [System.Windows.Input.Key]::F5) {
                    Invoke-ScriptHubRefresh
                    $evt.Handled = $true
                }
                elseif ($ctrl -and $evt.Key -eq [System.Windows.Input.Key]::Enter) {
                    Invoke-ScriptHubRunCommand
                    $evt.Handled = $true
                }
                elseif ($ctrl -and $evt.Key -eq [System.Windows.Input.Key]::C) {
                    if (Copy-ScriptHubCurrentFile -OnlyWithoutSelection) { $evt.Handled = $true }
                }
            }
            catch { Show-ScriptHubUiError -ErrorRecord $_ }
        })
    $window.Add_Closing({
            try { Save-ScriptHubWindowPlacement } catch { Write-Verbose "Could not record window bounds: $($_.Exception.Message)" }
        })

    try {
        $null = $window.ShowDialog()
    }
    finally {
        $script:UI = $null
    }
}

function Sync-ScriptHubTreeView {
    [CmdletBinding()]
    param()

    $ui = $script:UI
    $tree = $ui.Tree
    $scripts = @(Add-ScriptHubTreeBadgeSlot -Tree $tree)   # before binding, so badges can appear later
    $ui.TreeFiles.ItemsSource = $tree.Children
    Invoke-ScriptHubBadgeScan -Nodes $scripts
    $ui.TxtTreeHeader.Text = $tree.Name.ToUpperInvariant()

    if ($tree.FileCount -eq 0) {
        $ui.TxtTreeEmpty.Text = 'No matching files in this folder.'
        $ui.TxtTreeEmpty.Visibility = [System.Windows.Visibility]::Visible
    }
    else {
        $ui.TxtTreeEmpty.Visibility = [System.Windows.Visibility]::Collapsed
    }

    $scriptCount = @(Get-ScriptTreeNode -Tree $tree -FilesOnly | Where-Object { $_.Extension -eq '.ps1' }).Count
    $noun = if ($scriptCount -eq 1) { 'script' } else { 'scripts' }
    $ui.TxtStatusCount.Text = '{0} {1} ({2} files)' -f $scriptCount, $noun, $tree.FileCount
}

function Invoke-ScriptHubRefresh {
    [CmdletBinding()]
    param()

    $ui = $script:UI
    $ui.Tree = Get-ScriptTree -Root $ui.Source.Root -Include $ui.Source.Include
    Sync-ScriptHubTreeView
    Show-ScriptHubFile -Node $null
}

function Invoke-ScriptHubThemeToggle {
    [CmdletBinding()]
    param()

    $ui = $script:UI
    $next = if ($ui.Theme -eq 'Dark') { 'Light' } else { 'Dark' }
    Switch-ScriptHubTheme -Window $ui.Window -Theme $next
    $ui.Theme = $next
    $ui.Settings.Theme = $next
    Sync-ScriptHubThemeButton
}

function Sync-ScriptHubThemeButton {
    [CmdletBinding()]
    param()

    $ui = $script:UI
    if ($ui.Theme -eq 'Dark') {
        $ui.TxtThemeGlyph.Text = [string][char]0xE706   # sun: switch to light
        $ui.BtnTheme.ToolTip = 'Switch to light theme'
    }
    else {
        $ui.TxtThemeGlyph.Text = [string][char]0xE708   # moon: switch to dark
        $ui.BtnTheme.ToolTip = 'Switch to dark theme'
    }
}

function Restore-ScriptHubWindowPlacement {
    [CmdletBinding()]
    param()

    $ui = $script:UI
    $window = $ui.Window
    $s = $ui.Settings

    $width = ConvertTo-ScriptHubDouble -Value $s.WindowWidth
    $height = ConvertTo-ScriptHubDouble -Value $s.WindowHeight
    if ($width -ge $window.MinWidth) { $window.Width = $width }
    if ($height -ge $window.MinHeight) { $window.Height = $height }

    # Only restore the position if the window would still be visible on the current monitors.
    $left = ConvertTo-ScriptHubDouble -Value $s.WindowLeft
    $top = ConvertTo-ScriptHubDouble -Value $s.WindowTop
    if ($null -ne $left -and $null -ne $top) {
        $vsLeft = [System.Windows.SystemParameters]::VirtualScreenLeft
        $vsTop = [System.Windows.SystemParameters]::VirtualScreenTop
        $vsRight = $vsLeft + [System.Windows.SystemParameters]::VirtualScreenWidth
        $vsBottom = $vsTop + [System.Windows.SystemParameters]::VirtualScreenHeight
        if ($left -ge $vsLeft -and $top -ge $vsTop -and ($left + 100) -le $vsRight -and ($top + 50) -le $vsBottom) {
            $window.WindowStartupLocation = [System.Windows.WindowStartupLocation]::Manual
            $window.Left = $left
            $window.Top = $top
        }
    }
    if ([string]$s.WindowState -eq 'Maximized') {
        $window.WindowState = [System.Windows.WindowState]::Maximized
    }

    $treeWidth = ConvertTo-ScriptHubDouble -Value $s.TreeWidth
    if ($null -ne $treeWidth -and $treeWidth -ge 200 -and $treeWidth -le 1200) {
        $ui.ColTree.Width = New-Object System.Windows.GridLength -ArgumentList $treeWidth
    }
}

function Save-ScriptHubWindowPlacement {
    [CmdletBinding()]
    param()

    $ui = $script:UI
    $window = $ui.Window
    $s = $ui.Settings

    $bounds = $window.RestoreBounds
    if ($window.WindowState -eq [System.Windows.WindowState]::Normal -or $bounds.IsEmpty) {
        $s.WindowLeft = [Math]::Round($window.Left)
        $s.WindowTop = [Math]::Round($window.Top)
        $s.WindowWidth = [Math]::Round($window.ActualWidth)
        $s.WindowHeight = [Math]::Round($window.ActualHeight)
    }
    else {
        $s.WindowLeft = [Math]::Round($bounds.Left)
        $s.WindowTop = [Math]::Round($bounds.Top)
        $s.WindowWidth = [Math]::Round($bounds.Width)
        $s.WindowHeight = [Math]::Round($bounds.Height)
    }
    $s.WindowState = if ($window.WindowState -eq [System.Windows.WindowState]::Maximized) { 'Maximized' } else { 'Normal' }
    $s.TreeWidth = [Math]::Round($ui.ColTree.ActualWidth)
}

function ConvertTo-ScriptHubDouble {
    # Returns [double] or $null for missing/invalid values (settings.json may be hand-edited).
    [CmdletBinding()]
    param($Value)

    if ($null -eq $Value) { return $null }
    $parsed = 0.0
    if ([double]::TryParse([string]$Value, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$parsed)) {
        if (-not [double]::IsNaN($parsed) -and -not [double]::IsInfinity($parsed)) { return $parsed }
    }
    return $null
}

function Show-ScriptHubUiError {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][System.Management.Automation.ErrorRecord]$ErrorRecord)

    Write-Warning ('ScriptHub: {0}' -f $ErrorRecord.Exception.Message)
    $owner = $null
    if ($script:UI) { $owner = $script:UI.Window }
    $message = $ErrorRecord.Exception.Message
    if ($owner) {
        $null = [System.Windows.MessageBox]::Show($owner, $message, 'ScriptHub', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Warning)
    }
    else {
        $null = [System.Windows.MessageBox]::Show($message, 'ScriptHub', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Warning)
    }
}
