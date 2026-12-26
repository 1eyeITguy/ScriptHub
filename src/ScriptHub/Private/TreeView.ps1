# Tree pane (WPF side): display model binding, expansion state, selection, tree search, content search,
# Favorites/Recent and the tree context menu. The decisions live in TreeSearch.ps1 / Favorites.ps1 (WPF-free).
# Uses $script:UI (Show-ScriptHubWindow.ps1).

function Initialize-ScriptHubTreeView {
    [CmdletBinding()]
    param()

    $ui = $script:UI
    $ui.TreeExpanded = @{}          # display key -> bool, survives rebuilds (not changed while searching)
    $ui.TreeSearching = $false
    $ui.SuppressTreeSelection = $false
    $ui.ContentMatches = $null      # relative path -> count while a content search is shown
    $ui.ContentSearch = $null
    $ui.ContentCache = [hashtable]::Synchronized(@{})
    $ui.SearchPool = $null
    $ui.RecentPaths = @()

    # IsExpanded comes from the display node, so a rebuild keeps folders open (and search results expanded).
    $base = $ui.Window.FindResource([System.Windows.Controls.TreeViewItem])
    $style = New-Object System.Windows.Style -ArgumentList ([System.Windows.Controls.TreeViewItem]), $base
    $binding = New-Object System.Windows.Data.Binding -ArgumentList 'IsExpanded'
    $binding.Mode = [System.Windows.Data.BindingMode]::OneTime
    $style.Setters.Add((New-Object System.Windows.Setter -ArgumentList ([System.Windows.Controls.TreeViewItem]::IsExpandedProperty), $binding))
    $ui.TreeFiles.ItemContainerStyle = $style

    $ui.TreeFiles.AddHandler([System.Windows.Controls.TreeViewItem]::ExpandedEvent, [System.Windows.RoutedEventHandler] {
            Save-ScriptHubTreeExpansion -Item $args[1].OriginalSource -Expanded $true
        })
    $ui.TreeFiles.AddHandler([System.Windows.Controls.TreeViewItem]::CollapsedEvent, [System.Windows.RoutedEventHandler] {
            Save-ScriptHubTreeExpansion -Item $args[1].OriginalSource -Expanded $false
        })

    $timer = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(150)
    $timer.Add_Tick({
            $script:UI.SearchTimer.Stop()
            try { Invoke-ScriptHubTreeSearch } catch { Show-ScriptHubUiError -ErrorRecord $_ }
        })
    $ui.SearchTimer = $timer

    $poll = New-Object System.Windows.Threading.DispatcherTimer
    $poll.Interval = [TimeSpan]::FromMilliseconds(80)
    $poll.Add_Tick({
            try { Sync-ScriptHubContentSearch } catch { Show-ScriptHubUiError -ErrorRecord $_ }
        })
    $ui.ContentPoll = $poll

    $ui.TxtSearch.Add_TextChanged({
            $ui = $script:UI
            $ui.BtnSearchClear.Visibility = $(if ($ui.TxtSearch.Text) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed })
            # Debounce: 150 ms for names, 250 ms for file contents.
            $ui.SearchTimer.Interval = [TimeSpan]::FromMilliseconds($(if ($ui.TglSearchContent.IsChecked -eq $true) { 250 } else { 150 }))
            $ui.SearchTimer.Stop()
            $ui.SearchTimer.Start()
        })
    $ui.TxtSearch.Add_PreviewKeyDown({
            $evt = $_
            try {
                if ($evt.Key -eq [System.Windows.Input.Key]::Escape) {
                    if ($script:UI.TxtSearch.Text) { Clear-ScriptHubTreeSearch } else { $null = $script:UI.TreeFiles.Focus() }
                    $evt.Handled = $true
                }
                elseif ($evt.Key -eq [System.Windows.Input.Key]::Down -or $evt.Key -eq [System.Windows.Input.Key]::Enter) {
                    if ($script:UI.SearchTimer.IsEnabled) { $script:UI.SearchTimer.Stop(); Invoke-ScriptHubTreeSearch }
                    Select-ScriptHubFirstTreeFile
                    $evt.Handled = $true
                }
            }
            catch { Show-ScriptHubUiError -ErrorRecord $_ }
        })
    $ui.BtnSearchClear.Add_Click({
            try { Clear-ScriptHubTreeSearch; $null = $script:UI.TxtSearch.Focus() } catch { Show-ScriptHubUiError -ErrorRecord $_ }
        })
    $ui.TglSearchContent.Add_Click({
            $ui = $script:UI
            try {
                $content = ($ui.TglSearchContent.IsChecked -eq $true)
                $ui.TxtSearch.Tag = $(if ($content) { 'Search inside files' } else { 'Search (Ctrl+Shift+F)' })
                $ui.TglSearchContent.ToolTip = $(if ($content) { 'Searching inside files (click to search names)' } else { 'Search inside files' })
                Invoke-ScriptHubTreeSearch
                $null = $ui.TxtSearch.Focus()
            }
            catch { Show-ScriptHubUiError -ErrorRecord $_ }
        })

    # Context menu: rebuilt for the row under the mouse (or the focused row for Shift+F10 / the menu key).
    $ui.TreeFiles.ContextMenu = New-Object System.Windows.Controls.ContextMenu
    $ui.TreeFiles.Add_ContextMenuOpening({
            $evt = $_
            try { if (-not (Build-ScriptHubTreeMenu -OriginalSource $evt.OriginalSource)) { $evt.Handled = $true } }
            catch { $evt.Handled = $true; Show-ScriptHubUiError -ErrorRecord $_ }
        })
}

