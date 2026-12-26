# Viewer tools: Find in file, Edit/Revert, Open in VS Code / on GitHub, and the toolbar's More menu.
# Find-ScriptHubTextMatch is WPF-free; the rest uses $script:UI (Show-ScriptHubWindow.ps1).
#
# Find never changes the document: matches are drawn as rectangles on a transparent layer over the code
# (FindLayer), so the cached highlighted documents stay as they were built.

function Find-ScriptHubTextMatch {
    # Every match of Query in Text: @{ Starts; Lengths (int[]); Error }. Error is set for an invalid regex.
    # At most Limit matches are returned; empty matches (a regex like '^') are skipped.
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text,
        [AllowEmptyString()][string]$Query,
        [switch]$MatchCase,
        [switch]$WholeWord,
        [switch]$Regex,
        [int]$Limit = 10000
    )

    $result = [pscustomobject]@{ Starts = [int[]]@(); Lengths = [int[]]@(); Error = '' }
    if (-not $Query) { return $result }
    $pattern = $(if ($Regex) { $Query } else { [regex]::Escape($Query) })
    if ($WholeWord) { $pattern = '(?<!\w)(?:' + $pattern + ')(?!\w)' }
    $options = [System.Text.RegularExpressions.RegexOptions]::Multiline -bor [System.Text.RegularExpressions.RegexOptions]::CultureInvariant
    if (-not $MatchCase) { $options = $options -bor [System.Text.RegularExpressions.RegexOptions]::IgnoreCase }
    try { $engine = New-Object System.Text.RegularExpressions.Regex -ArgumentList $pattern, $options, ([TimeSpan]::FromSeconds(1)) }
    catch { $result.Error = 'Invalid regex'; return $result }

    $starts = New-Object System.Collections.Generic.List[int]
    $lengths = New-Object System.Collections.Generic.List[int]
    try {
        $match = $engine.Match($Text)
        while ($match.Success -and $starts.Count -lt $Limit) {
            if ($match.Length -gt 0) { $starts.Add($match.Index); $lengths.Add($match.Length) }
            $match = $match.NextMatch()
        }
    }
    catch { $result.Error = 'Search timed out' }
    $result.Starts = $starts.ToArray()
    $result.Lengths = $lengths.ToArray()
    return $result
}

function Get-ScriptHubLowerBound {
    # Index of the first item >= Value in a sorted int[] (Length when there is none).
    [CmdletBinding()]
    [OutputType([int])]
    param([Parameter(Mandatory = $true)][AllowEmptyCollection()][int[]]$Sorted, [int]$Value)

    $index = [Array]::BinarySearch($Sorted, $Value)
    if ($index -lt 0) { return (-bnot $index) }
    while ($index -gt 0 -and $Sorted[$index - 1] -eq $Value) { $index-- }
    return $index
}

# ---------------------------------------------------------------- document text <-> TextPointer

function Get-ScriptHubDocumentMap {
    # The document's text with one "`n" per line break or paragraph break, the offset where each Run starts
    # (to turn text offsets into TextPointers) and the offset of each line.
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param([Parameter(Mandatory = $true)][System.Windows.Documents.FlowDocument]$Document)

    $text = New-Object System.Text.StringBuilder
    $runs = New-Object System.Collections.Generic.List[object]
    $runStarts = New-Object System.Collections.Generic.List[int]
    $lineStarts = New-Object System.Collections.Generic.List[int]
    $lineStarts.Add(0)
    $pending = New-Object 'System.Collections.Generic.Stack[object]'
    $firstBlock = $true
    foreach ($block in $Document.Blocks) {
        if (-not $firstBlock) { $null = $text.Append("`n"); $lineStarts.Add($text.Length) }
        $firstBlock = $false
        if ($block -isnot [System.Windows.Documents.Paragraph]) { continue }
        $inline = $block.Inlines.FirstInline
        while ($null -ne $inline -or $pending.Count -gt 0) {
            if ($null -eq $inline) { $inline = $pending.Pop(); continue }
            if ($inline -is [System.Windows.Documents.Run]) {
                $runStarts.Add($text.Length)
                $runs.Add($inline)
                $null = $text.Append($inline.Text)
            }
            elseif ($inline -is [System.Windows.Documents.LineBreak]) {
                $null = $text.Append("`n")
                $lineStarts.Add($text.Length)
            }
            elseif ($inline -is [System.Windows.Documents.Span]) {
                $pending.Push($inline.NextInline)
                $inline = $inline.Inlines.FirstInline
                continue
            }
            $inline = $inline.NextInline
        }
    }
    return [pscustomobject]@{
        Document   = $Document
        Text       = $text.ToString()
        Runs       = $runs.ToArray()
        RunStarts  = $runStarts.ToArray()
        LineStarts = $lineStarts.ToArray()
    }
}

