# Run bar, parameter form, badges and the run confirmation. WPF side.
# The decisions (defaults, value conversion, wrapper, history) live in Invoke-ScriptHubRun.ps1 (WPF-free).
# Uses $script:UI (Show-ScriptHubWindow.ps1).

$script:BadgeBrush = @{
    admin    = 'Brush.Badge.Admin'
    shell    = 'Brush.Badge.Shell'
    reboot   = 'Brush.Badge.Reboot'
    readonly = 'Brush.Badge.ReadOnly'
    tag      = 'Brush.Badge.Tag'
    verified = 'Brush.Badge.Verified'
    mismatch = 'Brush.Badge.Mismatch'
    unlisted = 'Brush.Badge.Unlisted'
}

function Get-ScriptHubIntegrityBadge {
    # Header pill for the hash check, or $null when the repo has no scripthub.hashes.json.
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param([AllowNull()][pscustomobject]$Integrity)

    if ($null -eq $Integrity) { return $null }
    if ($Integrity.Status -eq 'Verified') {
        return [pscustomobject]@{ Name = 'Verified'; Kind = 'verified'; Glyph = [string][char]0xE73E; Tooltip = 'Matches the SHA256 in scripthub.hashes.json.' }
    }
    if ($Integrity.Status -eq 'Mismatch') {
        return [pscustomobject]@{ Name = 'Hash mismatch'; Kind = 'mismatch'; Glyph = [string][char]0xE7BA
            Tooltip = ('This file does not match scripthub.hashes.json.{0}Expected {1}{0}Actual   {2}' -f "`n", $Integrity.Expected, $Integrity.Actual) }
    }
    if ($Integrity.Status -eq 'NotListed') {
        return [pscustomobject]@{ Name = 'Not listed'; Kind = 'unlisted'; Glyph = ''; Tooltip = 'This file is not listed in scripthub.hashes.json.' }
    }
    return $null
}

# ---------------------------------------------------------------- metadata cache + tree badges

function Get-ScriptHubCachedScriptInfo {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)][string]$Key,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text,
        [string]$Path
    )

    $cache = $script:UI.MetaCache
    if ($cache.ContainsKey($Key)) { return $cache[$Key] }
    $meta = Get-ScriptHubScriptInfo -Text $Text -Path $Path
    $cache[$Key] = $meta
    return $meta
}

function Add-ScriptHubTreeBadgeSlot {
    # Gives every .ps1 node an observable badge list before the tree is bound, so badges found later
    # by the background scan appear without rebuilding the tree. Returns the .ps1 nodes.
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][pscustomobject]$Tree)

    foreach ($node in @(Get-ScriptTreeNode -Tree $Tree -FilesOnly)) {
        if ($node.Extension -ne '.ps1') { continue }
        if (-not $node.PSObject.Properties['TreeBadges']) {
            # Store the raw collection: a PSObject wrapper (what New-Object/Add-Member would store) is not
            # IEnumerable to WPF, so ItemsSource would silently show nothing.
            $collection = [System.Collections.ObjectModel.ObservableCollection[object]]::new()
            $node.PSObject.Properties.Add((New-Object System.Management.Automation.PSNoteProperty -ArgumentList 'TreeBadges', $collection.PSObject.BaseObject))
        }
        # Filled by the badge scan; the tree search matches on them (TreeSearch.ps1).
        if (-not $node.PSObject.Properties['SearchSynopsis']) {
            $node.PSObject.Properties.Add((New-Object System.Management.Automation.PSNoteProperty -ArgumentList 'SearchSynopsis', ''))
            $node.PSObject.Properties.Add((New-Object System.Management.Automation.PSNoteProperty -ArgumentList 'SearchTags', ([string[]]@())))
        }
        $node
    }
}

function Invoke-ScriptHubBadgeScan {
    # Queues every .ps1 for metadata parsing while the UI is idle, so the tree shows badges for all scripts.
    [CmdletBinding()]
    param([AllowEmptyCollection()][object[]]$Nodes)

    $ui = $script:UI
    $queue = New-Object 'System.Collections.Generic.Queue[object]'
    foreach ($node in $Nodes) { $queue.Enqueue($node) }
    $ui.BadgeQueue = $queue
    if (-not $ui.BadgeScanScheduled -and $queue.Count -gt 0) { Request-ScriptHubBadgeScanStep }
}

function Request-ScriptHubBadgeScanStep {
    [CmdletBinding()]
    param()

    $script:UI.BadgeScanScheduled = $true
    $null = $script:UI.Window.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::ApplicationIdle, [Action] {
            try { Invoke-ScriptHubBadgeScanStep } catch { Write-Verbose "Badge scan stopped: $($_.Exception.Message)" }
        })
}

function Invoke-ScriptHubBadgeScanStep {
    # Parses files for ~40 ms, then yields to the UI and continues at the next idle moment.
    [CmdletBinding()]
    param()

    $ui = $script:UI
    if ($null -eq $ui) { return }
    $ui.BadgeScanScheduled = $false
    $queue = $ui.BadgeQueue
    $watch = [System.Diagnostics.Stopwatch]::StartNew()
    while ($queue.Count -gt 0 -and $watch.ElapsedMilliseconds -lt 40) {
        $node = $queue.Dequeue()
        try {
            if ($node.Size -gt 1MB) { continue }
            $stamp = [System.IO.File]::GetLastWriteTimeUtc($node.FullPath).Ticks
            $key = '{0}|{1}' -f $node.FullPath, $stamp
            $meta = $null
            if ($ui.MetaCache.ContainsKey($key)) { $meta = $ui.MetaCache[$key] }
            else {
                $content = Get-ScriptHubFileText -Path $node.FullPath
                if ($content.IsBinary) { continue }
                $meta = Get-ScriptHubCachedScriptInfo -Key $key -Text $content.Text -Path $node.FullPath
            }
            Sync-ScriptHubTreeBadge -Node $node -Metadata $meta
        }
        catch { Write-Verbose "Could not read badges for $($node.RelativePath): $($_.Exception.Message)" }
    }
    if ($queue.Count -gt 0) { Request-ScriptHubBadgeScanStep }
    else { Complete-ScriptHubSearchScan }   # synopses and tags are known now: a name search can match them
}

