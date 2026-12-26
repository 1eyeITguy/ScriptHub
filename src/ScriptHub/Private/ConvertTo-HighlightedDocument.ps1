# Spans -> WPF FlowDocument. Colors are resource references, so a theme switch recolors
# already-built documents without rebuilding them.

# 20 DIP lands on whole pixels at 100, 125, 150, 175 and 200% scaling (crisp, no drift).
$script:CodeLineHeight = 20.0
$script:CodeFontSize = 13.0

# Kind -> style. Brush is a resource key ($null = inherit the document color).
$script:SyntaxStyle = @{}
foreach ($entry in @(
        @('comment', 'Brush.Syntax.Comment', $false, $false), @('keyword', 'Brush.Syntax.Keyword', $false, $false),
        @('variable', 'Brush.Syntax.Variable', $false, $false), @('string', 'Brush.Syntax.String', $false, $false),
        @('number', 'Brush.Syntax.Number', $false, $false), @('command', 'Brush.Syntax.Command', $false, $false),
        @('parameter', 'Brush.Syntax.Parameter', $false, $false), @('type', 'Brush.Syntax.Type', $false, $false),
        @('member', 'Brush.Syntax.Member', $false, $false), @('tag', 'Brush.Syntax.Tag', $false, $false),
        @('attribute', 'Brush.Syntax.Attribute', $false, $false), @('literal', 'Brush.Syntax.Literal', $false, $false),
        @('key', 'Brush.Syntax.Key', $false, $false), @('heading', 'Brush.Syntax.Heading', $true, $false),
        @('strong', $null, $true, $false), @('emphasis', $null, $false, $true),
        @('code', 'Brush.Syntax.String', $false, $false), @('link', 'Brush.Syntax.Link', $false, $false),
        @('quote', 'Brush.Syntax.Comment', $false, $false), @('listmarker', 'Brush.Syntax.ListMarker', $false, $false))) {
    $script:SyntaxStyle[$entry[0]] = [pscustomobject]@{ Brush = $entry[1]; Bold = $entry[2]; Italic = $entry[3] }
}
Remove-Variable -Name entry -ErrorAction SilentlyContinue

function Add-ScriptHubHighlightedInline {
    # Appends colored Runs (and LineBreaks) for Text to an InlineCollection (Paragraph or TextBlock).
    # Hot path: inline loop, no per-segment function calls, ::new() instead of New-Object (both are
    # many times slower in Windows PowerShell 5.1).
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$Inlines,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text,
        [AllowNull()][AllowEmptyCollection()][object[]]$Spans
    )

    $styles = $script:SyntaxStyle
    $foreground = [System.Windows.Documents.TextElement]::ForegroundProperty
    $bold = [System.Windows.FontWeights]::Bold
    $italic = [System.Windows.FontStyles]::Italic
    $lineChars = [char[]]@([char]13, [char]10)
    $textLength = $Text.Length
    $spanCount = 0
    if ($Spans) { $spanCount = $Spans.Count }

    $pos = 0
    $index = 0
    while ($pos -lt $textLength) {
        # Next segment: the gap before the next span (plain), or the span itself.
        $segEnd = $textLength
        $style = $null
        while ($index -lt $spanCount) {
            $span = $Spans[$index]
            $spanStart = [int]$span.Start
            $spanEnd = $spanStart + [int]$span.Length
            if ($spanEnd -le $pos) { $index++; continue }       # overlapped/consumed: skip
            if ($spanStart -lt $pos) { $spanStart = $pos }
            if ($spanEnd -gt $textLength) { $spanEnd = $textLength }
            if ($spanStart -gt $pos) {
                $segEnd = $spanStart                              # plain gap first
            }
            else {
                $segEnd = $spanEnd
                $style = $styles[[string]$span.Kind]
                $index++
            }
            break
        }

        $segment = $Text.Substring($pos, $segEnd - $pos)
        $pos = $segEnd

        if ($segment.IndexOfAny($lineChars) -lt 0) { $pieces = @($segment) }
        else { $pieces = [regex]::Split($segment, '\r\n|\n|\r') }

        for ($n = 0; $n -lt $pieces.Length; $n++) {
            if ($n -gt 0) { $Inlines.Add([System.Windows.Documents.LineBreak]::new()) }
            $piece = $pieces[$n]
            if ($piece.Length -eq 0) { continue }
            $run = [System.Windows.Documents.Run]::new($piece)
            if ($style) {
                if ($style.Brush) { $run.SetResourceReference($foreground, $style.Brush) }
                if ($style.Bold) { $run.FontWeight = $bold }
                if ($style.Italic) { $run.FontStyle = $italic }
            }
            $Inlines.Add($run)
        }
    }
}

function Get-ScriptHubCodeCharWidth {
    # Width of one character in the code font (monospaced), cached.
    [CmdletBinding()]
    [OutputType([double])]
    param()

    if ($script:CodeCharWidth) { return $script:CodeCharWidth }
    $width = 7.2
    try {
        $family = New-Object System.Windows.Media.FontFamily -ArgumentList 'Cascadia Mono, Cascadia Code, Consolas'
        $typeface = New-Object System.Windows.Media.Typeface -ArgumentList $family, ([System.Windows.FontStyles]::Normal), ([System.Windows.FontWeights]::Normal), ([System.Windows.FontStretches]::Normal)
        $formatted = New-Object System.Windows.Media.FormattedText -ArgumentList ('0' * 100), ([System.Globalization.CultureInfo]::InvariantCulture),
            ([System.Windows.FlowDirection]::LeftToRight), $typeface, $script:CodeFontSize, ([System.Windows.Media.Brushes]::Black), 1.0
        $width = $formatted.WidthIncludingTrailingWhitespace / 100.0
    }
    catch {
        Write-Verbose "Could not measure the code font; using an estimate. $($_.Exception.Message)"
    }
    $script:CodeCharWidth = $width
    return $width
}
$script:CodeCharWidth = $null

