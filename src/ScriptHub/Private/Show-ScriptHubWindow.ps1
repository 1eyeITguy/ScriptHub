# Main window: load XAML, wire handlers, show modally.
# Event handlers use $script:UI (module scope) rather than closures: GetNewClosure() would detach them
# from the module and hide its private functions.

function Show-ScriptHubWindow {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][pscustomobject]$Source,
        [Parameter(Mandatory = $true)][pscustomobject]$Tree,
        [Parameter(Mandatory = $true)][hashtable]$Settings,

        # Get-ScriptHubSource arguments, kept for Retry / Refresh of a GitHub source.
        [hashtable]$SourceArguments,

        [switch]$NoUpdateCheck,

        # Only for the Start-ScriptHub line in the update window; Start-ScriptHub does the clearing.
        [switch]$ClearCacheOnExit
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
        Current     = $null      # file shown in the viewer (Viewer.ps1)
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
        SourceArguments = $SourceArguments
        ClearCacheOnExit = [bool]$ClearCacheOnExit
        CurrentIntegrity = $null # Get-ScriptHubIntegrity result for the selected script
        RunBlock    = ''         # repo policy reason Run is not allowed (Get-ScriptHubRunBlock)
        UpdateJob   = $null      # Background.ps1
        UpdateTimer = $null
        UpdateSettings = $null
        AboutJob    = $null      # About.ps1: Check for updates
        AboutTimer  = $null
        AboutDialog = $null
        AboutSettings = $null
    }
    $names = @(
        'BtnTheme', 'TxtThemeGlyph', 'TxtSource', 'BtnRefresh', 'ColTree', 'TxtTreeHeader', 'TreeFiles', 'TxtTreeEmpty',
        'BtnAbout', 'TxtBrandVersion', 'TxtSearch', 'BtnSearchClear', 'TglSearchContent', 'TxtSearchInfo', 'BtnFavorite', 'TxtFavoriteGlyph',
        'TxtFilePath', 'TxtFileSize', 'TxtFileNotice', 'MdModeHost', 'RbSource', 'RbPreview', 'BtnCopy',
        'CodeView', 'RtbGutter', 'RtbCode', 'TxtCode', 'MdPreview', 'TxtViewerMessage', 'Toast', 'TxtToast',
        'MetaRow', 'PnlBadges', 'TxtSynopsis', 'BtnRun', 'RunOptions', 'RbShellPwsh', 'RbShellWinPS', 'ChkElevated',
        'TxtRunStatus', 'ParamHost', 'BtnParamToggle', 'TxtParamChevron', 'TxtParamHeader', 'ParamSetHost', 'CmbParamSet',
        'ParamScroll', 'GridParams',
        'TxtStatusCount', 'TxtStatusSource', 'TxtStatusVersion', 'TxtStatusShell', 'StatusPwsh', 'TxtStatusPwsh', 'TxtStatusElevated',
        'Banner', 'TxtBanner', 'BtnBannerRetry', 'BtnBannerClose',
        'UpdateBanner', 'TxtUpdateBanner', 'BtnUpdate', 'BtnReleaseNotes', 'BtnSkipVersion', 'BtnUpdateClose', 'StatusIntegrity', 'TxtStatusIntegrity',
        'BtnMore', 'BtnFind', 'BtnEdit', 'TxtEditGlyph', 'TxtEditLabel', 'BtnVSCode', 'BtnGitHub', 'EditBanner', 'TxtEditState',
        'FindBar', 'TxtFind', 'TglFindCase', 'TglFindWord', 'TglFindRegex', 'TxtFindCount', 'BtnFindPrev', 'BtnFindNext', 'BtnFindClose', 'FindLayer'
    )
    foreach ($name in $names) {
        $element = $window.FindName($name)
        if ($null -eq $element) { throw "MainWindow.xaml is missing the element '$name'." }
        $ui[$name] = $element
    }
    $script:UI = $ui
    Initialize-ScriptHubTreeView
    Initialize-ScriptHubEditor

    Restore-ScriptHubWindowPlacement
    Sync-ScriptHubThemeButton
    Sync-ScriptHubSourceDisplay
    $ui.TxtStatusVersion.Text = Get-ScriptHubVersionLabel
    $ui.TxtBrandVersion.Text = Get-ScriptHubVersionLabel -Short
    $ui.BtnAbout.Add_Click({ try { Show-ScriptHubAbout } catch { Show-ScriptHubUiError -ErrorRecord $_ } })
    $ui.TxtBrandVersion.Add_MouseLeftButtonUp({ try { Show-ScriptHubAbout } catch { Show-ScriptHubUiError -ErrorRecord $_ } })
    $ui.TxtStatusShell.Text = $ui.Environment.ShellLabel
    Sync-ScriptHubPwshDisplay
    $elevatedText = if ($ui.Environment.IsSystem) { 'SYSTEM' } elseif ($ui.Environment.IsElevated) { 'Yes' } else { 'No' }
    $ui.TxtStatusElevated.Text = 'Elevated: ' + $elevatedText
    Sync-ScriptHubTreeView

    # In .NET event handlers PowerShell sets $this = sender and $_ = event args.
    $ui.TreeFiles.Add_SelectedItemChanged({
            $evt = $_
            try {
                if ($script:UI.SuppressTreeSelection) { return }   # tree rebuilt (search, favorites); the viewer stays
                if (-not (Confirm-ScriptHubDiscardEdit)) {
                    # Keep the edited file: put the selection back once this event is over.
                    $null = $script:UI.Window.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Input, [Action] {
                            $ui = $script:UI
                            $ui.SuppressTreeSelection = $true
                            try { $null = Select-ScriptHubTreeItem -RelativePath $ui.Current.Node.RelativePath } finally { $ui.SuppressTreeSelection = $false }
                        })
                    return
                }
                $node = $evt.NewValue
                $script:UI.FindPrefill = $true   # a content search result opens with Find filled in
                if ($node -and $node.PSObject.Properties['Node'] -and $node.Node) { $node = $node.Node }   # display node -> data node
                Show-ScriptHubFile -Node $node
            }
            catch { Show-ScriptHubUiError -ErrorRecord $_ }
        })
    $ui.BtnFavorite.Add_Click({
            try { Switch-ScriptHubFavorite } catch { Show-ScriptHubUiError -ErrorRecord $_ }
        })
    $ui.BtnRefresh.Add_Click({
            try { Invoke-ScriptHubRefresh } catch { Show-ScriptHubUiError -ErrorRecord $_ }
        })
    $ui.BtnBannerRetry.Add_Click({
            try { Invoke-ScriptHubReload } catch { Show-ScriptHubUiError -ErrorRecord $_ }
        })
    $ui.BtnBannerClose.Add_Click({
            $script:UI.Banner.Visibility = [System.Windows.Visibility]::Collapsed
        })
    $ui.BtnUpdate.Add_Click({
            try { Show-ScriptHubUpdateWindow -Version ([string]$this.Tag) } catch { Show-ScriptHubUiError -ErrorRecord $_ }
        })
    $ui.BtnReleaseNotes.Add_Click({
            try { Open-ScriptHubLink -Url ([string]$this.Tag) } catch { Show-ScriptHubUiError -ErrorRecord $_ }
        })
    $ui.BtnSkipVersion.Add_Click({
            $script:UI.Settings.SkippedVersion = [string]$this.Tag
            $script:UI.UpdateBanner.Visibility = [System.Windows.Visibility]::Collapsed
        })
    $ui.BtnUpdateClose.Add_Click({
            $script:UI.UpdateBanner.Visibility = [System.Windows.Visibility]::Collapsed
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
    # Keep the find highlights on their text.
    $ui.RtbCode.AddHandler([System.Windows.Controls.ScrollViewer]::ScrollChangedEvent, [System.Windows.Controls.ScrollChangedEventHandler] {
            $script:UI.RtbGutter.ScrollToVerticalOffset($args[1].VerticalOffset)
            if ($script:UI.FindStarts.Length -gt 0) {
                try { Sync-ScriptHubFindLayer } catch { Write-Verbose "Could not draw the find highlights: $($_.Exception.Message)" }
            }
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
                $modifiers = [System.Windows.Input.Keyboard]::Modifiers
                $ctrl = ($modifiers -eq [System.Windows.Input.ModifierKeys]::Control)
                $ctrlShift = ($modifiers -eq ([System.Windows.Input.ModifierKeys]::Control -bor [System.Windows.Input.ModifierKeys]::Shift))
                $none = ($modifiers -eq [System.Windows.Input.ModifierKeys]::None)
                $shift = ($modifiers -eq [System.Windows.Input.ModifierKeys]::Shift)
                if ($ctrlShift -and $evt.Key -eq [System.Windows.Input.Key]::F) {
                    $null = $script:UI.TxtSearch.Focus()
                    $script:UI.TxtSearch.SelectAll()
                    $evt.Handled = $true
                }
                elseif ($ctrl -and $evt.Key -eq [System.Windows.Input.Key]::F) {
                    Open-ScriptHubFind
                    $evt.Handled = $true
                }
                elseif ($evt.Key -eq [System.Windows.Input.Key]::F3 -and ($none -or $shift)) {
                    if (-not (Test-ScriptHubFindOpen)) { Open-ScriptHubFind }
                    else { Move-ScriptHubFindMatch -Step $(if ($shift) { -1 } else { 1 }) }
                    $evt.Handled = $true
                }
                elseif ($ctrl -and $evt.Key -eq [System.Windows.Input.Key]::E) {
                    Switch-ScriptHubEditMode
                    $evt.Handled = $true
                }
                elseif ($evt.Key -eq [System.Windows.Input.Key]::Escape -and $none -and (Test-ScriptHubFindOpen) -and -not $script:UI.TxtSearch.IsKeyboardFocusWithin) {
                    Close-ScriptHubFind
                    $evt.Handled = $true
                }
                elseif ($evt.Key -eq [System.Windows.Input.Key]::F1 -and $modifiers -eq [System.Windows.Input.ModifierKeys]::None) {
                    Show-ScriptHubAbout
                    $evt.Handled = $true
                }
                elseif ($ctrl -and $evt.Key -eq [System.Windows.Input.Key]::D) {
                    Switch-ScriptHubFavorite
                    $evt.Handled = $true
                }
                elseif ($evt.Key -eq [System.Windows.Input.Key]::Escape -and $modifiers -eq [System.Windows.Input.ModifierKeys]::None -and $script:UI.TxtSearch.Text) {
                    Clear-ScriptHubTreeSearch
                    $evt.Handled = $true
                }
                elseif ($evt.Key -eq [System.Windows.Input.Key]::F5) {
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
            $evt = $_
            try { if (-not (Confirm-ScriptHubDiscardEdit)) { $evt.Cancel = $true; return } } catch { Write-Verbose "Could not ask about edits: $($_.Exception.Message)" }
            try { Save-ScriptHubWindowPlacement } catch { Write-Verbose "Could not record window bounds: $($_.Exception.Message)" }
            try { Close-ScriptHubTreeView } catch { Write-Verbose "Could not stop the content search: $($_.Exception.Message)" }
            if ($script:UI.UpdateTimer) { $script:UI.UpdateTimer.Stop() }
            $script:UI.FindTimer.Stop()
            $script:UI.EditTimer.Stop()
        })
    # Reopen the file selected last time, once the tree has containers.
    $window.Add_Loaded({
            try { Restore-ScriptHubLastFile } catch { Write-Verbose "Could not reopen the last file: $($_.Exception.Message)" }
        })
    if (-not (Test-ScriptHubUpdateCheckDisabled -NoUpdateCheck:$NoUpdateCheck) -and $script:ModuleVersion -gt [version]'0.0.0') {
        $window.Add_ContentRendered({
                try { Start-ScriptHubUpdateCheck } catch { Write-Verbose "Update check failed: $($_.Exception.Message)" }
            })
    }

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
    $ui.ContentMatches = $null
    $ui.ContentCache.Clear()
    Sync-ScriptHubRecent
    Sync-ScriptHubTreeDisplay   # TreeView.ps1: Favorites, Recent, search filter
    Invoke-ScriptHubBadgeScan -Nodes $scripts
    $header = $tree.Name
    if ($ui.Source.Kind -eq 'GitHub' -and -not $ui.Source.SubPath) { $header = $ui.Source.Repo }   # not the cache folder's name
    $ui.TxtTreeHeader.Text = $header.ToUpperInvariant()

    $scriptCount = @(Get-ScriptTreeNode -Tree $tree -FilesOnly | Where-Object { $_.Extension -eq '.ps1' }).Count
    $noun = if ($scriptCount -eq 1) { 'script' } else { 'scripts' }
    $ui.TxtStatusCount.Text = '{0} {1} ({2} files)' -f $scriptCount, $noun, $tree.FileCount
}

function Restore-ScriptHubLastFile {
    [CmdletBinding()]
    param()

    $ui = $script:UI
    if ($ui.Current) { return }
    $path = Get-ScriptHubLastFile -Settings $ui.Settings -Source $ui.Source
    if (-not $path) { return }
    if (Select-ScriptHubTreeItem -RelativePath $path -Reveal) {
        $container = Find-ScriptHubTreeContainer -ItemsControl $ui.TreeFiles -RelativePath $path
        if ($container) { $null = $container.Focus() }
    }
}

function Invoke-ScriptHubRefresh {
    [CmdletBinding()]
    param()

    $ui = $script:UI
    if (-not (Confirm-ScriptHubDiscardEdit)) { return }
    if ($ui.Source.Kind -eq 'GitHub') {
        Invoke-ScriptHubReload
        return
    }
    $sourceArguments = $ui.SourceArguments
    if ($sourceArguments) {
        # Picks up scripthub.json / scripthub.hashes.json changes too.
        $ui.Source = Get-ScriptHubSource @sourceArguments
        Sync-ScriptHubSourceDisplay
    }
    $ui.Tree = Get-ScriptTree -Root $ui.Source.Root -Include $ui.Source.Include -Exclude $ui.Source.Exclude
    Sync-ScriptHubTreeView
    Show-ScriptHubFile -Node $null
}

function Invoke-ScriptHubReload {
    # Download the GitHub repo again (Refresh / F5 / banner Retry). Local folders just re-read.
    [CmdletBinding()]
    param()

    $ui = $script:UI
    if ($script:LoadState) { return }   # a download is already running (F5 pressed again)
    if (-not (Confirm-ScriptHubDiscardEdit)) { return }
    if ($ui.Source.Kind -ne 'GitHub' -or $null -eq $ui.SourceArguments) {
        Invoke-ScriptHubRefresh
        return
    }
    $source = $null
    try {
        $source = Invoke-ScriptHubSourceLoad -SourceArguments $ui.SourceArguments -Theme $ui.Theme -Owner $ui.Window
    }
    catch {
        $null = [System.Windows.MessageBox]::Show($ui.Window, $_.Exception.Message, 'ScriptHub',
            [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Warning)
        return
    }
    if ($null -eq $source) { return }   # cancelled
    $ui.Source = $source
    $ui.MetaCache = @{}
    $ui.DocCache.Clear()
    Sync-ScriptHubSourceDisplay
    $ui.Tree = Get-ScriptTree -Root $source.Root -Include $source.Include -Exclude $source.Exclude
    Sync-ScriptHubTreeView
    Show-ScriptHubFile -Node $null
    if ($source.Offline) { Show-ScriptHubToast -Message 'Still offline: showing the cached copy' }
    else { Show-ScriptHubToast -Message ('Downloaded {0}' -f (Get-ScriptHubSourceRefText -Source $source)) }
}

function Get-ScriptHubSourceRefText {
    # 'main (3f2a9c1)' / 'v1.2' / 'main'
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory = $true)][pscustomobject]$Source)

    if ($Source.Kind -ne 'GitHub') { return '' }
    $text = $Source.Ref
    if ($Source.ShortSha -and -not $Source.Ref.StartsWith($Source.ShortSha, [System.StringComparison]::OrdinalIgnoreCase)) {
        $text += ' (' + $Source.ShortSha + ')'
    }
    return $text
}