function Get-ScriptHubDocumentPointer {
    [CmdletBinding()]
    # -End: the position after the character before Offset, in that character's run. Without it, an offset on a
    # run boundary resolves to the start of the next run, and a highlight measured to there comes out wrong.
    param([Parameter(Mandatory = $true)][pscustomobject]$Map, [int]$Offset, [switch]$End)

    if ($Map.Runs.Length -eq 0) { return $Map.Document.ContentStart }
    $index = [Array]::BinarySearch($Map.RunStarts, $(if ($End -and $Offset -gt 0) { $Offset - 1 } else { $Offset }))
    if ($index -lt 0) { $index = (-bnot $index) - 1 }
    if ($index -lt 0) { $index = 0 }
    $run = $Map.Runs[$index]
    $inside = [Math]::Max(0, [Math]::Min($Offset - $Map.RunStarts[$index], $run.Text.Length))
    return $run.ContentStart.GetPositionAtOffset($inside)
}

function Get-ScriptHubCodeMap {
    # Map of the document in the code view, cached until the document changes (edits clear it).
    [CmdletBinding()]
    param()

    $ui = $script:UI
    $document = $ui.RtbCode.Document
    if ($null -eq $ui.CodeMap -or -not [object]::ReferenceEquals($ui.CodeMap.Document, $document)) {
        $ui.CodeMap = Get-ScriptHubDocumentMap -Document $document
    }
    return $ui.CodeMap
}

function Get-ScriptHubCodeScroll {
    [CmdletBinding()]
    param()

    $ui = $script:UI
    if ($null -eq $ui.CodeScroll) { $ui.CodeScroll = Find-ScriptHubVisualChild -Parent $ui.RtbCode -Type ([System.Windows.Controls.ScrollViewer]) }
    return $ui.CodeScroll
}

# ---------------------------------------------------------------- Find in file

