# Small purpose-built Markdown parser (SPEC 6): a line-based block pass plus a regex inline pass.
# WPF-free. Not CommonMark: unsupported syntax falls back to plain text.
#
# Blocks ([pscustomobject] with Type plus):
#   heading   Level, Text
#   paragraph Text            (hard line breaks kept as "`n")
#   code      Language, Text
#   list      Items: @{ Level; Ordered; Start; Text; Task ($null | $true | $false) }
#   quote     Blocks
#   table     Header (string[]), Align (string[]: left|center|right), Rows (string[][])
#   rule
#
# Inlines ([pscustomobject] with Kind plus):
#   text Text | code Text | break | strong Children | emphasis Children | strike Children
#   link Url, Children | image Url, Alt

$script:MdFenceRegex = New-Object System.Text.RegularExpressions.Regex -ArgumentList '^(?<indent> {0,3})(?<fence>`{3,}|~{3,})\s*(?<info>[^`\s]*)'
$script:MdHeadingRegex = New-Object System.Text.RegularExpressions.Regex -ArgumentList '^ {0,3}(?<hashes>#{1,6})(?:[ \t]+(?<text>.*?))?(?:[ \t]+#+)?[ \t]*$'
$script:MdRuleRegex = New-Object System.Text.RegularExpressions.Regex -ArgumentList '^ {0,3}(?:(?:\*[ \t]*){3,}|(?:-[ \t]*){3,}|(?:_[ \t]*){3,})$'
$script:MdQuoteRegex = New-Object System.Text.RegularExpressions.Regex -ArgumentList '^ {0,3}> ?(?<text>.*)$'
$script:MdListRegex = New-Object System.Text.RegularExpressions.Regex -ArgumentList '^(?<indent>[ \t]*)(?<marker>[-*+]|(?<num>\d{1,9})[.)])(?:[ \t]+(?<text>.*))?$'
$script:MdTableSepRegex = New-Object System.Text.RegularExpressions.Regex -ArgumentList '^ {0,3}\|?[ \t]*:?-+:?[ \t]*(?:\|[ \t]*:?-+:?[ \t]*)*\|?[ \t]*$'
$script:MdSetextRegex = New-Object System.Text.RegularExpressions.Regex -ArgumentList '^ {0,3}(?<ch>=+|-+)[ \t]*$'
$script:MdTaskRegex = New-Object System.Text.RegularExpressions.Regex -ArgumentList '^\[(?<mark>[ xX])\][ \t]+(?<text>.*)$'

$script:MdInlineRegex = New-Object System.Text.RegularExpressions.Regex -ArgumentList (
    '\\(?<esc>[\\`*_{}\[\]()#+\-.!|>~<])' +
    '|(?<codeticks>`+)(?<code>.+?)\k<codeticks>' +
    '|!\[(?<alt>[^\]]*)\]\((?<src>[^)\s]+)(?:[ \t]+"[^"]*")?\)' +
    '|\[(?<ltext>(?:[^\[\]]|\[[^\]]*\])+)\]\((?<href>[^)\s]+)(?:[ \t]+"[^"]*")?\)' +
    '|<(?<auto>(?:https?|mailto):[^>\s]+)>' +
    '|(?<sem>\*\*\*|___)(?<semtext>.+?)\k<sem>' +
    '|\*\*(?<strong1>.+?)\*\*' +
    '|(?<![\w])__(?<strong2>.+?)__(?![\w])' +
    '|\*(?<em1>[^\s*](?:.*?[^\s*])?)\*' +
    '|(?<![\w])_(?<em2>[^\s_](?:.*?[^\s_])?)_(?![\w])' +
    '|~~(?<strike>.+?)~~' +
    '|(?<br>\n)' +
    '|(?<url>https?://[^\s<>()]*[^\s<>().,;:!?''"*_])'
)