function Save-ScriptHubTreeExpansion {
    [CmdletBinding()]
    param($Item, [bool]$Expanded)

    $ui = $script:UI
    if ($null -eq $ui -or $ui.TreeSearching) { return }
    if ($Item -isnot [System.Windows.Controls.TreeViewItem]) { return }
    $node = $Item.DataContext
    if ($null -eq $node -or -not $node.PSObject.Properties['Key']) { return }
    $ui.TreeExpanded[[string]$node.Key] = $Expanded
}

function Sync-ScriptHubRecent {
    # Re-reads history.jsonl for the Recent folder.
    [CmdletBinding()]
    param()

    $ui = $script:UI
    $history = @()
    try { $history = @(Read-ScriptHubRunHistory -Last 200) } catch { Write-Verbose "Could not read the run history: $($_.Exception.Message)" }
    $ui.RecentPaths = [string[]]@(Get-ScriptHubRecentPath -Settings $ui.Settings -Source $ui.Source -History $history -Count 10)
}

function Sync-ScriptHubTreeDisplay {
    # Rebuilds the TreeView items from $ui.Tree, the search box, Favorites and Recent. Keeps the selection and
    # the open folders.
    [CmdletBinding()]
    param()

    $ui = $script:UI
    $contentMode = ($ui.TglSearchContent.IsChecked -eq $true)
    $text = $ui.TxtSearch.Text
    $query = ConvertTo-ScriptHubSearchQuery -Text $(if ($contentMode) { '' } else { $text })
    $contentHits = $null
    if ($contentMode -and $text.Trim()) { $contentHits = $ui.ContentMatches }

    $display = Get-ScriptHubTreeDisplay -Tree $ui.Tree -Query $query -ContentMatches $contentHits -Expanded $ui.TreeExpanded `
        -Favorites @(Get-ScriptHubFavoritePath -Settings $ui.Settings -Source $ui.Source) -Recent @($ui.RecentPaths) `
        -Folders $(if ($ui.Source.Manifest) { $ui.Source.Manifest.Folders } else { @{} })

    $ui.TreeSearching = $display.Searching
    $ui.SuppressTreeSelection = $true
    try {
        $ui.TreeFiles.ItemsSource = $display.Items
        $ui.TreeFiles.UpdateLayout()
        if ($ui.Current) { $null = Select-ScriptHubTreeItem -RelativePath $ui.Current.Node.RelativePath }
    }
    finally { $ui.SuppressTreeSelection = $false }

    # Info line under the search box, and the empty-tree message.
    $info = ''
    if ($display.Searching) {
        $noun = $(if ($display.MatchCount -eq 1) { 'file' } else { 'files' })
        if ($null -ne $contentHits) {
            $total = 0
            foreach ($value in $contentHits.Values) { $total += [int]$value }
            $info = '{0} {1} contain "{2}" ({3} matches)' -f $display.MatchCount, $noun, $text.Trim(), $total
        }
        else {
            $info = '{0} of {1} files match' -f $display.MatchCount, $ui.Tree.FileCount
            if ($ui.BadgeQueue.Count -gt 0) { $info += ' (still reading scripts...)' }
        }
    }
    elseif ($contentMode -and $ui.ContentSearch) { $info = 'Searching inside files...' }
    Show-ScriptHubSearchInfo -Text $info

    if ($display.Searching -and $display.MatchCount -eq 0) {
        $ui.TxtTreeEmpty.Text = $(if ($null -ne $contentHits) { 'No file contains "{0}".' -f $text.Trim() } else { 'No files match "{0}".' -f $text.Trim() })
        $ui.TxtTreeEmpty.Visibility = [System.Windows.Visibility]::Visible
    }
    elseif ($ui.Tree.FileCount -eq 0) {
        $ui.TxtTreeEmpty.Text = 'No matching files in this folder.'
        $ui.TxtTreeEmpty.Visibility = [System.Windows.Visibility]::Visible
    }
    else {
        $ui.TxtTreeEmpty.Visibility = [System.Windows.Visibility]::Collapsed
    }
}

