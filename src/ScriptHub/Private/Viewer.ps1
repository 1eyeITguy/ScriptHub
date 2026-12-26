# Right-pane viewer: highlighted code (RichTextBox + gutter), Markdown preview, large-file plain text,
# Copy and the toast. Uses $script:UI (Show-ScriptHubWindow.ps1).

$script:DocCacheSize = 20

function Show-ScriptHubFile {
    # Called on tree selection. Updates the header now; the (possibly slow) document build is deferred
    # to Background priority so the tree selection repaints first.
    [CmdletBinding()]
    param($Node)

    $ui = $script:UI
    $ui.ViewId++
    $ui.Current = $null
    $ui.BtnCopy.IsEnabled = $false
    $ui.MdModeHost.Visibility = [System.Windows.Visibility]::Collapsed
    $ui.TxtFileNotice.Text = ''
    Clear-ScriptHubRunPanel
    if ($ui.Editing) { Reset-ScriptHubEditMode }   # the caller already asked about unsaved edits
    $ui.FindAnchor = 0
    Sync-ScriptHubViewerButton

    Sync-ScriptHubFavoriteButton
    if ($null -eq $Node) {
        $ui.TxtFilePath.Text = 'No file selected'
        $ui.TxtFileSize.Text = ''
        Show-ScriptHubViewerMessage -Message 'Select a file in the tree to view it.'
        Invoke-ScriptHubFind
        return
    }
    if ($Node.IsFolder) {
        $ui.TxtFilePath.Text = $(if ($Node.RelativePath) { $Node.RelativePath } else { $Node.Name })   # Favorites / Recent have no path
        $noun = if ($Node.FileCount -eq 1) { 'file' } else { 'files' }
        $ui.TxtFileSize.Text = '{0} {1}' -f $Node.FileCount, $noun
        Show-ScriptHubViewerMessage -Message 'Select a file in the tree to view it.'
        Invoke-ScriptHubFind
        # Description from scripthub.json "folders"
        $manifest = $ui.Source.Manifest
        if ($manifest -and $Node.RelativePath -and $manifest.Folders.ContainsKey($Node.RelativePath.ToLowerInvariant())) {
            $description = $manifest.Folders[$Node.RelativePath.ToLowerInvariant()].Description
            if ($description) {
                $ui.TxtSynopsis.Text = $description
                $ui.TxtSynopsis.ToolTip = $description
                $ui.MetaRow.Visibility = [System.Windows.Visibility]::Visible
            }
        }
        return
    }

    $ui.TxtFilePath.Text = $Node.RelativePath
    $ui.TxtFileSize.Text = Format-ScriptHubFileSize -Bytes $Node.Size

    try {
        $content = Get-ScriptHubFileText -Path $Node.FullPath
        $stamp = [System.IO.File]::GetLastWriteTimeUtc($Node.FullPath).Ticks
    }
    catch {
        Show-ScriptHubViewerMessage -Message ('Could not read this file: {0}' -f $_.Exception.Message)
        return
    }
    if ($content.IsBinary) {
        Show-ScriptHubViewerMessage -Message 'Binary file, not displayed.'
        return
    }

    $language = Get-ScriptHubLanguage -Name $Node.Extension
    $ui.Current = [pscustomobject]@{
        Node     = $Node
        Text     = $content.Text
        Language = $language
        CacheKey = '{0}|{1}' -f $Node.FullPath, $stamp
        IsLarge  = ($content.Size -gt $script:HighlightLimitBytes)
    }
    $ui.BtnCopy.IsEnabled = $true
    Sync-ScriptHubViewerButton
    Sync-ScriptHubFavoriteButton
    try { Set-ScriptHubLastFile -Settings $ui.Settings -Source $ui.Source -RelativePath $Node.RelativePath } catch { Write-Verbose "Could not remember the file: $($_.Exception.Message)" }

    if ($language -eq 'markdown') {
        $ui.SuppressModeEvents = $true
        try {
            $ui.RbPreview.IsChecked = ($ui.MarkdownMode -eq 'Preview')
            $ui.RbSource.IsChecked = ($ui.MarkdownMode -ne 'Preview')
        }
        finally { $ui.SuppressModeEvents = $false }
        $ui.MdModeHost.Visibility = [System.Windows.Visibility]::Visible
    }

    # Big files take a moment to highlight (seconds on 5.1 near the limit): say so instead of looking stuck.
    # The message paints first because the build below runs at Background priority (after rendering).
    $isPreview = ($language -eq 'markdown' -and $ui.MarkdownMode -eq 'Preview')
    $cacheKey = $(if ($isPreview) { 'preview|' } else { 'code|' }) + $ui.Current.CacheKey
    if (-not $ui.Current.IsLarge -and $content.Size -gt 40KB -and -not $ui.DocCache.Contains($cacheKey)) {
        Show-ScriptHubViewerMessage -Message 'Highlighting...'
    }

    $ui.PendingViewId = $ui.ViewId
    $null = $ui.Window.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Background, [Action] {
            try {
                if ($script:UI -and $script:UI.PendingViewId -eq $script:UI.ViewId) {
                    Show-ScriptHubCurrentContent
                    Sync-ScriptHubRunPanel   # metadata parse, badges, Run bar, parameter form
                    Sync-ScriptHubFindForFile
                }
            }
            catch { Show-ScriptHubUiError -ErrorRecord $_ }
        })
}