function ConvertFrom-ScriptHubMarkdown {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param([Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text)

    $lines = [regex]::Split($Text, '\r\n|\n|\r')
    ConvertFrom-ScriptHubMarkdownLine -Lines $lines
}

function ConvertFrom-ScriptHubMarkdownLine {
    # Block pass over an array of lines (also used recursively for block quotes).
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param([Parameter(Mandatory = $true)][AllowEmptyCollection()][AllowEmptyString()][string[]]$Lines)

    $blocks = New-Object System.Collections.Generic.List[object]
    $paragraph = New-Object System.Collections.Generic.List[string]
    $count = $Lines.Count
    $i = 0

    while ($i -lt $count) {
        $line = $Lines[$i]

        if ([string]::IsNullOrWhiteSpace($line)) {
            Complete-ScriptHubMarkdownParagraph -Paragraph $paragraph -Blocks $blocks
            $i++
            continue
        }

        # Setext heading: a paragraph line followed by === or ---
        if ($paragraph.Count -gt 0) {
            $setext = $script:MdSetextRegex.Match($line)
            if ($setext.Success) {
                $level = if ($setext.Groups['ch'].Value[0] -eq '=') { 1 } else { 2 }
                $blocks.Add([pscustomobject]@{ Type = 'heading'; Level = $level; Text = (($paragraph.ToArray() | ForEach-Object { $_.Trim() }) -join ' ') })
                $paragraph.Clear()
                $i++
                continue
            }
        }

        $fence = $script:MdFenceRegex.Match($line)
        if ($fence.Success) {
            Complete-ScriptHubMarkdownParagraph -Paragraph $paragraph -Blocks $blocks
            $fenceText = $fence.Groups['fence'].Value
            $indent = $fence.Groups['indent'].Value.Length
            $closing = New-Object System.Text.RegularExpressions.Regex -ArgumentList ('^ {0,3}' + [regex]::Escape($fenceText.Substring(0, 1)) + '{' + $fenceText.Length + ',}[ \t]*$')
            $codeLines = New-Object System.Collections.Generic.List[string]
            $i++
            while ($i -lt $count -and -not $closing.IsMatch($Lines[$i])) {
                $codeLine = $Lines[$i]
                # Remove up to the fence's own indentation, as CommonMark does.
                $strip = 0
                while ($strip -lt $indent -and $strip -lt $codeLine.Length -and $codeLine[$strip] -eq ' ') { $strip++ }
                $codeLines.Add($codeLine.Substring($strip))
                $i++
            }
            $i++   # closing fence (or end of input)
            $blocks.Add([pscustomobject]@{ Type = 'code'; Language = $fence.Groups['info'].Value; Text = ($codeLines.ToArray() -join "`n") })
            continue
        }

        $heading = $script:MdHeadingRegex.Match($line)
        if ($heading.Success) {
            Complete-ScriptHubMarkdownParagraph -Paragraph $paragraph -Blocks $blocks
            $blocks.Add([pscustomobject]@{ Type = 'heading'; Level = $heading.Groups['hashes'].Value.Length; Text = $heading.Groups['text'].Value })
            $i++
            continue
        }

        if ($script:MdRuleRegex.IsMatch($line)) {
            Complete-ScriptHubMarkdownParagraph -Paragraph $paragraph -Blocks $blocks
            $blocks.Add([pscustomobject]@{ Type = 'rule' })
            $i++
            continue
        }

        if ($script:MdQuoteRegex.IsMatch($line)) {
            Complete-ScriptHubMarkdownParagraph -Paragraph $paragraph -Blocks $blocks
            $quoteLines = New-Object System.Collections.Generic.List[string]
            while ($i -lt $count) {
                $q = $script:MdQuoteRegex.Match($Lines[$i])
                if (-not $q.Success) { break }
                $quoteLines.Add($q.Groups['text'].Value)
                $i++
            }
            $inner = @(ConvertFrom-ScriptHubMarkdownLine -Lines $quoteLines.ToArray())
            $blocks.Add([pscustomobject]@{ Type = 'quote'; Blocks = $inner })
            continue
        }

        # Table: a row with pipes followed by a separator row.
        if ($line.Contains('|') -and ($i + 1) -lt $count -and $script:MdTableSepRegex.IsMatch($Lines[$i + 1]) -and $Lines[$i + 1].Contains('-')) {
            Complete-ScriptHubMarkdownParagraph -Paragraph $paragraph -Blocks $blocks
            $header = Split-ScriptHubMarkdownTableRow -Line $line
            $align = @(Split-ScriptHubMarkdownTableRow -Line $Lines[$i + 1] | ForEach-Object {
                    $cell = $_.Trim()
                    if ($cell.StartsWith(':') -and $cell.EndsWith(':')) { 'center' }
                    elseif ($cell.EndsWith(':')) { 'right' }
                    else { 'left' }
                })
            $rows = New-Object System.Collections.Generic.List[object]
            $i += 2
            while ($i -lt $count -and -not [string]::IsNullOrWhiteSpace($Lines[$i]) -and $Lines[$i].Contains('|')) {
                $rows.Add([string[]]@(Split-ScriptHubMarkdownTableRow -Line $Lines[$i]))
                $i++
            }
            $blocks.Add([pscustomobject]@{ Type = 'table'; Header = [string[]]@($header); Align = [string[]]$align; Rows = $rows.ToArray() })
            continue
        }

        $listMatch = $script:MdListRegex.Match($line)
        # A "1." line can't interrupt a paragraph unless it starts at 1 (CommonMark); bullets can.
        if ($listMatch.Success -and ($paragraph.Count -eq 0 -or -not $listMatch.Groups['num'].Success -or $listMatch.Groups['num'].Value -eq '1')) {
            Complete-ScriptHubMarkdownParagraph -Paragraph $paragraph -Blocks $blocks
            $result = Read-ScriptHubMarkdownList -Lines $Lines -Index $i
            $blocks.Add($result.Block)
            $i = $result.NextIndex
            continue
        }

        $paragraph.Add($line)
        $i++
    }

    Complete-ScriptHubMarkdownParagraph -Paragraph $paragraph -Blocks $blocks
    $blocks.ToArray()
}

function Complete-ScriptHubMarkdownParagraph {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][System.Collections.Generic.List[string]]$Paragraph,
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][System.Collections.Generic.List[object]]$Blocks
    )

    if ($Paragraph.Count -eq 0) { return }
    $sb = New-Object System.Text.StringBuilder
    for ($n = 0; $n -lt $Paragraph.Count; $n++) {
        $raw = $Paragraph[$n]
        $isLast = ($n -eq $Paragraph.Count - 1)
        # Two trailing spaces or a trailing backslash = hard line break.
        $hardBreak = (-not $isLast) -and ($raw.EndsWith('  ') -or $raw.EndsWith('\'))
        $content = $raw.Trim()
        if ($hardBreak -and $content.EndsWith('\')) { $content = $content.Substring(0, $content.Length - 1) }
        $null = $sb.Append($content)
        if (-not $isLast) {
            if ($hardBreak) { $null = $sb.Append("`n") } else { $null = $sb.Append(' ') }
        }
    }
    $Blocks.Add([pscustomobject]@{ Type = 'paragraph'; Text = $sb.ToString() })
    $Paragraph.Clear()
}

function Split-ScriptHubMarkdownTableRow {
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory = $true)][string]$Line)

    $row = $Line.Trim()
    if ($row.StartsWith('|')) { $row = $row.Substring(1) }
    if ($row.EndsWith('|') -and -not $row.EndsWith('\|')) { $row = $row.Substring(0, $row.Length - 1) }
    # Split on pipes that aren't escaped.
    foreach ($cell in [regex]::Split($row, '(?<!\\)\|')) {
        $cell.Trim().Replace('\|', '|')
    }
}