function Sync-ScriptHubTreeBadge {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$Node,
        [Parameter(Mandatory = $true)][pscustomobject]$Metadata
    )

    if ($Node.PSObject.Properties['SearchSynopsis']) {
        $Node.SearchSynopsis = ([string]$Metadata.Synopsis -replace '\s+', ' ').Trim()
        $Node.SearchTags = [string[]]@(Get-ScriptHubSearchTag -Badges @($Metadata.Badges))
    }
    if (-not $Node.PSObject.Properties['TreeBadges']) { return }
    $list = $Node.TreeBadges
    $list.Clear()
    foreach ($badge in @($Metadata.Badges)) {
        if ($badge.Kind -eq 'tag') { continue }   # custom tags only show as pills in the header
        $label = ''
        if (-not $badge.Glyph) { $label = $(if ($badge.Name -eq 'PS 7+') { 'PS7' } else { '5.1' }) }
        $list.Add([pscustomobject]@{ Kind = $badge.Kind; Glyph = [string]$badge.Glyph; Label = $label; Tooltip = $badge.Tooltip })
    }
}

function Build-ScriptHubBadgePill {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][pscustomobject]$Badge)

    $brushKey = $script:BadgeBrush['tag']
    if ($script:BadgeBrush.ContainsKey([string]$Badge.Kind)) { $brushKey = $script:BadgeBrush[[string]$Badge.Kind] }

    $border = New-Object System.Windows.Controls.Border
    $border.SetResourceReference([System.Windows.FrameworkElement]::StyleProperty, 'BadgePill')
    $border.ToolTip = $Badge.Tooltip
    [System.Windows.Automation.AutomationProperties]::SetName($border, [string]$Badge.Name)
    $panel = New-Object System.Windows.Controls.StackPanel
    $panel.Orientation = [System.Windows.Controls.Orientation]::Horizontal
    if ($Badge.Glyph) {
        $glyph = New-Object System.Windows.Controls.TextBlock
        $glyph.Text = $Badge.Glyph
        $glyph.FontSize = 10
        $glyph.Margin = New-Object System.Windows.Thickness -ArgumentList 0, 0, 5, 0
        $glyph.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
        $glyph.SetResourceReference([System.Windows.Controls.TextBlock]::FontFamilyProperty, 'Font.Icons')
        $glyph.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, $brushKey)
        $null = $panel.Children.Add($glyph)
    }
    $text = New-Object System.Windows.Controls.TextBlock
    $text.Text = $Badge.Name
    $text.FontSize = 11
    $text.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
    $text.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, $brushKey)
    $null = $panel.Children.Add($text)
    $border.Child = $panel
    return $border
}

# ---------------------------------------------------------------- run panel

function Clear-ScriptHubRunPanel {
    [CmdletBinding()]
    param([string]$Message = '')

    $ui = $script:UI
    $ui.CurrentMeta = $null
    $ui.RunDefaults = $null
    $ui.CurrentIntegrity = $null
    $ui.RunBlock = ''
    $ui.StatusIntegrity.Visibility = [System.Windows.Visibility]::Collapsed
    $ui.MetaRow.Visibility = [System.Windows.Visibility]::Collapsed
    $ui.PnlBadges.Children.Clear()
    $ui.TxtSynopsis.Text = ''
    $ui.ParamHost.Visibility = [System.Windows.Visibility]::Collapsed
    $ui.GridParams.Children.Clear()
    $ui.ParamControls.Clear()
    $ui.RunOptions.IsEnabled = $false
    $ui.BtnRun.IsEnabled = $false
    Set-ScriptHubRunStatus -Message $Message -BrushKey 'Brush.TextMuted'
}

function Set-ScriptHubRunStatus {
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Sets a label in the window.')]
    param([AllowEmptyString()][string]$Message, [string]$BrushKey = 'Brush.TextMuted')

    $ui = $script:UI
    $ui.TxtRunStatus.Text = $Message
    $ui.TxtRunStatus.ToolTip = $(if ($Message) { $Message } else { $null })
    $ui.TxtRunStatus.Visibility = $(if ($Message) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed })
    $ui.TxtRunStatus.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, $BrushKey)

    # Hovering a disabled Run button says why (ToolTipService.ShowOnDisabled is set in the XAML).
    if ($ui.BtnRun.IsEnabled) { $ui.BtnRun.ToolTip = 'Run this script in a new window (Ctrl+Enter)' }
    elseif ($Message) { $ui.BtnRun.ToolTip = $Message }
    else { $ui.BtnRun.ToolTip = 'Select a .ps1 script to run it' }
}

function Sync-ScriptHubPwshDisplay {
    # Whether PowerShell 7 is available: Run bar label/tooltip, and (when ScriptHub itself runs in 5.1) the status bar.
    [CmdletBinding()]
    param()

    $ui = $script:UI
    $environment = $ui.Environment
    $ui.RbShellPwsh.Content = Get-ScriptHubPwshLabel -Environment $environment
    $ui.RbShellPwsh.ToolTip = Get-ScriptHubPwshTooltip -Environment $environment
    $ui.RbShellPwsh.IsEnabled = -not [string]::IsNullOrEmpty($environment.PwshPath)

    if ($environment.PSEdition -eq 'Core') { $ui.StatusPwsh.Visibility = [System.Windows.Visibility]::Collapsed; return }
    if ($environment.PwshPath) {
        $ui.TxtStatusPwsh.Text = $(if ($environment.PwshVersion) { 'PowerShell {0} available' -f $environment.PwshVersion } else { 'PowerShell 7 available' })
    }
    else {
        # Warning sign (U+26A0); the status bar is blue, so a warning color would be unreadable.
        $ui.TxtStatusPwsh.Text = ([string][char]0x26A0) + ' PowerShell 7 not installed'
    }
    $ui.StatusPwsh.ToolTip = Get-ScriptHubPwshTooltip -Environment $environment
    $ui.StatusPwsh.Visibility = [System.Windows.Visibility]::Visible
}

