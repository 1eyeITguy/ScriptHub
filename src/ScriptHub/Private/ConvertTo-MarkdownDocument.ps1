# Markdown blocks/inlines (ConvertFrom-ScriptHubMarkdown) -> WPF FlowDocument for the Preview mode.

function Build-ScriptHubMarkdownDocument {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text,
        # Folder of the Markdown file and the repo root, for relative images (never outside the root).
        [string]$BaseDirectory,
        [string]$RootDirectory
    )

    $context = @{ BaseDirectory = $BaseDirectory; RootDirectory = $RootDirectory }

    $doc = New-Object System.Windows.Documents.FlowDocument
    $doc.FontFamily = New-Object System.Windows.Media.FontFamily -ArgumentList 'Segoe UI Variable Text, Segoe UI'
    $doc.FontSize = 14
    $doc.LineHeight = 22
    $doc.PagePadding = New-Object System.Windows.Thickness -ArgumentList 32, 20, 32, 32
    $doc.MaxPageWidth = 980
    $doc.TextAlignment = [System.Windows.TextAlignment]::Left
    $doc.SetResourceReference([System.Windows.Documents.TextElement]::ForegroundProperty, 'Brush.Text')

    foreach ($block in @(ConvertFrom-ScriptHubMarkdown -Text $Text)) {
        $element = Build-ScriptHubMarkdownBlock -Block $block -Context $context
        if ($element) { $doc.Blocks.Add($element) }
    }
    if ($doc.Blocks.Count -eq 0) {
        $empty = New-Object System.Windows.Documents.Paragraph -ArgumentList (New-Object System.Windows.Documents.Run -ArgumentList '(empty file)')
        $empty.SetResourceReference([System.Windows.Documents.TextElement]::ForegroundProperty, 'Brush.TextMuted')
        $doc.Blocks.Add($empty)
    }
    return $doc
}

function Build-ScriptHubMarkdownBlock {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$Block,
        [Parameter(Mandatory = $true)][hashtable]$Context
    )

    $thickness = [System.Windows.Thickness]
    switch ($Block.Type) {
        'heading' {
            $sizes = @{ 1 = 26; 2 = 21; 3 = 17; 4 = 15; 5 = 14; 6 = 13 }
            $p = New-Object System.Windows.Documents.Paragraph
            $p.FontSize = $sizes[[int]$Block.Level]
            $p.FontWeight = [System.Windows.FontWeights]::SemiBold
            $p.LineHeight = [double]$sizes[[int]$Block.Level] * 1.35
            $p.Margin = New-Object $thickness -ArgumentList 0, 18, 0, 8
            if ($Block.Level -le 2) {
                $p.Padding = New-Object $thickness -ArgumentList 0, 0, 0, 6
                $p.BorderThickness = New-Object $thickness -ArgumentList 0, 0, 0, 1
                $p.SetResourceReference([System.Windows.Documents.Block]::BorderBrushProperty, 'Brush.Md.Rule')
            }
            if ($Block.Level -eq 6) { $p.SetResourceReference([System.Windows.Documents.TextElement]::ForegroundProperty, 'Brush.TextMuted') }
            Add-ScriptHubMarkdownInline -Inlines $p.Inlines -Text $Block.Text -Context $Context
            return $p
        }
        'paragraph' {
            $p = New-Object System.Windows.Documents.Paragraph
            $p.Margin = New-Object $thickness -ArgumentList 0, 0, 0, 12
            Add-ScriptHubMarkdownInline -Inlines $p.Inlines -Text $Block.Text -Context $Context
            return $p
        }
        'code' { return (Build-ScriptHubMarkdownCodeBlock -Code $Block.Text -Language $Block.Language) }
        'rule' {
            $p = New-Object System.Windows.Documents.Paragraph
            $p.Margin = New-Object $thickness -ArgumentList 0, 8, 0, 20
            $p.FontSize = 1
            $p.LineHeight = 1
            $p.BorderThickness = New-Object $thickness -ArgumentList 0, 0, 0, 2
            $p.SetResourceReference([System.Windows.Documents.Block]::BorderBrushProperty, 'Brush.Md.Rule')
            return $p
        }
        'quote' {
            $section = New-Object System.Windows.Documents.Section
            $section.Margin = New-Object $thickness -ArgumentList 0, 0, 0, 12
            $section.Padding = New-Object $thickness -ArgumentList 14, 2, 0, 2
            $section.BorderThickness = New-Object $thickness -ArgumentList 4, 0, 0, 0
            $section.SetResourceReference([System.Windows.Documents.Block]::BorderBrushProperty, 'Brush.Md.Quote')
            $section.SetResourceReference([System.Windows.Documents.TextElement]::ForegroundProperty, 'Brush.TextMuted')
            foreach ($inner in @($Block.Blocks)) {
                $child = Build-ScriptHubMarkdownBlock -Block $inner -Context $Context
                if ($child) { $section.Blocks.Add($child) }
            }
            if ($section.Blocks.Count -gt 0) { $section.Blocks.LastBlock.Margin = New-Object $thickness -ArgumentList 0 }
            return $section
        }
        'list' { return (Build-ScriptHubMarkdownList -Items @($Block.Items) -Context $Context) }
        'table' { return (Build-ScriptHubMarkdownTable -Block $Block -Context $Context) }
    }
    return $null
}