function Read-ScriptHubMarkdownList {
    # Reads consecutive list items (any nesting) starting at Index. Returns @{ Block; NextIndex }.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][AllowEmptyString()][string[]]$Lines,
        [Parameter(Mandatory = $true)][int]$Index
    )

    $items = New-Object System.Collections.Generic.List[object]
    $indentStack = New-Object System.Collections.Generic.List[int]
    $i = $Index
    $count = $Lines.Count
    $topMarker = $null

    while ($i -lt $count) {
        $line = $Lines[$i]
        $m = $script:MdListRegex.Match($line)

        if ($m.Success) {
            $indent = $m.Groups['indent'].Value.Replace("`t", '    ').Length

            # A different marker type at the top level ("-" vs "*", or "1." vs "1)") starts a new list.
            $markerType = $m.Groups['marker'].Value
            if ($m.Groups['num'].Success) { $markerType = 'n' + $markerType.Substring($markerType.Length - 1) }
            $isTopLevel = ($indentStack.Count -eq 0 -or $indent -le $indentStack[0])
            if ($isTopLevel) {
                if ($null -eq $topMarker) { $topMarker = $markerType }
                elseif ($markerType -ne $topMarker) { break }
            }

            # Level = how many open indents are strictly smaller than this one.
            while ($indentStack.Count -gt 0 -and $indentStack[$indentStack.Count - 1] -gt $indent) { $indentStack.RemoveAt($indentStack.Count - 1) }
            if ($indentStack.Count -eq 0 -or $indentStack[$indentStack.Count - 1] -lt $indent) { $indentStack.Add($indent) }
            $level = $indentStack.Count - 1

            $text = $m.Groups['text'].Value
            $task = $null
            $taskMatch = $script:MdTaskRegex.Match($text)
            if ($taskMatch.Success) {
                $task = ($taskMatch.Groups['mark'].Value -ne ' ')
                $text = $taskMatch.Groups['text'].Value
            }
            $ordered = $m.Groups['num'].Success
            $start = if ($ordered) { [int]$m.Groups['num'].Value } else { 1 }
            $items.Add([pscustomobject]@{ Level = $level; Ordered = $ordered; Start = $start; Text = $text.Trim(); Task = $task })
            $i++
            continue
        }

        if ([string]::IsNullOrWhiteSpace($line)) {
            # A blank line continues the list only if the next non-blank line is another item or indented text.
            $j = $i + 1
            while ($j -lt $count -and [string]::IsNullOrWhiteSpace($Lines[$j])) { $j++ }
            if ($j -lt $count -and ($script:MdListRegex.IsMatch($Lines[$j]) -or $Lines[$j] -match '^(?: {2,}|\t)\S')) { $i = $j; continue }
            break
        }

        # Indented (or lazy) continuation text belongs to the previous item, unless it starts another block.
        if ($items.Count -gt 0 -and -not $script:MdFenceRegex.IsMatch($line) -and -not $script:MdHeadingRegex.IsMatch($line) -and
            -not $script:MdQuoteRegex.IsMatch($line) -and -not $script:MdRuleRegex.IsMatch($line)) {
            $last = $items[$items.Count - 1]
            $last.Text = ($last.Text + ' ' + $line.Trim()).Trim()
            $i++
            continue
        }
        break
    }

    return @{
        Block     = [pscustomobject]@{ Type = 'list'; Items = $items.ToArray() }
        NextIndex = $i
    }
}