function Show-ScriptHubSearchInfo {
    [CmdletBinding()]
    param([AllowEmptyString()][string]$Text)

    $ui = $script:UI
    $ui.TxtSearchInfo.Text = $Text
    $ui.TxtSearchInfo.Visibility = $(if ($Text) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed })
}

function Find-ScriptHubTreeContainer {
    # The TreeViewItem for a file in the folder tree (not in Favorites/Recent). -Reveal opens folders on the way.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$ItemsControl,
        [Parameter(Mandatory = $true)][string]$RelativePath,
        [switch]$Reveal
    )

    foreach ($item in @($ItemsControl.Items)) {
        if ($null -eq $item -or $item.Kind -eq 'favorites' -or $item.Kind -eq 'recent') { continue }
        if (-not $item.IsFolder) {
            if ($item.RelativePath.Equals($RelativePath, [System.StringComparison]::OrdinalIgnoreCase)) {
                return $ItemsControl.ItemContainerGenerator.ContainerFromItem($item)
            }
            continue
        }
        if (-not $RelativePath.StartsWith($item.RelativePath + '/', [System.StringComparison]::OrdinalIgnoreCase)) { continue }
        $container = $ItemsControl.ItemContainerGenerator.ContainerFromItem($item)
        if ($null -eq $container) { return $null }
        if (-not $container.IsExpanded) {
            if (-not $Reveal) { return $null }
            $container.IsExpanded = $true
            $container.UpdateLayout()
        }
        return (Find-ScriptHubTreeContainer -ItemsControl $container -RelativePath $RelativePath -Reveal:$Reveal)
    }
    return $null
}

function Select-ScriptHubTreeItem {
    # Selects a file's row in the folder tree. Returns $true when it was found.
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory = $true)][string]$RelativePath,
        [switch]$Reveal
    )

    $ui = $script:UI
    $container = Find-ScriptHubTreeContainer -ItemsControl $ui.TreeFiles -RelativePath $RelativePath -Reveal:$Reveal
    if ($null -eq $container) { return $false }
    $container.IsSelected = $true
    $container.BringIntoView()
    return $true
}