function Sync-ScriptHubRunPanel {
    # Called (deferred) after a file is selected: header badges/synopsis, Run bar defaults, parameter form.
    # -Metadata: the edited text's, when an edit changed the parameters.
    [CmdletBinding()]
    param([pscustomobject]$Metadata)

    $ui = $script:UI
    $current = $ui.Current
    if ($null -eq $current) { return }
    if ($current.Node.Extension -ne '.ps1') {
        Clear-ScriptHubRunPanel -Message 'Only PowerShell scripts (.ps1) can be run.'
        return
    }

    if ($Metadata) { $meta = $Metadata }
    else {
        $meta = Get-ScriptHubCachedScriptInfo -Key $current.CacheKey -Text $current.Text -Path $current.Node.FullPath
        Sync-ScriptHubTreeBadge -Node $current.Node -Metadata $meta
    }
    $ui.CurrentMeta = $meta

    # Integrity (scripthub.hashes.json) and repo policy (scripthub.json "integrity")
    $integrity = Get-ScriptHubIntegrity -HashInfo $ui.Source.Hashes -FullPath $current.Node.FullPath
    $ui.CurrentIntegrity = $integrity
    $ui.RunBlock = Get-ScriptHubRunBlock -Source $ui.Source -Integrity $integrity

    # Header: badges + synopsis
    $ui.PnlBadges.Children.Clear()
    $integrityBadge = Get-ScriptHubIntegrityBadge -Integrity $integrity
    if ($integrityBadge) {
        $null = $ui.PnlBadges.Children.Add((Build-ScriptHubBadgePill -Badge $integrityBadge))
        $ui.TxtStatusIntegrity.Text = $integrityBadge.Name
        $ui.StatusIntegrity.ToolTip = $integrityBadge.Tooltip
        $ui.StatusIntegrity.Visibility = [System.Windows.Visibility]::Visible
    }
    foreach ($badge in @($meta.Badges)) { $null = $ui.PnlBadges.Children.Add((Build-ScriptHubBadgePill -Badge $badge)) }
    $synopsis = ($meta.Synopsis -replace '\s+', ' ').Trim()
    $ui.TxtSynopsis.Text = $synopsis
    $tip = $meta.Description
    if (-not $tip) { $tip = $synopsis }
    $ui.TxtSynopsis.ToolTip = $(if ($tip) { $tip } else { $null })
    $hasMeta = ($synopsis -or @($meta.Badges).Count -gt 0 -or $null -ne $integrityBadge)
    $ui.MetaRow.Visibility = $(if ($hasMeta) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed })

    # Run bar defaults
    $repoShell = $null
    $repoElevate = $null
    if ($ui.Source.Manifest) { $repoShell = $ui.Source.Manifest.DefaultShell; $repoElevate = $ui.Source.Manifest.Elevate }
    $defaults = Get-ScriptHubRunDefault -Metadata $meta -Environment $ui.Environment -RememberedShell ([string]$ui.Settings.RunShell) `
        -RepoShell $repoShell -RepoElevate $repoElevate
    $ui.RunDefaults = $defaults
    if (-not $ui.RunBlock -and $defaults.ShellBlock) { $ui.RunBlock = $defaults.ShellBlock }
    $ui.SuppressRunEvents = $true
    try {
        # A shell the script can't run in (#Requires) is disabled for this script.
        $ui.RbShellPwsh.IsEnabled = ($defaults.PwshAvailable -and -not $defaults.NeedsDesktop)
        $ui.RbShellWinPS.IsEnabled = (-not $defaults.NeedsPwsh)
        $ui.RbShellWinPS.ToolTip = $(if ($defaults.NeedsPwsh) { 'This script requires PowerShell 7 (#Requires).' } else { Get-ScriptHubShellPath -Shell 'powershell' -Environment $ui.Environment })
        $ui.RbShellPwsh.ToolTip = Get-ScriptHubPwshTooltip -Environment $ui.Environment
        if ($defaults.PwshAvailable -and $defaults.NeedsDesktop) { $ui.RbShellPwsh.ToolTip = 'This script requires Windows PowerShell 5.1 (#Requires -PSEdition Desktop).' }
        $ui.RbShellPwsh.IsChecked = ($defaults.Shell -eq 'pwsh')
        $ui.RbShellWinPS.IsChecked = ($defaults.Shell -eq 'powershell')
        $ui.ChkElevated.IsChecked = $defaults.Elevate
        $ui.ChkElevated.IsEnabled = -not $defaults.ElevationLocked
        if ($ui.Environment.IsSystem) { $ui.ChkElevated.ToolTip = 'ScriptHub runs as SYSTEM, so scripts run as SYSTEM too.' }
        elseif ($defaults.ElevationLocked) { $ui.ChkElevated.ToolTip = 'ScriptHub is already elevated, so scripts run elevated too.' }
        else { $ui.ChkElevated.ToolTip = 'Start the script with administrator rights (UAC prompt).' }
    }
    finally { $ui.SuppressRunEvents = $false }
    $ui.RunOptions.IsEnabled = $true

    Build-ScriptHubParameterForm
    Sync-ScriptHubRunState
}

function Get-ScriptHubFormState {
    # Per-script form values, kept for this session.
    [CmdletBinding()]
    param()

    $ui = $script:UI
    $path = $ui.Current.Node.RelativePath
    if (-not $ui.FormState.ContainsKey($path)) {
        $ui.FormState[$path] = @{ Set = $ui.CurrentMeta.DefaultParameterSet; Values = @{} }
    }
    return $ui.FormState[$path]
}

function Build-ScriptHubParameterForm {
    [CmdletBinding()]
    param()

    $ui = $script:UI
    $meta = $ui.CurrentMeta
    $grid = $ui.GridParams
    $grid.Children.Clear()
    $grid.RowDefinitions.Clear()
    $grid.ColumnDefinitions.Clear()
    $ui.ParamControls.Clear()

    if ($null -eq $meta -or @($meta.Parameters).Count -eq 0) {
        $ui.ParamHost.Visibility = [System.Windows.Visibility]::Collapsed
        return
    }
    $ui.ParamHost.Visibility = [System.Windows.Visibility]::Visible
    $state = Get-ScriptHubFormState

    # Parameter set chooser
    $ui.SuppressRunEvents = $true
    try {
        if (@($meta.ParameterSets).Count -ge 2) {
            $ui.CmbParamSet.Items.Clear()
            foreach ($set in $meta.ParameterSets) { $null = $ui.CmbParamSet.Items.Add($set) }
            if ($meta.ParameterSets -notcontains $state.Set) { $state.Set = $meta.DefaultParameterSet }
            $ui.CmbParamSet.SelectedItem = $state.Set
            $ui.ParamSetHost.Visibility = [System.Windows.Visibility]::Visible
        }
        else {
            $ui.ParamSetHost.Visibility = [System.Windows.Visibility]::Collapsed
        }
    }
    finally { $ui.SuppressRunEvents = $false }

    $labelColumn = New-Object System.Windows.Controls.ColumnDefinition
    $labelColumn.Width = [System.Windows.GridLength]::Auto
    $labelColumn.MaxWidth = 240
    $inputColumn = New-Object System.Windows.Controls.ColumnDefinition
    $inputColumn.Width = New-Object System.Windows.GridLength -ArgumentList 1, ([System.Windows.GridUnitType]::Star)
    $inputColumn.MaxWidth = 620
    $grid.ColumnDefinitions.Add($labelColumn)
    $grid.ColumnDefinitions.Add($inputColumn)

    $entries = @(Get-ScriptHubParameterForSet -Parameters @($meta.Parameters) -ParameterSet $state.Set)
    $required = @($entries | Where-Object { $_.Mandatory -and $_.Parameter.Kind -ne 'secure' -and $_.Parameter.Kind -ne 'unsupported' }).Count
    $ui.TxtParamHeader.Text = $(if ($required -gt 0) { 'Parameters ({0}, {1} required)' -f $entries.Count, $required } else { 'Parameters ({0})' -f $entries.Count })
    Sync-ScriptHubParamPanelState

    $row = 0
    foreach ($entry in $entries) {
        $parameter = $entry.Parameter
        $grid.RowDefinitions.Add((New-Object System.Windows.Controls.RowDefinition -Property @{ Height = [System.Windows.GridLength]::Auto }))

        $tip = $parameter.Help
        $typeText = '[{0}]' -f $parameter.TypeName
        $tip = $(if ($tip) { "{0}`n{1}" -f $tip, $typeText } else { $typeText })

        # Label: Name, plus a red * when mandatory
        $label = New-Object System.Windows.Controls.TextBlock
        $label.Margin = New-Object System.Windows.Thickness -ArgumentList 0, 4, 16, 4
        $label.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
        $label.ToolTip = $tip
        $label.Inlines.Add((New-Object System.Windows.Documents.Run -ArgumentList $parameter.Name))
        if ($entry.Mandatory) {
            $star = New-Object System.Windows.Documents.Run -ArgumentList ' *'
            $star.SetResourceReference([System.Windows.Documents.TextElement]::ForegroundProperty, 'Brush.Error')
            $label.Inlines.Add($star)
        }
        [System.Windows.Controls.Grid]::SetRow($label, $row)
        $null = $grid.Children.Add($label)

        $control = Build-ScriptHubParameterControl -Parameter $parameter -Mandatory $entry.Mandatory -State $state
        $control.Element.Margin = New-Object System.Windows.Thickness -ArgumentList 0, 3, 0, 3
        if ($control.Element -is [System.Windows.Controls.TextBox] -and $control.Element.AcceptsReturn) {
            $label.VerticalAlignment = [System.Windows.VerticalAlignment]::Top
        }
        $control.Element.ToolTip = $tip
        [System.Windows.Automation.AutomationProperties]::SetName($control.Element, $parameter.Name)
        [System.Windows.Controls.Grid]::SetRow($control.Element, $row)
        [System.Windows.Controls.Grid]::SetColumn($control.Element, 1)
        $null = $grid.Children.Add($control.Element)
        if ($control.Input) {
            $ui.ParamControls.Add([pscustomobject]@{ Name = $parameter.Name; Kind = $parameter.Kind; Control = $control.Input; HasEmptyItem = $control.HasEmptyItem })
        }
        $row++
    }
}