function Initialize-ScriptHubEditor {
    [CmdletBinding()]
    param()

    $ui = $script:UI
    $ui.CodeMap = $null
    $ui.CodeScroll = $null
    $ui.FindStarts = [int[]]@()
    $ui.FindLengths = [int[]]@()
    $ui.FindIndex = -1
    $ui.FindAnchor = 0
    $ui.FindError = ''
    $ui.FindPrefill = $false
    $ui.SuppressFind = $false
    $ui.Editing = $false
    $ui.EditModified = $false
    $ui.EditOriginal = ''
    $ui.EditLineCount = 0
    $ui.SuppressEditEvents = $false

    $findTimer = New-Object System.Windows.Threading.DispatcherTimer
    $findTimer.Interval = [TimeSpan]::FromMilliseconds(120)
    $findTimer.Add_Tick({ try { Invoke-ScriptHubFind } catch { Show-ScriptHubUiError -ErrorRecord $_ } })
    $ui.FindTimer = $findTimer

    $editTimer = New-Object System.Windows.Threading.DispatcherTimer
    $editTimer.Interval = [TimeSpan]::FromMilliseconds(350)
    $editTimer.Add_Tick({ try { Sync-ScriptHubEditState } catch { Show-ScriptHubUiError -ErrorRecord $_ } })
    $ui.EditTimer = $editTimer

    $ui.TxtFind.Add_TextChanged({
            if ($script:UI.SuppressFind) { return }
            $script:UI.FindTimer.Stop()
            $script:UI.FindTimer.Start()
        })
    $ui.TxtFind.Add_PreviewKeyDown({
            $evt = $_
            try {
                if ($evt.Key -eq [System.Windows.Input.Key]::Enter) {
                    if ($script:UI.FindTimer.IsEnabled) { Invoke-ScriptHubFind }
                    $step = $(if ([System.Windows.Input.Keyboard]::Modifiers -band [System.Windows.Input.ModifierKeys]::Shift) { -1 } else { 1 })
                    Move-ScriptHubFindMatch -Step $step
                    $evt.Handled = $true
                }
            }
            catch { Show-ScriptHubUiError -ErrorRecord $_ }
        })
    foreach ($toggle in @($ui.TglFindCase, $ui.TglFindWord, $ui.TglFindRegex)) {
        $toggle.Add_Click({ try { Invoke-ScriptHubFind } catch { Show-ScriptHubUiError -ErrorRecord $_ } })
    }
    $ui.BtnFind.Add_Click({ try { Open-ScriptHubFind } catch { Show-ScriptHubUiError -ErrorRecord $_ } })
    $ui.BtnFindNext.Add_Click({ try { Move-ScriptHubFindMatch -Step 1 } catch { Show-ScriptHubUiError -ErrorRecord $_ } })
    $ui.BtnFindPrev.Add_Click({ try { Move-ScriptHubFindMatch -Step -1 } catch { Show-ScriptHubUiError -ErrorRecord $_ } })
    $ui.BtnFindClose.Add_Click({ try { Close-ScriptHubFind } catch { Show-ScriptHubUiError -ErrorRecord $_ } })

    $ui.BtnEdit.Add_Click({ try { Switch-ScriptHubEditMode } catch { Show-ScriptHubUiError -ErrorRecord $_ } })
    $ui.BtnVSCode.Add_Click({ try { Open-ScriptHubInVSCode } catch { Show-ScriptHubUiError -ErrorRecord $_ } })
    $ui.BtnGitHub.Add_Click({
            try { Start-Process -FilePath (Get-ScriptHubGitHubUrl -Source $script:UI.Source -RelativePath $script:UI.Current.Node.RelativePath) }
            catch { Show-ScriptHubUiError -ErrorRecord $_ }
        })
    $ui.BtnMore.Add_Click({ try { Show-ScriptHubMoreMenu } catch { Show-ScriptHubUiError -ErrorRecord $_ } })

    $changed = {
        $ui = $script:UI
        if (-not $ui.Editing -or $ui.SuppressEditEvents) { return }
        $ui.CodeMap = $null
        $ui.EditTimer.Stop()
        $ui.EditTimer.Start()
    }
    $ui.RtbCode.Add_TextChanged($changed)
    $ui.TxtCode.Add_TextChanged($changed)
    # It's code, not a word processor: no bold, alignment, lists or indentation from Ctrl+B / Ctrl+E / Tab.
    $commands = [System.Windows.Documents.EditingCommands]
    foreach ($command in @($commands::ToggleBold, $commands::ToggleItalic, $commands::ToggleUnderline, $commands::ToggleSubscript,
            $commands::ToggleSuperscript, $commands::AlignLeft, $commands::AlignCenter, $commands::AlignRight, $commands::AlignJustify,
            $commands::IncreaseFontSize, $commands::DecreaseFontSize, $commands::ToggleBullets, $commands::ToggleNumbering,
            $commands::IncreaseIndentation, $commands::DecreaseIndentation)) {
        $binding = New-Object System.Windows.Input.CommandBinding -ArgumentList $command
        $binding.Add_CanExecute({ $_.CanExecute = $false; $_.Handled = $true })
        $null = $ui.RtbCode.CommandBindings.Add($binding)
    }
    $ui.RtbCode.Add_PreviewKeyDown({
            $evt = $_
            if ($script:UI.Editing -and $evt.Key -eq [System.Windows.Input.Key]::Tab -and [System.Windows.Input.Keyboard]::Modifiers -eq [System.Windows.Input.ModifierKeys]::None) {
                $rtb = $script:UI.RtbCode
                $rtb.Selection.Text = '    '
                $rtb.Selection.Select($rtb.Selection.End, $rtb.Selection.End)
                $evt.Handled = $true
            }
        })
    # Paste as plain text: formatting copied from a browser or Word must not end up in the script.
    [System.Windows.DataObject]::AddPastingHandler($ui.RtbCode, [System.Windows.DataObjectPastingEventHandler] {
            $evt = $args[1]
            if (-not $evt.DataObject.GetDataPresent([System.Windows.DataFormats]::UnicodeText)) { $evt.CancelCommand(); return }
            $plain = New-Object System.Windows.DataObject
            $plain.SetData([System.Windows.DataFormats]::UnicodeText, [string]$evt.DataObject.GetData([System.Windows.DataFormats]::UnicodeText))
            $evt.DataObject = $plain
        })
}

function Get-ScriptHubFindTarget {
    # 'rich' (highlighted code), 'plain' (large-file text box) or '' (Markdown preview, no file).
    [CmdletBinding()]
    [OutputType([string])]
    param()

    $ui = $script:UI
    if ($null -eq $ui.Current) { return '' }
    if ($ui.CodeView.Visibility -eq [System.Windows.Visibility]::Visible) { return 'rich' }
    if ($ui.TxtCode.Visibility -eq [System.Windows.Visibility]::Visible) { return 'plain' }
    return ''
}

function Test-ScriptHubFindOpen {
    [CmdletBinding()]
    [OutputType([bool])]
    param()

    return ($null -ne $script:UI -and $script:UI.FindBar.Visibility -eq [System.Windows.Visibility]::Visible)
}

function Open-ScriptHubFind {
    # Ctrl+F. -Text pre-fills the box (content search results); otherwise a short selection is used.
    [CmdletBinding()]
    param([string]$Text, [switch]$NoFocus)

    $ui = $script:UI
    if ($null -eq $ui.Current) { return }
    if ($ui.Current.Language -eq 'markdown' -and $ui.MarkdownMode -eq 'Preview') { $ui.RbSource.IsChecked = $true }   # Find works on the source
    if (-not $PSBoundParameters.ContainsKey('Text') -and (Get-ScriptHubFindTarget) -eq 'rich') {
        $selected = $ui.RtbCode.Selection.Text
        if ($selected -and $selected.Length -le 200 -and $selected.IndexOfAny([char[]]"`r`n") -lt 0) { $Text = $selected }
    }
    $ui.FindBar.Visibility = [System.Windows.Visibility]::Visible
    if ($Text) {
        $ui.SuppressFind = $true
        try { $ui.TxtFind.Text = $Text } finally { $ui.SuppressFind = $false }
    }
    if (-not $NoFocus) {
        $null = $ui.TxtFind.Focus()
        $ui.TxtFind.SelectAll()
    }
    Invoke-ScriptHubFind
}