function Sync-ScriptHubSourceDisplay {
    # Toolbar label, window title, status bar source and the banner (offline copy / scripthub.json warnings).
    [CmdletBinding()]
    param()

    $ui = $script:UI
    $source = $ui.Source
    $title = $source.Label
    if ($source.Manifest -and $source.Manifest.Title) { $title = $source.Manifest.Title }
    $ui.Window.Title = 'ScriptHub - ' + $title

    $statusTip = $null
    if ($source.Kind -eq 'GitHub') {
        $refText = Get-ScriptHubSourceRefText -Source $source
        $ui.TxtSource.Text = $(if ($title -ne $source.Label) { '{0}  ({1} @ {2})' -f $title, $source.Label, $refText } else { '{0} @ {1}' -f $source.Label, $refText })
        $status = 'GitHub: {0} @ {1}' -f $source.Label, $refText
        if ($source.SubPath) { $status += ' /' + $source.SubPath }
        if ($source.FromCache) { $status += ' - cached copy' }
        $ui.TxtStatusSource.Text = $status
        $downloaded = ''
        if ($source.DownloadedAt) { $downloaded = $source.DownloadedAt.ToLocalTime().ToString('g') }
        $statusTip = 'Commit {0}{1}Downloaded {2}{1}{3}' -f $(if ($source.Sha) { $source.Sha } else { '(unknown)' }), "`n", $downloaded, $source.RepoRoot
    }
    else {
        $ui.TxtSource.Text = $(if ($title -ne $source.Label) { '{0}  ({1})' -f $title, $source.Label } else { $source.Label })
        $ui.TxtStatusSource.Text = 'Local: ' + $source.Root
    }
    $ui.TxtStatusSource.ToolTip = $statusTip

    $messages = New-Object System.Collections.Generic.List[string]
    $retry = $false
    if ($source.Offline) {
        $when = ''
        if ($source.DownloadedAt) { $when = ' from ' + $source.DownloadedAt.ToLocalTime().ToString('g') }
        $messages.Add(('Showing the cached copy{0} ({1}). {2}' -f $when, (Get-ScriptHubSourceRefText -Source $source), $source.Error))
        $retry = $true
    }
    foreach ($warning in @($source.Warnings)) { $messages.Add($warning) }
    if (@($source.Skipped).Count -gt 0) {
        $messages.Add(('{0} file(s) have paths too long for Windows and were not extracted, e.g. {1}' -f @($source.Skipped).Count, @($source.Skipped)[0]))
    }
    $ui.BtnBannerRetry.Visibility = $(if ($retry) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed })
    $ui.TxtBanner.Text = ($messages -join "`n")
    $ui.Banner.Visibility = $(if ($messages.Count -gt 0) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed })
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