function Build-ScriptHubParameterControl {
    # Returns @{ Element (what goes in the grid); Input (the control to read, or $null); HasEmptyItem }.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][pscustomobject]$Parameter,
        [bool]$Mandatory,
        [Parameter(Mandatory = $true)][hashtable]$State
    )

    $name = $Parameter.Name
    $saved = $null
    $hasSaved = $State.Values.ContainsKey($name)
    if ($hasSaved) { $saved = $State.Values[$name] }
    $defaultText = $Parameter.DefaultText
    $result = @{ Element = $null; Input = $null; HasEmptyItem = $false }

    switch ($Parameter.Kind) {
        { $_ -eq 'switch' -or $_ -eq 'bool' } {
            $check = New-Object System.Windows.Controls.CheckBox
            $check.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Left
            $check.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
            if ($hasSaved) { $check.IsChecked = [bool]$saved } else { $check.IsChecked = ($Parameter.DefaultValue -eq $true) }
            $check.Add_Click({ try { Sync-ScriptHubRunState } catch { Show-ScriptHubUiError -ErrorRecord $_ } })
            $result.Element = $check
            $result.Input = $check
        }
        'choice' {
            $combo = New-Object System.Windows.Controls.ComboBox
            $combo.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Left
            $combo.MinWidth = 200
            if (-not $Mandatory) {
                $emptyText = '(not set)'
                if ($null -ne $Parameter.DefaultValue -and [string]$Parameter.DefaultValue -ne '') { $emptyText = '(default: {0})' -f $Parameter.DefaultValue }
                $null = $combo.Items.Add($emptyText)
                $result.HasEmptyItem = $true
            }
            foreach ($choice in $Parameter.Choices) { $null = $combo.Items.Add($choice) }
            $combo.Tag = 'Choose...'
            if ($hasSaved -and $null -ne $saved -and $Parameter.Choices -contains [string]$saved) { $combo.SelectedItem = [string]$saved }
            elseif ($result.HasEmptyItem) { $combo.SelectedIndex = 0 }
            elseif ($null -ne $Parameter.DefaultValue -and $Parameter.Choices -contains [string]$Parameter.DefaultValue) { $combo.SelectedItem = [string]$Parameter.DefaultValue }
            $combo.Add_SelectionChanged({ try { Sync-ScriptHubRunState } catch { Show-ScriptHubUiError -ErrorRecord $_ } })
            $result.Element = $combo
            $result.Input = $combo
        }
        { $_ -eq 'secure' -or $_ -eq 'unsupported' } {
            $note = New-Object System.Windows.Controls.TextBlock
            if ($Mandatory) { $note.Text = 'Will prompt in the run window' }
            elseif ($Parameter.Kind -eq 'secure') { $note.Text = 'Not set from here (optional; the script runs without it)' }
            else { $note.Text = ('[{0}] can''t be set from here (optional; not passed)' -f $Parameter.TypeName) }
            $note.FontStyle = [System.Windows.FontStyles]::Italic
            $note.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
            $note.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'Brush.TextMuted')
            $result.Element = $note
        }
        default {
            $box = New-Object System.Windows.Controls.TextBox
            $box.SetResourceReference([System.Windows.FrameworkElement]::StyleProperty, 'FormTextBox')
            $placeholder = switch ($Parameter.Kind) {
                'int' { 'Whole number' }
                'double' { 'Number' }
                'datetime' { 'Date, e.g. 2026-12-24 or 2026-12-24 14:30' }
                'stringArray' { 'One item per line' }
                default { $(if ($Mandatory) { 'Required' } else { '' }) }
            }
            if ($defaultText) { $placeholder = 'Default: ' + $defaultText }
            $box.Tag = $placeholder
            if ($Parameter.Kind -eq 'stringArray') {
                $box.AcceptsReturn = $true
                $box.MinHeight = 58
                $box.MaxHeight = 120
                $box.VerticalContentAlignment = [System.Windows.VerticalAlignment]::Top
                $box.VerticalScrollBarVisibility = [System.Windows.Controls.ScrollBarVisibility]::Auto
            }
            if ($hasSaved -and $null -ne $saved) { $box.Text = [string]$saved }
            $box.Add_TextChanged({ try { Sync-ScriptHubRunState } catch { Show-ScriptHubUiError -ErrorRecord $_ } })
            $result.Element = $box
            $result.Input = $box
        }
    }
    return $result
}