function Close-ScriptHubFind {
    # Esc. Leaves the current match selected, so the cursor is where the search ended.
    [CmdletBinding()]
    param()

    $ui = $script:UI
    $target = Get-ScriptHubFindTarget
    $ui.FindTimer.Stop()
    $ui.FindBar.Visibility = [System.Windows.Visibility]::Collapsed
    if ($ui.FindIndex -ge 0 -and $target -eq 'rich') {
        $map = Get-ScriptHubCodeMap
        $start = $ui.FindStarts[$ui.FindIndex]
        $ui.RtbCode.Selection.Select((Get-ScriptHubDocumentPointer -Map $map -Offset $start), (Get-ScriptHubDocumentPointer -Map $map -Offset ($start + $ui.FindLengths[$ui.FindIndex]) -End))
    }
    $ui.FindStarts = [int[]]@()
    $ui.FindLengths = [int[]]@()
    $ui.FindIndex = -1
    $ui.FindLayer.Children.Clear()
    if ($target -eq 'rich') { $null = $ui.RtbCode.Focus() }
    elseif ($target -eq 'plain') { $null = $ui.TxtCode.Focus() }
}

function Invoke-ScriptHubFind {
    # Searches the file on screen again (typing, options, another file, edits). The current match is the
    # first one at or after the previous current match, so typing more letters doesn't jump back to the top.
    [CmdletBinding()]
    param()

    $ui = $script:UI
    $ui.FindTimer.Stop()
    $ui.FindStarts = [int[]]@()
    $ui.FindLengths = [int[]]@()
    $ui.FindIndex = -1
    $ui.FindError = ''
    if (-not (Test-ScriptHubFindOpen)) { Sync-ScriptHubFindLayer; return }

    $target = Get-ScriptHubFindTarget
    if (-not $target) {
        $ui.FindError = $(if ($ui.Current) { 'Not in Preview' } else { '' })
    }
    else {
        $text = $(if ($target -eq 'rich') { (Get-ScriptHubCodeMap).Text } else { $ui.TxtCode.Text })
        $found = Find-ScriptHubTextMatch -Text $text -Query $ui.TxtFind.Text -MatchCase:($ui.TglFindCase.IsChecked -eq $true) `
            -WholeWord:($ui.TglFindWord.IsChecked -eq $true) -Regex:($ui.TglFindRegex.IsChecked -eq $true)
        $ui.FindStarts = $found.Starts
        $ui.FindLengths = $found.Lengths
        $ui.FindError = $found.Error
        if ($found.Starts.Length -gt 0) {
            $index = Get-ScriptHubLowerBound -Sorted $found.Starts -Value $ui.FindAnchor
            $ui.FindIndex = $(if ($index -ge $found.Starts.Length) { 0 } else { $index })
        }
    }
    Sync-ScriptHubFindCount
    if ($ui.FindIndex -ge 0) { Show-ScriptHubFindMatch }
    Sync-ScriptHubFindLayer
}

function Move-ScriptHubFindMatch {
    # Enter / F3 (Step 1), Shift+Enter / Shift+F3 (Step -1).
    [CmdletBinding()]
    param([int]$Step = 1)

    $ui = $script:UI
    $count = $ui.FindStarts.Length
    if ($count -eq 0) { return }
    $ui.FindIndex = (($ui.FindIndex + $Step) % $count + $count) % $count
    $ui.FindAnchor = $ui.FindStarts[$ui.FindIndex]
    Sync-ScriptHubFindCount
    Show-ScriptHubFindMatch
    Sync-ScriptHubFindLayer
}

function Sync-ScriptHubFindCount {
    [CmdletBinding()]
    param()

    $ui = $script:UI
    $count = $ui.FindStarts.Length
    $brush = 'Brush.TextMuted'
    if ($ui.FindError) { $text = $ui.FindError; $brush = 'Brush.Error' }
    elseif (-not $ui.TxtFind.Text) { $text = '' }
    elseif ($count -eq 0) { $text = 'No results' }
    else { $text = '{0} of {1}{2}' -f ($ui.FindIndex + 1), $count, $(if ($count -ge 10000) { '+' } else { '' }) }
    $ui.TxtFindCount.Text = $text
    $ui.TxtFindCount.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, $brush)
    $ui.BtnFindNext.IsEnabled = ($count -gt 0)
    $ui.BtnFindPrev.IsEnabled = ($count -gt 0)
}

function Show-ScriptHubFindMatch {
    # Scrolls the current match into view (a third from the top when it has to move).
    [CmdletBinding()]
    param()

    $ui = $script:UI
    $start = $ui.FindStarts[$ui.FindIndex]
    $length = $ui.FindLengths[$ui.FindIndex]
    $target = Get-ScriptHubFindTarget
    if ($target -eq 'plain') {
        $ui.TxtCode.Select($start, $length)
        $ui.TxtCode.ScrollToLine($ui.TxtCode.GetLineIndexFromCharacterIndex($start))
        return
    }
    if ($target -ne 'rich') { return }
    $scroll = Get-ScriptHubCodeScroll
    if ($null -eq $scroll) { return }
    # Lines have a fixed height, so the position is known without waiting for layout.
    $lineStarts = (Get-ScriptHubCodeMap).LineStarts
    $line = [Math]::Max(0, (Get-ScriptHubLowerBound -Sorted $lineStarts -Value ($start + 1)) - 1)
    $top = 6 + $line * $script:CodeLineHeight
    if ($top -lt $scroll.VerticalOffset -or ($top + $script:CodeLineHeight) -gt ($scroll.VerticalOffset + $scroll.ViewportHeight)) {
        $scroll.ScrollToVerticalOffset([Math]::Max(0, $top - $scroll.ViewportHeight / 3))
    }
    $charWidth = Get-ScriptHubCodeCharWidth
    $left = 6 + ($start - $lineStarts[$line]) * $charWidth
    $right = $left + $length * $charWidth
    if ($right -le $scroll.ViewportWidth - 20) { $scroll.ScrollToHorizontalOffset(0) }
    elseif ($left -lt $scroll.HorizontalOffset -or $right -gt ($scroll.HorizontalOffset + $scroll.ViewportWidth)) {
        $scroll.ScrollToHorizontalOffset([Math]::Max(0, $left - $scroll.ViewportWidth / 3))
    }
}

function Sync-ScriptHubFindLayer {
    # Draws the matches in view. Called after a search and whenever the code scrolls or resizes.
    [CmdletBinding()]
    param()

    $ui = $script:UI
    $layer = $ui.FindLayer
    $layer.Children.Clear()
    $count = $ui.FindStarts.Length
    if ($count -eq 0 -or -not (Test-ScriptHubFindOpen) -or (Get-ScriptHubFindTarget) -ne 'rich') { return }
    $scroll = Get-ScriptHubCodeScroll
    if ($null -eq $scroll) { return }

    $map = Get-ScriptHubCodeMap
    $lineStarts = $map.LineStarts
    $lineHeight = $script:CodeLineHeight
    $firstLine = [Math]::Min($lineStarts.Length - 1, [Math]::Max(0, [int][Math]::Floor(($scroll.VerticalOffset - 6) / $lineHeight) - 1))
    $lastLine = [int][Math]::Ceiling(($scroll.VerticalOffset + $scroll.ViewportHeight) / $lineHeight) + 1
    $from = $lineStarts[$firstLine]
    $to = $(if ($lastLine + 1 -lt $lineStarts.Length) { $lineStarts[$lastLine + 1] } else { [int]::MaxValue })
    $charWidth = Get-ScriptHubCodeCharWidth

    $i = Get-ScriptHubLowerBound -Sorted $ui.FindStarts -Value $from
    $drawn = 0
    while ($i -lt $count -and $ui.FindStarts[$i] -lt $to -and $drawn -lt 500) {
        $start = $ui.FindStarts[$i]
        $first = (Get-ScriptHubDocumentPointer -Map $map -Offset $start).GetCharacterRect([System.Windows.Documents.LogicalDirection]::Forward)
        $last = (Get-ScriptHubDocumentPointer -Map $map -Offset ($start + $ui.FindLengths[$i]) -End).GetCharacterRect([System.Windows.Documents.LogicalDirection]::Backward)
        if (-not $first.IsEmpty) {
            $width = $charWidth
            if (-not $last.IsEmpty -and [Math]::Abs($last.Top - $first.Top) -lt 1 -and $last.Left -gt $first.Left) { $width = $last.Left - $first.Left }
            $box = New-Object System.Windows.Shapes.Rectangle
            $box.Width = $width
            $box.Height = $first.Height
            if ($i -eq $ui.FindIndex) {
                $box.SetResourceReference([System.Windows.Shapes.Shape]::FillProperty, 'Brush.FindCurrent')
                $box.SetResourceReference([System.Windows.Shapes.Shape]::StrokeProperty, 'Brush.FindCurrentBorder')
                $box.StrokeThickness = 1
            }
            else { $box.SetResourceReference([System.Windows.Shapes.Shape]::FillProperty, 'Brush.FindMatch') }
            [System.Windows.Controls.Canvas]::SetLeft($box, $first.Left)
            [System.Windows.Controls.Canvas]::SetTop($box, $first.Top)
            $null = $layer.Children.Add($box)
            $drawn++
        }
        $i++
    }
    # Keep the boxes off the scroll bars.
    $layer.Clip = New-Object System.Windows.Media.RectangleGeometry -ArgumentList (New-Object System.Windows.Rect -ArgumentList 0, 0, $scroll.ViewportWidth, $scroll.ViewportHeight)
}

function Sync-ScriptHubFindForFile {
    # After a file is shown: search it again when the bar is open, or open the bar with the tree's content
    # search term when the file came from those results.
    [CmdletBinding()]
    param()

    $ui = $script:UI
    $prefill = $ui.FindPrefill
    $ui.FindPrefill = $false
    if (Test-ScriptHubFindOpen) { Invoke-ScriptHubFind; return }
    $term = $ui.TxtSearch.Text.Trim()
    if ($prefill -and $term -and $ui.TglSearchContent.IsChecked -eq $true -and $null -ne $ui.ContentMatches -and $ui.Current -and
        $ui.ContentMatches.ContainsKey($ui.Current.Node.RelativePath)) {
        Open-ScriptHubFind -Text $term -NoFocus
    }
}

# ---------------------------------------------------------------- Edit / Revert

function Switch-ScriptHubEditMode {
    # Edit button / Ctrl+E: Edit, or Revert when already editing.
    [CmdletBinding()]
    param()

    $ui = $script:UI
    if ($null -eq $ui.Current) { return }
    if ($ui.Editing) { Undo-ScriptHubEdit } else { Enter-ScriptHubEditMode }
}

function Enter-ScriptHubEditMode {
    [CmdletBinding()]
    param()

    $ui = $script:UI
    $current = $ui.Current
    if ($current.Language -eq 'markdown' -and $ui.MarkdownMode -eq 'Preview') { $ui.RbSource.IsChecked = $true }
    $ui.Editing = $true
    $ui.EditModified = $false
    $ui.EditOriginal = $current.Text -replace "`r`n?", "`n"
    if ($current.IsLarge) {
        $ui.TxtCode.IsReadOnly = $false
        $null = $ui.TxtCode.Focus()
    }
    else {
        # Edit a fresh copy of the document: the cached one is what Revert shows again.
        $scroll = Get-ScriptHubCodeScroll
        $offset = $(if ($scroll) { $scroll.VerticalOffset } else { 0 })
        $code = Build-ScriptHubCodeDocument -Text $current.Text -Language $current.Language
        $code.Document.PageWidth += 40 * (Get-ScriptHubCodeCharWidth)   # room to type before the page grows
        $ui.SuppressEditEvents = $true
        try {
            $ui.RtbCode.Document = $code.Document
            $ui.RtbGutter.Document = $code.GutterDocument
            $ui.RtbGutter.Width = $code.GutterWidth
        }
        finally { $ui.SuppressEditEvents = $false }
        $ui.EditLineCount = $code.LineCount
        $ui.RtbCode.IsReadOnly = $false
        $null = $ui.RtbCode.Focus()
        $ui.RtbCode.CaretPosition = $code.Document.ContentStart
        $null = $ui.Window.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Loaded, [Action[double]] {
                param($top)
                $script:UI.RtbCode.ScrollToVerticalOffset($top)
            }, $offset)
    }
    $ui.CodeMap = $null
    Sync-ScriptHubEditDisplay
    if (Test-ScriptHubFindOpen) { Invoke-ScriptHubFind }
}