function Build-ScriptHubMarkdownCodeBlock {
    # Fenced code: highlighted with the same tokenizer (by fence language), with its own Copy button.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Code,
        [AllowEmptyString()][string]$Language
    )

    $border = New-Object System.Windows.Controls.Border
    $border.CornerRadius = New-Object System.Windows.CornerRadius -ArgumentList 4
    $border.BorderThickness = New-Object System.Windows.Thickness -ArgumentList 1
    $border.Padding = New-Object System.Windows.Thickness -ArgumentList 12, 10, 12, 10
    $border.SetResourceReference([System.Windows.Controls.Border]::BackgroundProperty, 'Brush.Md.CodeBlock')
    $border.SetResourceReference([System.Windows.Controls.Border]::BorderBrushProperty, 'Brush.Md.CodeBlockBorder')

    $grid = New-Object System.Windows.Controls.Grid
    $textBlock = New-Object System.Windows.Controls.TextBlock
    $textBlock.FontFamily = New-Object System.Windows.Media.FontFamily -ArgumentList 'Cascadia Mono, Cascadia Code, Consolas'
    $textBlock.FontSize = 13
    $textBlock.LineHeight = 20
    $textBlock.LineStackingStrategy = [System.Windows.LineStackingStrategy]::BlockLineHeight
    $textBlock.TextWrapping = [System.Windows.TextWrapping]::Wrap
    $textBlock.Margin = New-Object System.Windows.Thickness -ArgumentList 0, 0, 60, 0
    $textBlock.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'Brush.EditorText')
    $spans = @(Get-ScriptHubSyntaxSpan -Text $Code -Language (Get-ScriptHubLanguage -Name $Language))
    Add-ScriptHubHighlightedInline -Inlines $textBlock.Inlines -Text $Code -Spans $spans
    $null = $grid.Children.Add($textBlock)

    $button = New-Object System.Windows.Controls.Button
    $button.Content = 'Copy'
    $button.Tag = $Code
    $button.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Right
    $button.VerticalAlignment = [System.Windows.VerticalAlignment]::Top
    $button.Margin = New-Object System.Windows.Thickness -ArgumentList 0, -4, -6, 0
    $button.ToolTip = 'Copy this code block'
    [System.Windows.Automation.AutomationProperties]::SetName($button, 'Copy code block')
    $button.SetResourceReference([System.Windows.FrameworkElement]::StyleProperty, 'SmallButton')
    $button.Add_Click({
            try { Copy-ScriptHubText -Text ([string]$this.Tag) -Message 'Code block copied' } catch { Show-ScriptHubUiError -ErrorRecord $_ }
        })
    $null = $grid.Children.Add($button)
    $border.Child = $grid

    $container = New-Object System.Windows.Documents.BlockUIContainer -ArgumentList $border
    $container.Margin = New-Object System.Windows.Thickness -ArgumentList 0, 0, 0, 14
    return $container
}