function Show-ScriptHubCurrentContent {
    # Renders $script:UI.Current in the right mode (code, preview or large plain text).
    [CmdletBinding()]
    param()

    $ui = $script:UI
    $current = $ui.Current
    if ($null -eq $current) { return }

    if ($current.Language -eq 'markdown' -and $ui.MarkdownMode -eq 'Preview') {
        $key = 'preview|' + $current.CacheKey
        $doc = Get-ScriptHubCachedDocument -Key $key
        if ($null -eq $doc) {
            $doc = Build-ScriptHubMarkdownDocument -Text $current.Text -BaseDirectory ([System.IO.Path]::GetDirectoryName($current.Node.FullPath)) -RootDirectory $ui.Source.RepoRoot
            Add-ScriptHubCachedDocument -Key $key -Value $doc
        }
        if (-not [object]::ReferenceEquals($ui.MdPreview.Document, $doc)) { $ui.MdPreview.Document = $doc }
        $ui.TxtFileNotice.Text = ''
        Show-ScriptHubViewerPanel -Panel $ui.MdPreview
        $ui.MdPreview.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Loaded, [Action] {
                $sv = Find-ScriptHubVisualChild -Parent $script:UI.MdPreview -Type ([System.Windows.Controls.ScrollViewer])
                if ($sv) { $sv.ScrollToHome() }
            }) | Out-Null
        return
    }

    if ($current.IsLarge) {
        $ui.TxtCode.Text = $current.Text
        $ui.TxtFileNotice.Text = 'Large file: highlighting and line numbers are off'
        Show-ScriptHubViewerPanel -Panel $ui.TxtCode
        $ui.TxtCode.ScrollToHome()
        return
    }

    $key = 'code|' + $current.CacheKey
    $code = Get-ScriptHubCachedDocument -Key $key
    if ($null -eq $code) {
        $code = Build-ScriptHubCodeDocument -Text $current.Text -Language $current.Language
        Add-ScriptHubCachedDocument -Key $key -Value $code
    }
    if (-not [object]::ReferenceEquals($ui.RtbCode.Document, $code.Document)) { $ui.RtbCode.Document = $code.Document }
    if (-not [object]::ReferenceEquals($ui.RtbGutter.Document, $code.GutterDocument)) { $ui.RtbGutter.Document = $code.GutterDocument }
    $ui.RtbGutter.Width = $code.GutterWidth
    $ui.TxtFileNotice.Text = ''
    Show-ScriptHubViewerPanel -Panel $ui.CodeView
    $ui.RtbCode.ScrollToHome()
    $ui.RtbGutter.ScrollToHome()
}

function Show-ScriptHubViewerPanel {
    # Shows one of CodeView / TxtCode / MdPreview and hides the others and the message.
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)]$Panel)

    $ui = $script:UI
    foreach ($candidate in @($ui.CodeView, $ui.TxtCode, $ui.MdPreview)) {
        $candidate.Visibility = if ([object]::ReferenceEquals($candidate, $Panel)) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    }
    $ui.TxtViewerMessage.Visibility = [System.Windows.Visibility]::Collapsed
}

function Show-ScriptHubViewerMessage {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Message)

    $ui = $script:UI
    foreach ($panel in @($ui.CodeView, $ui.TxtCode, $ui.MdPreview)) { $panel.Visibility = [System.Windows.Visibility]::Collapsed }
    $ui.TxtCode.Text = ''
    $ui.TxtViewerMessage.Text = $Message
    $ui.TxtViewerMessage.Visibility = [System.Windows.Visibility]::Visible
}