function Select-ScriptHubFirstTreeFile {
    # Down / Enter in the search box: select the first visible file and move focus to the tree.
    [CmdletBinding()]
    param()

    $ui = $script:UI
    $first = $null
    $stack = New-Object System.Collections.Generic.Stack[object]
    $items = @($ui.TreeFiles.ItemsSource)
    for ($i = $items.Count - 1; $i -ge 0; $i--) { $stack.Push($items[$i]) }
    while ($stack.Count -gt 0) {
        $item = $stack.Pop()
        if (-not $item.IsFolder) { $first = $item; break }
        if (-not $item.IsExpanded -or $item.Kind -eq 'favorites' -or $item.Kind -eq 'recent') { continue }
        $kids = @($item.Children)
        for ($i = $kids.Count - 1; $i -ge 0; $i--) { $stack.Push($kids[$i]) }
    }
    if ($first -and (Select-ScriptHubTreeItem -RelativePath $first.RelativePath)) {
        $container = Find-ScriptHubTreeContainer -ItemsControl $ui.TreeFiles -RelativePath $first.RelativePath
        if ($container) { $null = $container.Focus() }
        return
    }
    $null = $ui.TreeFiles.Focus()
}

function Invoke-ScriptHubTreeSearch {
    [CmdletBinding()]
    param()

    $ui = $script:UI
    $text = $ui.TxtSearch.Text.Trim()
    if ($ui.TglSearchContent.IsChecked -eq $true -and $text) {
        Start-ScriptHubContentSearch -Text $text
        return
    }
    Stop-ScriptHubContentSearch
    $ui.ContentMatches = $null
    Sync-ScriptHubTreeDisplay
}

function Clear-ScriptHubTreeSearch {
    [CmdletBinding()]
    param()

    $ui = $script:UI
    $ui.SearchTimer.Stop()
    if ($ui.TxtSearch.Text) { $ui.TxtSearch.Text = '' }   # TextChanged restarts the timer; run now instead
    $ui.SearchTimer.Stop()
    Invoke-ScriptHubTreeSearch
}

function Complete-ScriptHubSearchScan {
    # The background badge scan finished: synopses and tags are known, so re-run an active name search.
    [CmdletBinding()]
    param()

    $ui = $script:UI
    if ($null -eq $ui -or -not $ui.ContainsKey('TxtSearch')) { return }
    if ($ui.TxtSearch.Text.Trim() -and $ui.TglSearchContent.IsChecked -ne $true) { Sync-ScriptHubTreeDisplay }
}

function Start-ScriptHubContentSearch {
    # Greps every file in the tree on a small runspace pool. The file text cache
    # is shared, so later searches don't read the disk again.
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Starts an in-process search only.')]
    param([Parameter(Mandatory = $true)][string]$Text)

    $ui = $script:UI
    Stop-ScriptHubContentSearch
    if ($null -eq $ui.SearchPool) {
        $pool = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspacePool(1, 2)
        $pool.Open()
        $ui.SearchPool = $pool
    }
    $paths = [string[]]@(Get-ScriptTreeNode -Tree $ui.Tree -FilesOnly | ForEach-Object { $_.RelativePath })
    $ps = [System.Management.Automation.PowerShell]::Create()
    $ps.RunspacePool = $ui.SearchPool
    $null = $ps.AddScript((Get-Command -Name 'Find-ScriptHubContentMatch' -CommandType Function).ScriptBlock.ToString())
    $null = $ps.AddParameter('Root', [string]$ui.Tree.FullPath).AddParameter('Paths', $paths).AddParameter('Text', $Text).AddParameter('Cache', $ui.ContentCache)
    $ui.ContentSearch = @{ PowerShell = $ps; Handle = $ps.BeginInvoke(); Text = $Text }
    Show-ScriptHubSearchInfo -Text 'Searching inside files...'
    $ui.ContentPoll.Start()
}

function Stop-ScriptHubContentSearch {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param()

    $ui = $script:UI
    $search = $ui.ContentSearch
    $ui.ContentSearch = $null
    $ui.ContentPoll.Stop()
    if ($null -eq $search -or -not $PSCmdlet.ShouldProcess('content search', 'Stop')) { return }
    try {
        if (-not $search.Handle.IsCompleted) { $null = $search.PowerShell.BeginStop($null, $null) }
        else { $search.PowerShell.Dispose() }
    }
    catch { Write-Verbose "Could not stop the content search: $($_.Exception.Message)" }
}