function ConvertFrom-ScriptHubMarkdownInline {
    # Inline pass. Emphasis, strike and link text are parsed recursively.
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param([Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text)

    $pos = 0
    foreach ($m in $script:MdInlineRegex.Matches($Text)) {
        if ($m.Index -gt $pos) { [pscustomobject]@{ Kind = 'text'; Text = $Text.Substring($pos, $m.Index - $pos) } }
        $g = $m.Groups
        if ($g['esc'].Success) { [pscustomobject]@{ Kind = 'text'; Text = $g['esc'].Value } }
        elseif ($g['code'].Success) { [pscustomobject]@{ Kind = 'code'; Text = $g['code'].Value.Trim() } }
        elseif ($g['src'].Success) { [pscustomobject]@{ Kind = 'image'; Url = $g['src'].Value; Alt = $g['alt'].Value } }
        elseif ($g['href'].Success) { [pscustomobject]@{ Kind = 'link'; Url = $g['href'].Value; Children = @(ConvertFrom-ScriptHubMarkdownInline -Text $g['ltext'].Value) } }
        elseif ($g['auto'].Success) { [pscustomobject]@{ Kind = 'link'; Url = $g['auto'].Value; Children = @([pscustomobject]@{ Kind = 'text'; Text = $g['auto'].Value }) } }
        elseif ($g['semtext'].Success) {
            $inner = [pscustomobject]@{ Kind = 'emphasis'; Children = @(ConvertFrom-ScriptHubMarkdownInline -Text $g['semtext'].Value) }
            [pscustomobject]@{ Kind = 'strong'; Children = @($inner) }
        }
        elseif ($g['strong1'].Success) { [pscustomobject]@{ Kind = 'strong'; Children = @(ConvertFrom-ScriptHubMarkdownInline -Text $g['strong1'].Value) } }
        elseif ($g['strong2'].Success) { [pscustomobject]@{ Kind = 'strong'; Children = @(ConvertFrom-ScriptHubMarkdownInline -Text $g['strong2'].Value) } }
        elseif ($g['em1'].Success) { [pscustomobject]@{ Kind = 'emphasis'; Children = @(ConvertFrom-ScriptHubMarkdownInline -Text $g['em1'].Value) } }
        elseif ($g['em2'].Success) { [pscustomobject]@{ Kind = 'emphasis'; Children = @(ConvertFrom-ScriptHubMarkdownInline -Text $g['em2'].Value) } }
        elseif ($g['strike'].Success) { [pscustomobject]@{ Kind = 'strike'; Children = @(ConvertFrom-ScriptHubMarkdownInline -Text $g['strike'].Value) } }
        elseif ($g['br'].Success) { [pscustomobject]@{ Kind = 'break' } }
        elseif ($g['url'].Success) { [pscustomobject]@{ Kind = 'link'; Url = $g['url'].Value; Children = @([pscustomobject]@{ Kind = 'text'; Text = $g['url'].Value }) } }
        $pos = $m.Index + $m.Length
    }
    if ($pos -lt $Text.Length) { [pscustomobject]@{ Kind = 'text'; Text = $Text.Substring($pos) } }
}