function Get-ScriptHubFormRawValue {
    # Reads the form controls: bools for toggles, strings (or $null) for the rest.
    [CmdletBinding()]
    [OutputType([hashtable])]
    param()

    $values = @{}
    foreach ($entry in $script:UI.ParamControls) {
        $control = $entry.Control
        switch ($entry.Kind) {
            { $_ -eq 'switch' -or $_ -eq 'bool' } { $values[$entry.Name] = [bool]$control.IsChecked }
            'choice' {
                if ($control.SelectedIndex -lt 0 -or ($entry.HasEmptyItem -and $control.SelectedIndex -eq 0)) { $values[$entry.Name] = $null }
                else { $values[$entry.Name] = [string]$control.SelectedItem }
            }
            default { $values[$entry.Name] = $control.Text }
        }
    }
    return $values
}

function Sync-ScriptHubRunState {
    # Validates the form and enables Run only when every mandatory value is filled and every value parses.
    [CmdletBinding()]
    param()

    $ui = $script:UI
    if ($null -eq $ui -or $null -eq $ui.CurrentMeta) { return }
    $state = Get-ScriptHubFormState
    $raw = Get-ScriptHubFormRawValue
    foreach ($key in $raw.Keys) { $state.Values[$key] = $raw[$key] }

    $check = Get-ScriptHubRunParameter -Metadata $ui.CurrentMeta -ParameterSet $state.Set -Values $state.Values
    foreach ($entry in $ui.ParamControls) {
        if ($entry.Control -isnot [System.Windows.Controls.TextBox]) { continue }
        if ($check.Errors.Contains($entry.Name)) {
            $entry.Control.SetResourceReference([System.Windows.Controls.Control]::BorderBrushProperty, 'Brush.Error')
        }
        elseif ($check.Missing -contains $entry.Name) {
            # Empty required field: make it easy to find (it may be scrolled out of view of the status line).
            $entry.Control.SetResourceReference([System.Windows.Controls.Control]::BorderBrushProperty, 'Brush.Warning')
        }
        else {
            $entry.Control.ClearValue([System.Windows.Controls.Control]::BorderBrushProperty)
        }
    }
    $edited = ($ui.Editing -and $ui.EditModified)
    $block = $ui.RunBlock
    if (-not $block -and $edited) { $block = Get-ScriptHubRunBlock -Source $ui.Source -Integrity $ui.CurrentIntegrity -Edited }
    $ui.BtnRun.IsEnabled = ($check.IsValid -and -not $block)

    if ($block) {
        Set-ScriptHubRunStatus -Message $block -BrushKey 'Brush.Error'
    }
    elseif ($check.Errors.Count -gt 0) {
        $first = @($check.Errors.Keys)[0]
        Set-ScriptHubRunStatus -Message ('{0} needs a {1}' -f $first, $check.Errors[$first]) -BrushKey 'Brush.Error'
    }
    elseif ($check.Missing.Count -gt 0) {
        Set-ScriptHubRunStatus -Message ('Required: {0}' -f ($check.Missing -join ', ')) -BrushKey 'Brush.Warning'
    }
    elseif ($edited) {
        Set-ScriptHubRunStatus -Message 'Run uses your edited copy.' -BrushKey 'Brush.Warning'
    }
    elseif ($ui.CurrentIntegrity -and $ui.CurrentIntegrity.Status -eq 'Mismatch') {
        Set-ScriptHubRunStatus -Message 'This file does not match scripthub.hashes.json. Running it needs an extra confirmation.' -BrushKey 'Brush.Error'
    }
    elseif ($ui.RunDefaults -and $ui.RunDefaults.Note) {
        Set-ScriptHubRunStatus -Message $ui.RunDefaults.Note -BrushKey 'Brush.Warning'
    }
    elseif ($check.Prompted.Count -gt 0) {
        Set-ScriptHubRunStatus -Message ('Will prompt for: {0}' -f ($check.Prompted -join ', ')) -BrushKey 'Brush.TextMuted'
    }
    else {
        Set-ScriptHubRunStatus -Message '' -BrushKey 'Brush.TextMuted'
    }
}