function Undo-ScriptHubEdit {
    # Revert: back to the original text, read-only again.
    [CmdletBinding()]
    param()

    $ui = $script:UI
    $wasModified = $ui.EditModified
    Reset-ScriptHubEditMode
    Show-ScriptHubCurrentContent
    if ($ui.Current.Node.Extension -eq '.ps1') { Sync-ScriptHubRunPanel }
    if (Test-ScriptHubFindOpen) { Invoke-ScriptHubFind }
    if ($wasModified) { Show-ScriptHubToast -Message 'Reverted to the original' }
}

function Reset-ScriptHubEditMode {
    # Leaves edit mode without touching what is on screen (the caller shows something else).
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Changes the window, not the system.')]
    param()

    $ui = $script:UI
    $ui.EditTimer.Stop()
    $ui.Editing = $false
    $ui.EditModified = $false
    $ui.RtbCode.IsReadOnly = $true
    $ui.TxtCode.IsReadOnly = $true
    $ui.CodeMap = $null
    Sync-ScriptHubEditDisplay
}

function Sync-ScriptHubEditDisplay {
    [CmdletBinding()]
    param()

    $ui = $script:UI
    if ($ui.Editing) {
        $ui.TxtEditGlyph.Text = [string][char]0xE7A7   # undo
        $ui.TxtEditLabel.Text = 'Revert'
        $ui.BtnEdit.ToolTip = 'Discard your edits and show the original (Ctrl+E)'
        $ui.EditBanner.Visibility = [System.Windows.Visibility]::Visible
        $ui.TxtEditState.Text = $(if ($ui.EditModified) { 'Modified' } else { 'No changes yet' })
    }
    else {
        $ui.TxtEditGlyph.Text = [string][char]0xE70F   # pencil
        $ui.TxtEditLabel.Text = 'Edit'
        $ui.BtnEdit.ToolTip = 'Edit a copy before running it (Ctrl+E). Changes are never saved to the repo.'
        $ui.EditBanner.Visibility = [System.Windows.Visibility]::Collapsed
    }
    $ui.MdModeHost.IsEnabled = -not $ui.Editing   # Preview would show the original, not the edits
    if ($ui.CurrentMeta) { Sync-ScriptHubRunState }
}