function New-ScriptHubCodeFlowDocument {
    # Empty code-styled FlowDocument with one fixed-line-height paragraph. The code and the gutter
    # both use this, so their lines line up exactly.
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Creates an in-memory object only.')]
    [CmdletBinding()]
    param([double]$BottomPadding = 6)

    $doc = New-Object System.Windows.Documents.FlowDocument
    $doc.FontFamily = New-Object System.Windows.Media.FontFamily -ArgumentList 'Cascadia Mono, Cascadia Code, Consolas'
    $doc.FontSize = $script:CodeFontSize
    $doc.PagePadding = New-Object System.Windows.Thickness -ArgumentList 0, 6, 0, $BottomPadding
    $doc.TextAlignment = [System.Windows.TextAlignment]::Left
    # On the document, not just the first paragraph: lines added in edit mode (Enter, paste) create new
    # paragraphs, and they must keep the same height and no margin or the gutter drifts.
    $doc.LineHeight = $script:CodeLineHeight
    $doc.LineStackingStrategy = [System.Windows.LineStackingStrategy]::BlockLineHeight
    $paragraphStyle = New-Object System.Windows.Style -ArgumentList ([System.Windows.Documents.Paragraph])
    $paragraphStyle.Setters.Add((New-Object System.Windows.Setter -ArgumentList ([System.Windows.Documents.Block]::MarginProperty), (New-Object System.Windows.Thickness -ArgumentList 0)))
    $doc.Resources.Add([System.Windows.Documents.Paragraph], $paragraphStyle)

    $doc.Blocks.Add((New-Object System.Windows.Documents.Paragraph))
    return $doc
}

function Build-ScriptHubCodeDocument {
    # Returns @{ Document; GutterDocument; GutterWidth; LineCount }.
    # The code doesn't wrap: PageWidth fits the longest line.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text,
        [Parameter(Mandatory = $true)][string]$Language
    )

    $spans = @(Get-ScriptHubSyntaxSpan -Text $Text -Language $Language)

    $doc = New-ScriptHubCodeFlowDocument
    $doc.PagePadding = New-Object System.Windows.Thickness -ArgumentList 6, 6, 8, 6
    $doc.SetResourceReference([System.Windows.Documents.TextElement]::ForegroundProperty, 'Brush.EditorText')
    Add-ScriptHubHighlightedInline -Inlines $doc.Blocks.FirstBlock.Inlines -Text $Text -Spans $spans

    $lines = [regex]::Split($Text, '\r\n|\n|\r')
    $doc.PageWidth = Get-ScriptHubCodePageWidth -Lines $lines
    $gutter = Build-ScriptHubGutter -LineCount $lines.Length

    return [pscustomobject]@{
        Document       = $doc
        GutterDocument = $gutter.Document
        GutterWidth    = $gutter.Width
        LineCount      = $lines.Length
    }
}

function Get-ScriptHubCodePageWidth {
    # The code doesn't wrap, so the page is as wide as the longest line (tabs count as 4 columns).
    [CmdletBinding()]
    [OutputType([double])]
    param([Parameter(Mandatory = $true)][AllowEmptyCollection()][AllowEmptyString()][string[]]$Lines)

    $maxColumns = 0
    foreach ($line in $Lines) {
        $columns = $line.Length
        if ($line.IndexOf("`t") -ge 0) { $columns += 3 * ($line.Split("`t").Length - 1) }
        if ($columns -gt $maxColumns) { $maxColumns = $columns }
    }
    # Measured advance >= rendered advance in Display text mode, so this never clips the longest line.
    return [Math]::Max(200.0, [Math]::Ceiling($maxColumns * (Get-ScriptHubCodeCharWidth) + 6 + 8))
}

function Build-ScriptHubGutter {
    # Line numbers, right-aligned. Extra bottom padding lets it follow the code past its horizontal scroll bar.
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][int]$LineCount)

    $gutter = New-ScriptHubCodeFlowDocument -BottomPadding 40
    $gutter.TextAlignment = [System.Windows.TextAlignment]::Right
    $gutter.SetResourceReference([System.Windows.Documents.TextElement]::ForegroundProperty, 'Brush.LineNumber')
    $numbers = New-Object System.Text.StringBuilder
    for ($n = 1; $n -le $LineCount; $n++) {
        if ($n -gt 1) { $null = $numbers.Append("`n") }
        $null = $numbers.Append($n)
    }
    Add-ScriptHubHighlightedInline -Inlines $gutter.Blocks.FirstBlock.Inlines -Text $numbers.ToString() -Spans $null
    $width = [Math]::Ceiling([Math]::Max(2, ([string]$LineCount).Length) * (Get-ScriptHubCodeCharWidth) + 28)
    $gutter.PagePadding = New-Object System.Windows.Thickness -ArgumentList 12, 6, 14, 40
    $gutter.PageWidth = $width
    return [pscustomobject]@{ Document = $gutter; Width = $width }
}