function Sync-ScriptHubContentSearch {
    # Poll timer: shows the results when the background search finishes.
    [CmdletBinding()]
    param()

    $ui = $script:UI
    $search = $ui.ContentSearch
    if ($null -eq $search) { $ui.ContentPoll.Stop(); return }
    if (-not $search.Handle.IsCompleted) { return }
    $ui.ContentPoll.Stop()
    $ui.ContentSearch = $null
    $results = @()
    try { $results = @($search.PowerShell.EndInvoke($search.Handle)) }
    catch { Write-Verbose "Content search failed: $($_.Exception.Message)" }
    finally { $search.PowerShell.Dispose() }

    # A newer search (or a mode change) replaced this one: drop the results.
    if ($ui.TglSearchContent.IsChecked -ne $true -or $ui.TxtSearch.Text.Trim() -ne $search.Text) { return }
    $map = @{}
    foreach ($result in $results) { if ($result -and $result.PSObject.Properties['Path']) { $map[[string]$result.Path] = [int]$result.Count } }
    $ui.ContentMatches = $map
    Sync-ScriptHubTreeDisplay
}

function Close-ScriptHubTreeView {
    # Window closing: stop the content search and free its runspaces.
    [CmdletBinding()]
    param()

    $ui = $script:UI
    if ($null -eq $ui -or -not $ui.ContainsKey('ContentPoll')) { return }
    Stop-ScriptHubContentSearch
    if ($ui.SearchTimer) { $ui.SearchTimer.Stop() }
    if ($ui.SearchPool) {
        try { $ui.SearchPool.Dispose() } catch { Write-Verbose "Could not close the search runspaces: $($_.Exception.Message)" }
        $ui.SearchPool = $null
    }
}

function Switch-ScriptHubFavorite {
    # Star button / Ctrl+D / context menu. -RelativePath defaults to the file in the viewer.
    [CmdletBinding()]
    param([string]$RelativePath)

    $ui = $script:UI
    if (-not $RelativePath) {
        if ($null -eq $ui.Current) { return }
        $RelativePath = $ui.Current.Node.RelativePath
    }
    $isFavorite = Test-ScriptHubFavorite -Settings $ui.Settings -Source $ui.Source -RelativePath $RelativePath
    $now = Set-ScriptHubFavorite -Settings $ui.Settings -Source $ui.Source -RelativePath $RelativePath -Favorite (-not $isFavorite)
    Save-ScriptHubSetting -Settings $ui.Settings
    Sync-ScriptHubFavoriteButton
    Sync-ScriptHubTreeDisplay
    $name = $RelativePath.Substring($RelativePath.LastIndexOf('/') + 1)
    Show-ScriptHubToast -Message $(if ($now) { 'Added {0} to Favorites' -f $name } else { 'Removed {0} from Favorites' -f $name })
}

function Sync-ScriptHubFavoriteButton {
    [CmdletBinding()]
    param()

    $ui = $script:UI
    if ($null -eq $ui.Current) {
        $ui.BtnFavorite.IsEnabled = $false
        $ui.TxtFavoriteGlyph.Text = [string][char]0xE734
        $ui.TxtFavoriteGlyph.ClearValue([System.Windows.Controls.TextBlock]::ForegroundProperty)
        return
    }
    $isFavorite = Test-ScriptHubFavorite -Settings $ui.Settings -Source $ui.Source -RelativePath $ui.Current.Node.RelativePath
    $ui.BtnFavorite.IsEnabled = $true
    if ($isFavorite) {
        $ui.TxtFavoriteGlyph.Text = [string][char]0xE735   # filled star
        $ui.TxtFavoriteGlyph.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'Brush.Favorite')
        $ui.BtnFavorite.ToolTip = 'Remove from Favorites (Ctrl+D)'
    }
    else {
        $ui.TxtFavoriteGlyph.Text = [string][char]0xE734   # outline star
        $ui.TxtFavoriteGlyph.ClearValue([System.Windows.Controls.TextBlock]::ForegroundProperty)
        $ui.BtnFavorite.ToolTip = 'Add to Favorites (Ctrl+D)'
    }
}