function Get-ScriptHubEditorText {
    # The text being edited, with "`n" line breaks.
    [CmdletBinding()]
    [OutputType([string])]
    param()

    $ui = $script:UI
    if ($ui.Current.IsLarge) { return ($ui.TxtCode.Text -replace "`r`n?", "`n") }
    return (Get-ScriptHubCodeMap).Text
}

function Get-ScriptHubCurrentText {
    # What Copy, Run and VS Code use: the edited text when there are edits, else the file.
    [CmdletBinding()]
    [OutputType([string])]
    param()

    $ui = $script:UI
    if ($ui.Editing -and $ui.EditModified) { return ((Get-ScriptHubEditorText) -replace "`n", "`r`n") }
    return $ui.Current.Text
}

function Sync-ScriptHubEditState {
    # Runs a moment after typing stops: Modified flag, line numbers, page width, find results, and the
    # parameter form when the param() block changed.
    [CmdletBinding()]
    param()

    $ui = $script:UI
    $ui.EditTimer.Stop()
    if (-not $ui.Editing -or $null -eq $ui.Current) { return }
    $text = Get-ScriptHubEditorText
    $ui.EditModified = ($text -ne $ui.EditOriginal)

    if (-not $ui.Current.IsLarge) {
        $lines = $text.Split([char]10)
        if ($lines.Length -ne $ui.EditLineCount) {
            $gutter = Build-ScriptHubGutter -LineCount $lines.Length
            $ui.RtbGutter.Document = $gutter.Document
            $ui.RtbGutter.Width = $gutter.Width
            $ui.EditLineCount = $lines.Length
            $scroll = Get-ScriptHubCodeScroll
            if ($scroll) {
                $null = $ui.Window.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Loaded, [Action[double]] {
                        param($top)
                        $script:UI.RtbGutter.ScrollToVerticalOffset($top)
                    }, $scroll.VerticalOffset)
            }
        }
        $width = (Get-ScriptHubCodePageWidth -Lines $lines) + 40 * (Get-ScriptHubCodeCharWidth)
        if ($width -gt $ui.RtbCode.Document.PageWidth) { $ui.RtbCode.Document.PageWidth = $width }
    }

    Sync-ScriptHubEditDisplay
    if (Test-ScriptHubFindOpen) { Invoke-ScriptHubFind }
    if ($ui.Current.Node.Extension -eq '.ps1' -and $ui.CurrentMeta) {
        $meta = Get-ScriptHubScriptInfo -Text $text -Path $ui.Current.Node.FullPath
        if ((Get-ScriptHubParameterSignature -Metadata $meta) -ne (Get-ScriptHubParameterSignature -Metadata $ui.CurrentMeta)) {
            Sync-ScriptHubRunPanel -Metadata $meta
        }
    }
}