function Switch-ScriptHubParameterSet {
    [CmdletBinding()]
    param()

    $ui = $script:UI
    if ($ui.SuppressRunEvents -or $null -eq $ui.CurrentMeta) { return }
    $selected = [string]$ui.CmbParamSet.SelectedItem
    if (-not $selected) { return }
    $state = Get-ScriptHubFormState
    if ($state.Set -eq $selected) { return }
    $state.Set = $selected
    Build-ScriptHubParameterForm
    Sync-ScriptHubRunState
}

function Switch-ScriptHubParamPanel {
    [CmdletBinding()]
    param()

    $script:UI.ParamExpanded = -not $script:UI.ParamExpanded
    Sync-ScriptHubParamPanelState
}

function Sync-ScriptHubParamPanelState {
    [CmdletBinding()]
    param()

    $ui = $script:UI
    if ($ui.ParamExpanded) {
        $ui.ParamScroll.Visibility = [System.Windows.Visibility]::Visible
        $ui.TxtParamChevron.Text = [string][char]0xE70D   # chevron down
    }
    else {
        $ui.ParamScroll.Visibility = [System.Windows.Visibility]::Collapsed
        $ui.TxtParamChevron.Text = [string][char]0xE76C   # chevron right
    }
}

function Select-ScriptHubRunShell {
    # Remembers the user's shell choice (used when a script states no preference).
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][ValidateSet('pwsh', 'powershell')][string]$Shell)

    $ui = $script:UI
    if ($ui.SuppressRunEvents) { return }
    $ui.Settings.RunShell = $Shell
}

# ---------------------------------------------------------------- run