function Build-ScriptHubTreeMenu {
    # Fills the tree's context menu for the row the event came from. Returns $false when there is no menu.
    [CmdletBinding()]
    [OutputType([bool])]
    param($OriginalSource)

    $ui = $script:UI
    $element = $OriginalSource
    while ($element -and $element -isnot [System.Windows.Controls.TreeViewItem]) {
        if ($element -is [System.Windows.Media.Visual] -or $element -is [System.Windows.Media.Media3D.Visual3D]) { $element = [System.Windows.Media.VisualTreeHelper]::GetParent($element) }
        else { $element = [System.Windows.LogicalTreeHelper]::GetParent($element) }
    }
    if ($null -eq $element) { return $false }
    $node = $element.DataContext
    if ($null -eq $node -or -not $node.PSObject.Properties['Kind']) { return $false }
    $parent = [System.Windows.Controls.ItemsControl]::ItemsControlFromItemContainer($element)
    $inRecent = ($parent -is [System.Windows.Controls.TreeViewItem] -and $parent.DataContext -and $parent.DataContext.Kind -eq 'recent')

    $menu = $ui.TreeFiles.ContextMenu
    $menu.Items.Clear()
    $isGitHub = ($ui.Source.Kind -eq 'GitHub')
    switch ($node.Kind) {
        'file' {
            $favorite = Test-ScriptHubFavorite -Settings $ui.Settings -Source $ui.Source -RelativePath $node.RelativePath
            Add-ScriptHubMenuItem -Menu $menu -Header $(if ($favorite) { 'Remove from Favorites' } else { 'Add to Favorites' }) -Glyph 0xE734 -Gesture 'Ctrl+D' -Action 'favorite' -Node $node
            if ($inRecent) { Add-ScriptHubMenuItem -Menu $menu -Header 'Remove from Recent' -Glyph 0xE711 -Action 'hideRecent' -Node $node }
            $null = $menu.Items.Add((New-Object System.Windows.Controls.Separator))
            Add-ScriptHubMenuItem -Menu $menu -Header 'Copy path' -Glyph 0xE8C8 -Action 'copyPath' -Node $node
            if ($isGitHub) {
                Add-ScriptHubMenuItem -Menu $menu -Header 'Copy raw URL' -Glyph 0xE71B -Action 'copyRaw' -Node $node
                Add-ScriptHubMenuItem -Menu $menu -Header 'Open on GitHub' -Glyph 0xE8A7 -Action 'openGitHub' -Node $node
            }
            Add-ScriptHubMenuItem -Menu $menu -Header 'Open containing folder' -Glyph 0xE838 -Action 'openFolder' -Node $node
        }
        'folder' {
            Add-ScriptHubMenuItem -Menu $menu -Header 'Copy path' -Glyph 0xE8C8 -Action 'copyPath' -Node $node
            if ($isGitHub) { Add-ScriptHubMenuItem -Menu $menu -Header 'Open on GitHub' -Glyph 0xE8A7 -Action 'openGitHub' -Node $node }
            Add-ScriptHubMenuItem -Menu $menu -Header 'Open folder' -Glyph 0xE838 -Action 'openFolder' -Node $node
        }
        'recent' {
            Add-ScriptHubMenuItem -Menu $menu -Header 'Clear Recent' -Glyph 0xE74D -Action 'clearRecent' -Node $node `
                -Tooltip 'Hides these runs. The run log (history.jsonl) is kept.'
        }
        default { return $false }
    }
    return $true
}

function Add-ScriptHubMenuItem {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$Menu,
        [Parameter(Mandatory = $true)][string]$Header,
        [int]$Glyph = 0,
        [string]$Gesture = '',
        [Parameter(Mandatory = $true)][string]$Action,
        $Node,
        [string]$Tooltip
    )

    $item = New-Object System.Windows.Controls.MenuItem
    $item.Header = $Header
    $item.InputGestureText = $Gesture
    if ($Glyph) {
        $icon = New-Object System.Windows.Controls.TextBlock
        $icon.Text = [string][char]$Glyph
        $icon.SetResourceReference([System.Windows.Controls.TextBlock]::FontFamilyProperty, 'Font.Icons')
        $icon.FontSize = 13
        $item.Icon = $icon
    }
    if ($Tooltip) { $item.ToolTip = $Tooltip }
    $item.Tag = @{ Action = $Action; Node = $Node }
    $item.Add_Click({
            try { Invoke-ScriptHubMenuAction -Action ([string]$this.Tag.Action) -Node $this.Tag.Node } catch { Show-ScriptHubUiError -ErrorRecord $_ }
        })
    $null = $Menu.Items.Add($item)
}

function Invoke-ScriptHubMenuAction {
    # Context menu (tree) and More menu (toolbar) commands.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Action,
        $Node
    )

    $ui = $script:UI
    switch ($Action) {
        'favorite' { Switch-ScriptHubFavorite -RelativePath $Node.RelativePath }
        'hideRecent' {
            Hide-ScriptHubRecent -Settings $ui.Settings -Source $ui.Source -RelativePath $Node.RelativePath
            Save-ScriptHubSetting -Settings $ui.Settings
            Sync-ScriptHubRecent
            Sync-ScriptHubTreeDisplay
        }
        'clearRecent' {
            Hide-ScriptHubRecent -Settings $ui.Settings -Source $ui.Source -All
            Save-ScriptHubSetting -Settings $ui.Settings
            Sync-ScriptHubRecent
            Sync-ScriptHubTreeDisplay
            Show-ScriptHubToast -Message 'Cleared Recent'
        }
        'copyPath' {
            $path = ConvertTo-ScriptHubRepoPath -Source $ui.Source -RelativePath $Node.RelativePath
            Copy-ScriptHubText -Text $path -Message ('Copied {0}' -f $path)
        }
        'copyRaw' {
            Copy-ScriptHubText -Text (Get-ScriptHubGitHubUrl -Source $ui.Source -RelativePath $Node.RelativePath -Raw) -Message 'Copied raw URL'
        }
        'openGitHub' {
            Start-Process -FilePath (Get-ScriptHubGitHubUrl -Source $ui.Source -RelativePath $Node.RelativePath -IsFolder:([bool]$Node.IsFolder))
        }
        'openFolder' {
            if ($Node.IsFolder) { Start-Process -FilePath 'explorer.exe' -ArgumentList ('"{0}"' -f $Node.FullPath) }
            else { Start-Process -FilePath 'explorer.exe' -ArgumentList ('/select,"{0}"' -f $Node.FullPath) }
        }
        'clearCache' { Clear-ScriptHubCacheFromMenu }
        'openDataFolder' { Start-Process -FilePath 'explorer.exe' -ArgumentList ('"{0}"' -f (Get-ScriptHubDataDirectory)) }
        'about' { Show-ScriptHubAbout }
    }
}

function Get-ScriptHubGitHubUrl {
    # https://github.com/o/r/blob/<ref>/<path>  (tree/ for folders), or the raw.githubusercontent.com URL of the
    # exact commit when known (-Raw).
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true)][pscustomobject]$Source,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$RelativePath,
        [switch]$Raw,
        [switch]$IsFolder
    )

    $repoPath = $RelativePath
    if ($RelativePath) { $repoPath = ConvertTo-ScriptHubRepoPath -Source $Source -RelativePath $RelativePath }
    elseif ($Source.SubPath) { $repoPath = ([string]$Source.SubPath).Trim('/', '\').Replace('\', '/') }
    $encoded = (@($repoPath.Split('/') | ForEach-Object { [System.Uri]::EscapeDataString($_) }) -join '/')
    $ref = [string]$Source.Ref
    if ($Raw -and $Source.Sha) { $ref = [string]$Source.Sha }
    $ref = (@($ref.Split('/') | ForEach-Object { [System.Uri]::EscapeDataString($_) }) -join '/')   # 'feature/x' stays a path
    if ($Raw) { return ('https://raw.githubusercontent.com/{0}/{1}/{2}/{3}' -f $Source.Owner, $Source.Repo, $ref, $encoded) }
    $kind = $(if ($IsFolder) { 'tree' } else { 'blob' })
    return ('https://github.com/{0}/{1}/{2}/{3}/{4}' -f $Source.Owner, $Source.Repo, $kind, $ref, $encoded).TrimEnd('/')
}