function Get-ScriptHubParameterSignature {
    # Names, kinds and sets of a script's parameters: when this changes, the form is rebuilt.
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory = $true)][pscustomobject]$Metadata)

    $parts = foreach ($parameter in @($Metadata.Parameters)) {
        $sets = @($parameter.SetInfo | ForEach-Object { '{0}={1}' -f $_.Set, $_.Mandatory }) -join ','
        '{0}:{1}:{2}:{3}' -f $parameter.Name, $parameter.Kind, $sets, (@($parameter.Choices) -join '|')
    }
    return ((@($parts) -join ';') + '#' + (@($Metadata.ParameterSets) -join ','))
}

function Confirm-ScriptHubDiscardEdit {
    # $true when there are no edits, or the user agrees to lose them (edit mode then ends).
    [CmdletBinding()]
    [OutputType([bool])]
    param()

    $ui = $script:UI
    if ($null -eq $ui -or -not $ui.Editing) { return $true }
    if ($ui.EditTimer.IsEnabled) { Sync-ScriptHubEditState }
    if ($ui.EditModified) {
        $answer = [System.Windows.MessageBox]::Show($ui.Window, ("You edited {0}. Discard your changes?" -f $ui.Current.Node.Name), 'ScriptHub',
            [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Warning, [System.Windows.MessageBoxResult]::No)
        if ($answer -ne [System.Windows.MessageBoxResult]::Yes) { return $false }
    }
    Reset-ScriptHubEditMode
    return $true
}

# ---------------------------------------------------------------- VS Code, GitHub, More menu

function Sync-ScriptHubViewerButton {
    # Enables the viewer header buttons for the file on screen.
    [CmdletBinding()]
    param()

    $ui = $script:UI
    $hasFile = ($null -ne $ui.Current)
    $ui.BtnFind.IsEnabled = $hasFile
    $ui.BtnEdit.IsEnabled = $hasFile
    $ui.BtnVSCode.Visibility = $(if ($ui.Environment.VSCodePath) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed })
    $ui.BtnVSCode.IsEnabled = $hasFile
    $ui.BtnGitHub.Visibility = $(if ($ui.Source.Kind -eq 'GitHub') { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed })
    $ui.BtnGitHub.IsEnabled = $hasFile
}