function Build-ScriptHubMarkdownList {
    # Flat items with levels -> nested WPF Lists. Task items get a checkbox glyph.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][object[]]$Items,
        [Parameter(Mandatory = $true)][hashtable]$Context
    )

    $root = $null
    $stack = New-Object System.Collections.Generic.List[object]   # Lists, index = level

    foreach ($item in $Items) {
        $level = [int]$item.Level
        if ($level -gt $stack.Count) { $level = $stack.Count }   # never skip a level
        while ($stack.Count -gt $level + 1) { $stack.RemoveAt($stack.Count - 1) }

        if ($stack.Count -eq $level) {
            $list = New-Object System.Windows.Documents.List
            $list.Margin = New-Object System.Windows.Thickness -ArgumentList 0, 0, 0, $(if ($level -eq 0) { 12 } else { 0 })
            $list.Padding = New-Object System.Windows.Thickness -ArgumentList 24, 0, 0, 0
            if ($item.Ordered) {
                $list.MarkerStyle = [System.Windows.TextMarkerStyle]::Decimal
                $list.StartIndex = [Math]::Max(1, [int]$item.Start)
            }
            elseif ($null -ne $item.Task) {
                $list.MarkerStyle = [System.Windows.TextMarkerStyle]::None
            }
            else {
                $list.MarkerStyle = if ($level -eq 0) { [System.Windows.TextMarkerStyle]::Disc } elseif ($level -eq 1) { [System.Windows.TextMarkerStyle]::Circle } else { [System.Windows.TextMarkerStyle]::Square }
            }
            if ($level -eq 0) {
                $root = $list
            }
            else {
                $parent = $stack[$level - 1]
                $parentItem = $parent.ListItems.LastListItem
                if ($null -eq $parentItem) { $parentItem = New-Object System.Windows.Documents.ListItem; $parent.ListItems.Add($parentItem) }
                $parentItem.Blocks.Add($list)
            }
            $stack.Add($list)
        }

        $paragraph = New-Object System.Windows.Documents.Paragraph
        $paragraph.Margin = New-Object System.Windows.Thickness -ArgumentList 0, 1, 0, 1
        if ($null -ne $item.Task) {
            $glyph = New-Object System.Windows.Documents.Run -ArgumentList $(if ($item.Task) { [string][char]0xE73A } else { [string][char]0xE739 })
            $glyph.FontFamily = New-Object System.Windows.Media.FontFamily -ArgumentList 'Segoe Fluent Icons, Segoe MDL2 Assets'
            $glyph.SetResourceReference([System.Windows.Documents.TextElement]::ForegroundProperty, $(if ($item.Task) { 'Brush.Accent' } else { 'Brush.TextMuted' }))
            $paragraph.Inlines.Add($glyph)
            $paragraph.Inlines.Add((New-Object System.Windows.Documents.Run -ArgumentList '  '))
        }
        Add-ScriptHubMarkdownInline -Inlines $paragraph.Inlines -Text $item.Text -Context $Context
        $listItem = New-Object System.Windows.Documents.ListItem -ArgumentList $paragraph
        $stack[$stack.Count - 1].ListItems.Add($listItem)
    }
    return $root
}