function Switch-ScriptHubMarkdownMode {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][ValidateSet('Source', 'Preview')][string]$Mode)

    $ui = $script:UI
    if ($ui.SuppressModeEvents -or $ui.MarkdownMode -eq $Mode) { return }
    $ui.MarkdownMode = $Mode
    $ui.Settings.MarkdownMode = $Mode
    Show-ScriptHubCurrentContent
    if (Test-ScriptHubFindOpen) { Invoke-ScriptHubFind }
}

function Get-ScriptHubCachedDocument {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Key)

    $cache = $script:UI.DocCache
    if ($cache.Contains($Key)) {
        # Move to the end (most recently used).
        $value = $cache[$Key]
        $cache.Remove($Key)
        $cache.Add($Key, $value)
        return $value
    }
    return $null
}

function Add-ScriptHubCachedDocument {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Key,
        [Parameter(Mandatory = $true)]$Value
    )

    $cache = $script:UI.DocCache
    if ($cache.Contains($Key)) { $cache.Remove($Key) }
    $cache.Add($Key, $Value)
    while ($cache.Count -gt $script:DocCacheSize) { $cache.RemoveAt(0) }
}

function Copy-ScriptHubCurrentFile {
    # Copies the whole current file. With -OnlyWithoutSelection (Ctrl+C), does nothing and returns $false
    # when the focused viewer has a selection, so the normal copy of the selection happens instead.
    [CmdletBinding()]
    [OutputType([bool])]
    param([switch]$OnlyWithoutSelection)

    $ui = $script:UI
    if ($null -eq $ui.Current) { return $false }

    if ($OnlyWithoutSelection) {
        $focused = [System.Windows.Input.Keyboard]::FocusedElement
        if ($focused -is [System.Windows.Controls.RichTextBox] -and -not $focused.Selection.IsEmpty) { return $false }
        if ($focused -is [System.Windows.Controls.TextBox]) {
            if ($focused.SelectionLength -gt 0) { return $false }
            if (-not [object]::ReferenceEquals($focused, $ui.TxtCode)) { return $false }   # another text box (e.g. search)
        }
        if ($ui.MdPreview.IsKeyboardFocusWithin -and $ui.MdPreview.Selection -and -not $ui.MdPreview.Selection.IsEmpty) { return $false }
    }

    $edited = ($ui.Editing -and $ui.EditModified)
    Copy-ScriptHubText -Text (Get-ScriptHubCurrentText) -Message ('Copied {0}{1}' -f $(if ($edited) { 'your edited ' } else { '' }), $ui.Current.Node.Name)
    return $true
}

function Copy-ScriptHubText {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text,
        [string]$Message = 'Copied'
    )

    # The clipboard can be briefly locked by another process; retry a few times.
    for ($attempt = 1; $attempt -le 5; $attempt++) {
        try {
            [System.Windows.Clipboard]::SetText($Text)
            break
        }
        catch {
            if ($attempt -eq 5) { throw }
            Start-Sleep -Milliseconds 60
        }
    }
    Show-ScriptHubToast -Message $Message
}

function Show-ScriptHubToast {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Message)

    $ui = $script:UI
    if ($null -eq $ui) { return }
    $ui.TxtToast.Text = $Message
    $ui.Toast.Visibility = [System.Windows.Visibility]::Visible
    $ui.ToastTimer.Stop()
    $ui.ToastTimer.Start()
}

function Open-ScriptHubLink {
    # Links from the Markdown preview: web links open in the default browser after confirmation.
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][AllowEmptyString()][string]$Url)

    if (-not $Url -or $Url.StartsWith('#')) { return }
    $owner = $script:UI.Window
    if ($Url -match '^(?i)(https?|mailto):') {
        $answer = [System.Windows.MessageBox]::Show($owner, ("Open this link in your browser?`n`n{0}" -f $Url), 'ScriptHub',
            [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Question)
        if ($answer -eq [System.Windows.MessageBoxResult]::Yes) { Start-Process -FilePath $Url }
        return
    }
    $null = [System.Windows.MessageBox]::Show($owner, ("This link points to a file in the repo:`n`n{0}" -f $Url), 'ScriptHub',
        [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Information)
}

function Find-ScriptHubVisualChild {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$Parent,
        [Parameter(Mandatory = $true)][type]$Type
    )

    $count = [System.Windows.Media.VisualTreeHelper]::GetChildrenCount($Parent)
    for ($i = 0; $i -lt $count; $i++) {
        $child = [System.Windows.Media.VisualTreeHelper]::GetChild($Parent, $i)
        if ($child -is $Type) { return $child }
        $found = Find-ScriptHubVisualChild -Parent $child -Type $Type
        if ($found) { return $found }
    }
    return $null
}