function Invoke-ScriptHubRunCommand {
    # Run button / Ctrl+Enter: validate, confirm, start, log.
    [CmdletBinding()]
    param()

    $ui = $script:UI
    if ($ui.Editing -and $ui.EditTimer.IsEnabled) { Sync-ScriptHubEditState }   # typing just stopped: settle the form first
    if ($null -eq $ui.CurrentMeta -or $null -eq $ui.Current -or -not $ui.BtnRun.IsEnabled) { return }
    $current = $ui.Current
    $node = $current.Node
    $edited = ($ui.Editing -and $ui.EditModified)
    $editedText = $(if ($edited) { Get-ScriptHubCurrentText } else { $null })

    # Run what the user saw: refuse if the file changed on disk after it was displayed.
    $stamp = [System.IO.File]::GetLastWriteTimeUtc($node.FullPath).Ticks
    if (-not $edited -and ('{0}|{1}' -f $node.FullPath, $stamp) -ne $current.CacheKey) {
        $null = [System.Windows.MessageBox]::Show($ui.Window,
            "This file changed on disk after you opened it.`n`nSelect it again to see the current version before running it.",
            'ScriptHub', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Warning)
        return
    }

    $state = Get-ScriptHubFormState
    $check = Get-ScriptHubRunParameter -Metadata $ui.CurrentMeta -ParameterSet $state.Set -Values $state.Values
    if (-not $check.IsValid) { Sync-ScriptHubRunState; return }

    $shell = $(if ($ui.RbShellPwsh.IsChecked -eq $true -and $ui.RunDefaults.PwshAvailable) { 'pwsh' } else { 'powershell' })
    $elevate = ($ui.ChkElevated.IsChecked -eq $true)
    $shellLabel = Get-ScriptHubShellLabel -Shell $shell
    $sha256 = $(if ($edited) { Get-ScriptHubTextHash -Text $editedText } else { Get-ScriptHubFileHash -Path $node.FullPath })
    $source = $ui.Source

    # Policy and integrity are checked again here: the file could have changed since it was displayed.
    # An edited copy has no published hash to check against.
    if ($edited) { $integrity = [pscustomobject]@{ Status = 'Edited' } }
    else { $integrity = Get-ScriptHubIntegrity -HashInfo $source.Hashes -FullPath $node.FullPath }
    $block = Get-ScriptHubRunBlock -Source $source -Integrity $integrity -Edited:$edited
    if (-not $block -and $ui.RunDefaults.ShellBlock) { $block = $ui.RunDefaults.ShellBlock }
    if (-not $block -and $ui.RunDefaults.NeedsPwsh -and $shell -ne 'pwsh') { $block = 'This script requires PowerShell 7.' }
    if ($block) {
        $null = [System.Windows.MessageBox]::Show($ui.Window, $block, 'ScriptHub', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Warning)
        return
    }
    $mismatch = ($integrity.Status -eq 'Mismatch')
    $confirm = (-not $ui.SkipRunConfirm)
    if ($source.Manifest -and $source.Manifest.ConfirmBeforeRun -eq $false) { $confirm = $false }
    if ($mismatch -or $edited) { $confirm = $true }   # never skipped

    $sourceText = 'Local folder ' + $source.Label
    if ($source.Kind -eq 'GitHub') { $sourceText = 'GitHub {0} @ {1}' -f $source.Label, (Get-ScriptHubSourceRefText -Source $source) }

    if ($confirm) {
        $info = [pscustomobject]@{
            Name       = $node.Name
            Path       = $node.RelativePath
            Source     = $sourceText
            Commit     = $source.Sha
            CachedFrom = $(if ($source.FromCache -and $source.DownloadedAt) { $source.DownloadedAt.ToLocalTime().ToString('g') } else { '' })
            Integrity  = $integrity
            Shell      = $shellLabel
            Elevated   = ($elevate -or $ui.Environment.IsElevated)
            IsSystem   = $ui.Environment.IsSystem
            Edited     = $edited
            Sha256     = $sha256
            Parameters = $check.Display
            Prompted   = $check.Prompted
        }
        $answer = Show-ScriptHubRunConfirmation -Info $info
        if (-not $answer.Run) { return }
        if ($answer.DontAsk -and -not $mismatch -and -not $edited) { $ui.SkipRunConfirm = $true }
    }

    $plan = Build-ScriptHubRunPlan -ScriptPath $node.FullPath -RelativePath $node.RelativePath -RepoRoot $source.RepoRoot `
        -Shell $shell -Elevate $elevate -Parameters $check.Parameters -Environment $ui.Environment -ScriptText $editedText
    $outcome = Invoke-ScriptHubRun -Plan $plan
    if ($outcome.Cancelled) {
        Show-ScriptHubToast -Message 'Run cancelled'
        return
    }
    if (-not $outcome.Started) {
        $null = [System.Windows.MessageBox]::Show($ui.Window, ('Could not start the script.{0}{0}{1}' -f "`n", $outcome.Error),
            'ScriptHub', [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Warning)
        return
    }

    try {
        $historySource = $source.Root
        $historyRef = $null
        if ($source.Kind -eq 'GitHub') {
            $historySource = 'github:' + $source.Label
            if ($source.SubPath) { $historySource += '/' + $source.SubPath }
            $historyRef = $source.Ref
        }
        $entry = New-ScriptHubRunHistoryEntry -Source $historySource -RelativePath $node.RelativePath -Ref $historyRef -Sha256 $sha256 `
            -Edited $edited -ParameterNames @($check.Parameters.Keys) -Elevated $plan.Elevated -Shell $shell -User $ui.Environment.UserName `
            -Commit $source.Sha -Integrity $integrity.Status -Override $mismatch -FromCache ([bool]$source.FromCache)
        $null = Write-ScriptHubRunHistory -Entry $entry
        try { Sync-ScriptHubRecent; Sync-ScriptHubTreeDisplay } catch { Write-Verbose "Could not refresh Recent: $($_.Exception.Message)" }
    }
    catch { Write-Warning "ScriptHub could not write the run history: $($_.Exception.Message)" }

    $how = $(if ($plan.Elevated) { ' (elevated)' } else { '' })
    $what = $(if ($edited) { 'your edited ' + $node.Name } else { $node.Name })
    Show-ScriptHubToast -Message ('Started {0} in {1}{2}' -f $what, $shellLabel, $how)
}