function Build-ScriptHubMarkdownTable {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$Block,
        [Parameter(Mandatory = $true)][hashtable]$Context
    )

    $header = @($Block.Header)
    $columnCount = $header.Count
    foreach ($row in @($Block.Rows)) { if (@($row).Count -gt $columnCount) { $columnCount = @($row).Count } }

    $table = New-Object System.Windows.Documents.Table
    $table.CellSpacing = 0
    $table.Margin = New-Object System.Windows.Thickness -ArgumentList 0, 0, 0, 14
    $table.BorderThickness = New-Object System.Windows.Thickness -ArgumentList 1, 1, 0, 0
    $table.SetResourceReference([System.Windows.Documents.Block]::BorderBrushProperty, 'Brush.Border')
    for ($c = 0; $c -lt $columnCount; $c++) { $table.Columns.Add((New-Object System.Windows.Documents.TableColumn)) }

    $group = New-Object System.Windows.Documents.TableRowGroup
    $allRows = New-Object System.Collections.Generic.List[object]
    $allRows.Add($header)
    foreach ($row in @($Block.Rows)) { $allRows.Add(@($row)) }

    for ($r = 0; $r -lt $allRows.Count; $r++) {
        $cells = @($allRows[$r])
        $tableRow = New-Object System.Windows.Documents.TableRow
        if ($r -eq 0) {
            $tableRow.FontWeight = [System.Windows.FontWeights]::SemiBold
            $tableRow.SetResourceReference([System.Windows.Documents.TextElement]::BackgroundProperty, 'Brush.Md.TableHeader')
        }
        for ($c = 0; $c -lt $columnCount; $c++) {
            $cellText = if ($c -lt $cells.Count) { [string]$cells[$c] } else { '' }
            $paragraph = New-Object System.Windows.Documents.Paragraph
            $paragraph.Margin = New-Object System.Windows.Thickness -ArgumentList 0
            $align = if ($c -lt @($Block.Align).Count) { @($Block.Align)[$c] } else { 'left' }
            $paragraph.TextAlignment = switch ($align) { 'center' { [System.Windows.TextAlignment]::Center } 'right' { [System.Windows.TextAlignment]::Right } default { [System.Windows.TextAlignment]::Left } }
            Add-ScriptHubMarkdownInline -Inlines $paragraph.Inlines -Text $cellText -Context $Context
            $cell = New-Object System.Windows.Documents.TableCell -ArgumentList $paragraph
            $cell.Padding = New-Object System.Windows.Thickness -ArgumentList 10, 5, 10, 5
            $cell.BorderThickness = New-Object System.Windows.Thickness -ArgumentList 0, 0, 1, 1
            $cell.SetResourceReference([System.Windows.Documents.TableCell]::BorderBrushProperty, 'Brush.Border')
            $tableRow.Cells.Add($cell)
        }
        $group.Rows.Add($tableRow)
    }
    $table.RowGroups.Add($group)
    return $table
}

function Add-ScriptHubMarkdownInline {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$Inlines,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text,
        [Parameter(Mandatory = $true)][hashtable]$Context
    )

    foreach ($node in @(ConvertFrom-ScriptHubMarkdownInline -Text $Text)) {
        $inline = Build-ScriptHubMarkdownInlineElement -Node $node -Context $Context
        if ($inline) { $Inlines.Add($inline) }
    }
}

function Build-ScriptHubMarkdownInlineElement {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$Node,
        [Parameter(Mandatory = $true)][hashtable]$Context
    )

    switch ($Node.Kind) {
        'text' { return (New-Object System.Windows.Documents.Run -ArgumentList $Node.Text) }
        'break' { return (New-Object System.Windows.Documents.LineBreak) }
        'code' {
            $run = New-Object System.Windows.Documents.Run -ArgumentList ([string][char]0x2009 + $Node.Text + [string][char]0x2009)
            $run.FontFamily = New-Object System.Windows.Media.FontFamily -ArgumentList 'Cascadia Mono, Cascadia Code, Consolas'
            $run.FontSize = 13
            $run.SetResourceReference([System.Windows.Documents.TextElement]::BackgroundProperty, 'Brush.Md.CodeInline')
            return $run
        }
        'strong' { $span = New-Object System.Windows.Documents.Bold }
        'emphasis' { $span = New-Object System.Windows.Documents.Italic }
        'strike' {
            $span = New-Object System.Windows.Documents.Span
            $span.TextDecorations = [System.Windows.TextDecorations]::Strikethrough
        }
        'link' {
            $span = New-Object System.Windows.Documents.Hyperlink
            $span.Tag = $Node.Url
            $span.ToolTip = $Node.Url
            $span.Cursor = [System.Windows.Input.Cursors]::Hand
            $span.SetResourceReference([System.Windows.Documents.TextElement]::ForegroundProperty, 'Brush.Md.Link')
            $span.Add_Click({
                    try { Open-ScriptHubLink -Url ([string]$this.Tag) } catch { Show-ScriptHubUiError -ErrorRecord $_ }
                })
        }
        'image' { return (Build-ScriptHubMarkdownImage -Url $Node.Url -Alt $Node.Alt -Context $Context) }
        default { return $null }
    }

    foreach ($child in @($Node.Children)) {
        $inner = Build-ScriptHubMarkdownInlineElement -Node $child -Context $Context
        if ($inner) { $span.Inlines.Add($inner) }
    }
    return $span
}