function Open-ScriptHubInVSCode {
    # Local files open in place. Downloaded files and edits open as a copy in %TEMP%, so nothing changes the
    # offline cache (that would break the integrity check) and edits stay out of the repo.
    [CmdletBinding()]
    param()

    $ui = $script:UI
    $exe = $ui.Environment.VSCodePath
    if (-not $exe -or $null -eq $ui.Current) { return }
    $node = $ui.Current.Node
    $edited = ($ui.Editing -and $ui.EditModified)
    $path = $node.FullPath
    if ($edited -or $ui.Source.Kind -eq 'GitHub') {
        $root = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath 'ScriptHub\open'
        Clear-ScriptHubOldRunFolder -RunRoot $root
        $folder = Join-Path -Path $root -ChildPath ([guid]::NewGuid().ToString())
        $null = [System.IO.Directory]::CreateDirectory($folder)
        $copy = Join-Path -Path $folder -ChildPath $node.Name
        if ($edited) { [System.IO.File]::WriteAllText($copy, (Get-ScriptHubCurrentText), (New-Object System.Text.UTF8Encoding -ArgumentList $true)) }
        else { [System.IO.File]::Copy($path, $copy) }
        $path = $copy
    }
    if ($exe.EndsWith('.cmd', [System.StringComparison]::OrdinalIgnoreCase)) {
        Start-Process -FilePath $exe -ArgumentList ('"{0}"' -f $path) -WindowStyle Hidden
    }
    else { Start-Process -FilePath $exe -ArgumentList ('"{0}"' -f $path) }
    Show-ScriptHubToast -Message $(if ($path -ne $node.FullPath) { 'Opened a copy in VS Code' } else { 'Opened in VS Code' })
}

function Show-ScriptHubMoreMenu {
    [CmdletBinding()]
    param()

    $ui = $script:UI
    $menu = New-Object System.Windows.Controls.ContextMenu
    Add-ScriptHubMenuItem -Menu $menu -Header 'Clear downloaded copies...' -Glyph 0xE74D -Action 'clearCache' `
        -Tooltip 'Removes the offline copies of GitHub repos. The one on screen is kept.'
    Add-ScriptHubMenuItem -Menu $menu -Header 'Open ScriptHub data folder' -Glyph 0xE838 -Action 'openDataFolder' `
        -Tooltip 'Settings, run history and the download cache'
    $null = $menu.Items.Add((New-Object System.Windows.Controls.Separator))
    Add-ScriptHubMenuItem -Menu $menu -Header 'About ScriptHub' -Glyph 0xE946 -Gesture 'F1' -Action 'about'
    # Attached to the button so the menu finds the window's styles.
    $ui.BtnMore.ContextMenu = $menu
    $menu.PlacementTarget = $ui.BtnMore
    $menu.Placement = [System.Windows.Controls.Primitives.PlacementMode]::Bottom
    $menu.IsOpen = $true
}

function Clear-ScriptHubCacheFromMenu {
    [CmdletBinding()]
    param()

    $ui = $script:UI
    $answer = [System.Windows.MessageBox]::Show($ui.Window,
        "Remove ScriptHub's downloaded copies of GitHub repos?`n`nThe copy on screen is kept. Other repos are downloaded again the next time you open them.",
        'ScriptHub', [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Question, [System.Windows.MessageBoxResult]::No)
    if ($answer -ne [System.Windows.MessageBoxResult]::Yes) { return }
    $keep = $(if ($ui.Source.Kind -eq 'GitHub') { [string]$ui.Source.RepoRoot } else { '' })
    $removed = Remove-ScriptHubCachedCopy -Keep $keep
    if ($removed.Count -eq 0) { Show-ScriptHubToast -Message 'Nothing to remove' }
    else { Show-ScriptHubToast -Message ('Removed {0} downloaded {1} ({2})' -f $removed.Count, $(if ($removed.Count -eq 1) { 'copy' } else { 'copies' }), (Format-ScriptHubFileSize -Bytes $removed.Bytes)) }
}