function Show-ScriptHubRunConfirmation {
    # Themed, modal. Returns @{ Run; DontAsk }.
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param([Parameter(Mandatory = $true)][pscustomobject]$Info)

    $ui = $script:UI
    $dialog = Import-ScriptHubXaml -Path (Join-Path $script:ModuleRoot 'UI\ConfirmRun.xaml')
    Initialize-ScriptHubResourceDictionary -Window $dialog -Theme $ui.Theme
    $dialog.Owner = $ui.Window

    $dialog.FindName('TxtConfirmTitle').Text = 'Run {0}?' -f $Info.Name
    $dialog.FindName('TxtConfirmSubtitle').Text = 'It opens in a new PowerShell window that stays open when the script ends.'
    $grid = $dialog.FindName('GridConfirmInfo')

    Add-ScriptHubInfoRow -Grid $grid -Label 'Script' -Value $Info.Path
    Add-ScriptHubInfoRow -Grid $grid -Label 'Source' -Value $Info.Source
    if ($Info.Commit) { Add-ScriptHubInfoRow -Grid $grid -Label 'Commit' -Value $Info.Commit -Monospace }
    if ($Info.CachedFrom) { Add-ScriptHubInfoRow -Grid $grid -Label 'Copy' -Value ('Cached copy from {0} (GitHub could not be reached)' -f $Info.CachedFrom) }
    Add-ScriptHubInfoRow -Grid $grid -Label 'Shell' -Value $Info.Shell
    $elevatedText = $(if ($Info.IsSystem) { 'Yes (SYSTEM)' } elseif ($Info.Elevated) { 'Yes' } else { 'No' })
    Add-ScriptHubInfoRow -Grid $grid -Label 'Elevated' -Value $elevatedText
    Add-ScriptHubInfoRow -Grid $grid -Label 'Edited' -Value $(if ($Info.Edited) { 'Yes' } else { 'No' })
    Add-ScriptHubInfoRow -Grid $grid -Label 'SHA256' -Value $Info.Sha256 -Monospace
    $mismatch = $false
    if ($Info.Integrity -and $Info.Integrity.Status -ne 'NoHashFile' -and ($Info.Integrity.Status -ne 'Edited' -or ($ui.Source.Hashes -and $ui.Source.Hashes.Found))) {
        $integrityText = @{ Verified = 'Verified (matches scripthub.hashes.json)'; Mismatch = 'MISMATCH (does not match scripthub.hashes.json)'; NotListed = 'Not listed in scripthub.hashes.json'; Edited = 'Not checked (edited copy)' }[[string]$Info.Integrity.Status]
        Add-ScriptHubInfoRow -Grid $grid -Label 'Integrity' -Value $integrityText
        $mismatch = ($Info.Integrity.Status -eq 'Mismatch')
    }
    $parameterText = $(if (@($Info.Parameters).Count -gt 0) { @($Info.Parameters) -join "`n" } else { 'None' })
    Add-ScriptHubInfoRow -Grid $grid -Label 'Parameters' -Value $parameterText
    if (@($Info.Prompted).Count -gt 0) {
        Add-ScriptHubInfoRow -Grid $grid -Label 'Prompts for' -Value (@($Info.Prompted) -join ', ')
    }

    $warning = 'Only run scripts you have read and trust.'
    if ($Info.Elevated) { $warning = 'The script runs with administrator rights. ' + $warning }
    if ($Info.Edited) { $warning = 'This runs your edited copy, not the file in the repo. ' + $warning }
    if ($mismatch) {
        $warning = 'This file is not the one the repo owner published: its SHA256 does not match scripthub.hashes.json. It may have been changed, or the hash file is out of date. Run it only if you know why. ' + $warning
        $dialog.FindName('TxtConfirmRun').Text = 'Run anyway'
        $dialog.FindName('ChkDontAsk').Visibility = [System.Windows.Visibility]::Collapsed
        # Enter must not run it by accident.
        $dialog.FindName('BtnConfirmRun').IsDefault = $false
        $dialog.FindName('BtnCancel').IsDefault = $true
        $dialog.Add_ContentRendered({ $this.FindName('BtnCancel').Focus() | Out-Null })
    }
    else {
        $dialog.Add_ContentRendered({ $this.FindName('BtnConfirmRun').Focus() | Out-Null })
    }
    $dialog.FindName('TxtConfirmWarning').Text = $warning
    $dialog.FindName('WarnHost').Visibility = [System.Windows.Visibility]::Visible

    $dialog.FindName('BtnConfirmRun').Add_Click({
            [System.Windows.Window]::GetWindow($this).DialogResult = $true
        })
    $result = $dialog.ShowDialog()
    return [pscustomobject]@{
        Run     = ($result -eq $true)
        DontAsk = ($dialog.FindName('ChkDontAsk').IsChecked -eq $true)
    }
}

function Add-ScriptHubInfoRow {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$Grid,
        [Parameter(Mandatory = $true)][string]$Label,
        [AllowEmptyString()][string]$Value,
        [switch]$Monospace,
        [string]$Url   # makes the value a link (About dialog); opens in the browser without asking: our own links
    )

    $row = $Grid.RowDefinitions.Count
    $Grid.RowDefinitions.Add((New-Object System.Windows.Controls.RowDefinition -Property @{ Height = [System.Windows.GridLength]::Auto }))

    $labelBlock = New-Object System.Windows.Controls.TextBlock
    $labelBlock.Text = $Label
    $labelBlock.Margin = New-Object System.Windows.Thickness -ArgumentList 0, 3, 16, 3
    $labelBlock.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'Brush.TextMuted')
    [System.Windows.Controls.Grid]::SetRow($labelBlock, $row)
    $null = $Grid.Children.Add($labelBlock)

    $valueBlock = New-Object System.Windows.Controls.TextBlock
    if ($Url) {
        $link = New-Object System.Windows.Documents.Hyperlink
        $link.Inlines.Add($Value)
        $link.Tag = $Url
        $link.ToolTip = $Url
        $link.Cursor = [System.Windows.Input.Cursors]::Hand
        $link.SetResourceReference([System.Windows.Documents.TextElement]::ForegroundProperty, 'Brush.Md.Link')
        [System.Windows.Automation.AutomationProperties]::SetName($link, $Value)
        $link.Add_Click({
                try { Start-Process -FilePath ([string]$this.Tag) } catch { Write-Verbose "Could not open the link: $($_.Exception.Message)" }
            })
        $valueBlock.Inlines.Add($link)
    }
    else { $valueBlock.Text = $Value }
    $valueBlock.TextWrapping = [System.Windows.TextWrapping]::Wrap
    $valueBlock.Margin = New-Object System.Windows.Thickness -ArgumentList 0, 3, 0, 3
    if ($Monospace) {
        $valueBlock.SetResourceReference([System.Windows.Controls.TextBlock]::FontFamilyProperty, 'Font.Code')
        $valueBlock.FontSize = 12
    }
    [System.Windows.Controls.Grid]::SetRow($valueBlock, $row)
    [System.Windows.Controls.Grid]::SetColumn($valueBlock, 1)
    $null = $Grid.Children.Add($valueBlock)
}