function Build-ScriptHubMarkdownImage {
    # Shows a relative image when it exists inside the repo; otherwise its alt text.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Url,
        [AllowEmptyString()][string]$Alt,
        [Parameter(Mandatory = $true)][hashtable]$Context
    )

    $path = Resolve-ScriptHubRepoPath -Url $Url -BaseDirectory $Context.BaseDirectory -RootDirectory $Context.RootDirectory
    $imageExtensions = @('.png', '.jpg', '.jpeg', '.gif', '.bmp', '.ico')
    if ($path -and [System.IO.File]::Exists($path) -and ($imageExtensions -contains [System.IO.Path]::GetExtension($path).ToLowerInvariant())) {
        try {
            $bitmap = New-Object System.Windows.Media.Imaging.BitmapImage
            $bitmap.BeginInit()
            $bitmap.CacheOption = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
            $bitmap.UriSource = New-Object System.Uri -ArgumentList $path
            $bitmap.EndInit()
            $image = New-Object System.Windows.Controls.Image
            $image.Source = $bitmap
            $image.Stretch = [System.Windows.Media.Stretch]::Uniform
            $image.StretchDirection = [System.Windows.Controls.StretchDirection]::DownOnly
            $image.MaxWidth = 900
            $image.ToolTip = $Alt
            [System.Windows.Automation.AutomationProperties]::SetName($image, $Alt)
            return (New-Object System.Windows.Documents.InlineUIContainer -ArgumentList $image)
        }
        catch {
            Write-Verbose "Could not load image ${path}: $($_.Exception.Message)"
        }
    }

    $label = if ($Alt) { $Alt } else { $Url }
    $run = New-Object System.Windows.Documents.Run -ArgumentList ('[image: {0}]' -f $label)
    $run.FontStyle = [System.Windows.FontStyles]::Italic
    $run.SetResourceReference([System.Windows.Documents.TextElement]::ForegroundProperty, 'Brush.TextMuted')
    return $run
}

function Resolve-ScriptHubRepoPath {
    # Relative URL -> full path inside RootDirectory, or $null (absolute URLs, anchors, or paths escaping the root).
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true)][string]$Url,
        [string]$BaseDirectory,
        [string]$RootDirectory
    )

    if (-not $BaseDirectory -or -not $RootDirectory) { return $null }
    if ($Url -match '^[a-zA-Z][a-zA-Z0-9+.-]*:' -or $Url.StartsWith('#') -or $Url.StartsWith('//')) { return $null }
    $clean = ($Url -split '[?#]')[0]
    try { $clean = [System.Uri]::UnescapeDataString($clean) } catch { Write-Verbose 'Unescape failed; using the raw path.' }
    if (-not $clean) { return $null }

    $base = if ($clean.StartsWith('/')) { $RootDirectory } else { $BaseDirectory }
    $full = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($base, $clean.TrimStart('/').Replace('/', '\')))
    $root = [System.IO.Path]::GetFullPath($RootDirectory).TrimEnd('\') + '\'
    if (-not $full.StartsWith($root, [System.StringComparison]::OrdinalIgnoreCase)) { return $null }
    return $full
}
