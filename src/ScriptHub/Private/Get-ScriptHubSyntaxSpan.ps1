# Syntax tokenizing. WPF-free: returns spans, the UI layer turns them into colored Runs.
#
# Span shape: [pscustomobject]@{ Start = <int>; Length = <int>; Kind = <string> }
# Spans are sorted by Start and never overlap. Text not covered by a span is plain.
# Kinds: comment keyword variable string number command parameter type member operator
#        tag attribute literal key heading strong emphasis code link quote listmarker

$script:HighlightLimitBytes = 300KB

function Get-ScriptHubLanguage {
    # Maps a file extension (".ps1") or fence info string ("powershell") to a highlighter name.
    [CmdletBinding()]
    [OutputType([string])]
    param([AllowEmptyString()][string]$Name)

    if (-not $Name) { return 'plain' }
    $key = $Name.Trim().TrimStart('.').ToLowerInvariant()
    switch ($key) {
        { $_ -in @('ps1', 'psm1', 'psd1', 'ps1xml', 'powershell', 'pwsh', 'posh', 'ps') } { return 'powershell' }
        { $_ -in @('json', 'jsonc') } { return 'json' }
        { $_ -in @('xml', 'config', 'xaml', 'csproj', 'props', 'targets', 'html', 'htm', 'svg', 'nuspec', 'resx') } { return 'xml' }
        { $_ -in @('sh', 'bash', 'zsh', 'shell', 'ksh') } { return 'shell' }
        { $_ -in @('md', 'markdown') } { return 'markdown' }
    }
    return 'plain'
}

function Get-ScriptHubSyntaxSpan {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text,
        [Parameter(Mandatory = $true)][string]$Language
    )

    if ($Text.Length -eq 0) { return }
    switch ($Language) {
        'powershell' { Get-ScriptHubPowerShellSpan -Text $Text }
        'json' { Get-ScriptHubRegexSpan -Text $Text -Regex $script:JsonRegex }
        'xml' { Get-ScriptHubXmlSpan -Text $Text }
        'shell' { Get-ScriptHubShellSpan -Text $Text }
        'markdown' { Get-ScriptHubRegexSpan -Text $Text -Regex $script:MarkdownSourceRegex }
        default { }
    }
}

# ---------------------------------------------------------------- PowerShell (real parser tokens)
#
# Hot path: runs once per token, so it is written inline (no function calls per token, no New-Object).
# Advanced-function calls cost ~0.1-0.4 ms each in Windows PowerShell 5.1.

$script:PsTokenKind = [System.Management.Automation.Language.TokenKind]
$script:PsTokenFlag = [System.Management.Automation.Language.TokenFlags]
$script:PsKindMap = @{}
foreach ($pair in @(
        @('Comment', 'comment'), @('Variable', 'variable'), @('SplattedVariable', 'variable'),
        @('StringLiteral', 'string'), @('StringExpandable', 'string'), @('HereStringLiteral', 'string'),
        @('HereStringExpandable', 'string'), @('Number', 'number'), @('Parameter', 'parameter'))) {
    $script:PsKindMap[[int]($script:PsTokenKind::($pair[0]))] = $pair[1]
}
Remove-Variable -Name pair -ErrorAction SilentlyContinue

function Get-ScriptHubPowerShellSpan {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param([Parameter(Mandatory = $true)][string]$Text)

    $tokens = $null
    $errors = $null
    try {
        $null = [System.Management.Automation.Language.Parser]::ParseInput($Text, [ref]$tokens, [ref]$errors)
    }
    catch {
        Write-Verbose "PowerShell tokenizer failed; showing plain text. $($_.Exception.Message)"
        return
    }

    $tk = $script:PsTokenKind
    $tf = $script:PsTokenFlag
    $kNewLine = [int]$tk::NewLine; $kLineContinuation = [int]$tk::LineContinuation; $kEnd = [int]$tk::EndOfInput
    $kComment = [int]$tk::Comment; $kGeneric = [int]$tk::Generic; $kIdentifier = [int]$tk::Identifier
    $kStringExpandable = [int]$tk::StringExpandable; $kHereStringExpandable = [int]$tk::HereStringExpandable
    $kFunction = [int]$tk::Function; $kFilter = [int]$tk::Filter; $kWorkflow = [int]$tk::Workflow; $kConfiguration = [int]$tk::Configuration
    $fKeyword = [int]$tf::Keyword; $fCommand = [int]$tf::CommandName
    $fType = [int]$tf::TypeName -bor [int]$tf::AttributeName; $fMember = [int]$tf::MemberName
    $kindMap = $script:PsKindMap

    $spans = [System.Collections.Generic.List[object]]::new()
    $afterFunctionKeyword = $false
    foreach ($token in $tokens) {
        $kind = [int]$token.Kind
        if ($kind -eq $kNewLine -or $kind -eq $kLineContinuation) { continue }
        if ($kind -eq $kEnd) { break }
        $extent = $token.Extent
        $start = $extent.StartOffset
        $length = $extent.EndOffset - $start
        if ($length -le 0) { continue }

        if ($afterFunctionKeyword) {
            # The name in "function Get-Thing" is colored like a command (as in VS Code).
            $afterFunctionKeyword = $false
            if ($kind -eq $kGeneric -or $kind -eq $kIdentifier) {
                $spans.Add([pscustomobject]@{ Start = $start; Length = $length; Kind = 'command' })
                continue
            }
        }
        if ($kind -eq $kFunction -or $kind -eq $kFilter -or $kind -eq $kWorkflow -or $kind -eq $kConfiguration) { $afterFunctionKeyword = $true }

        if (($kind -eq $kStringExpandable -or $kind -eq $kHereStringExpandable) -and $null -ne $token.NestedTokens -and $token.NestedTokens.Count -gt 0) {
            Add-ScriptHubPowerShellTokenSpan -Token $token -Spans $spans   # rare: recursion is fine here
            continue
        }

        $flags = [int]$token.TokenFlags
        $name = $null
        if ($kind -eq $kComment) { $name = 'comment' }
        elseif ($flags -band $fKeyword) { $name = 'keyword' }
        else {
            $name = $kindMap[$kind]
            if ($null -eq $name) {
                if ($flags -band $fCommand) { $name = 'command' }
                elseif ($flags -band $fType) { $name = 'type' }
                elseif ($flags -band $fMember) { $name = 'member' }
            }
        }
        if ($name) { $spans.Add([pscustomobject]@{ Start = $start; Length = $length; Kind = $name }) }
    }
    $spans.ToArray()
}

function Get-ScriptHubPowerShellTokenKind {
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory = $true)][System.Management.Automation.Language.Token]$Token)

    $kind = $Token.Kind
    $flags = $Token.TokenFlags
    $tk = [System.Management.Automation.Language.TokenKind]
    $tf = [System.Management.Automation.Language.TokenFlags]

    if ($kind -eq $tk::Comment) { return 'comment' }
    if (($flags -band $tf::Keyword) -ne 0) { return 'keyword' }
    switch ($kind) {
        { $_ -eq $tk::Variable -or $_ -eq $tk::SplattedVariable } { return 'variable' }
        { $_ -eq $tk::StringLiteral -or $_ -eq $tk::StringExpandable -or $_ -eq $tk::HereStringLiteral -or $_ -eq $tk::HereStringExpandable } { return 'string' }
        { $_ -eq $tk::Number } { return 'number' }
        { $_ -eq $tk::Parameter } { return 'parameter' }
    }
    if (($flags -band $tf::CommandName) -ne 0) { return 'command' }
    if (($flags -band ($tf::TypeName -bor $tf::AttributeName)) -ne 0) { return 'type' }
    if (($flags -band $tf::MemberName) -ne 0) { return 'member' }
    return $null
}

function Add-ScriptHubPowerShellTokenSpan {
    # Expandable strings are split so "$var" and "$(...)" inside them get their own colors.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][System.Management.Automation.Language.Token]$Token,
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][System.Collections.Generic.List[object]]$Spans
    )

    $start = $Token.Extent.StartOffset
    $end = $Token.Extent.EndOffset
    if ($end -le $start) { return }

    $nested = $null
    if ($Token -is [System.Management.Automation.Language.StringExpandableToken]) { $nested = $Token.NestedTokens }

    if ($nested -and $nested.Count -gt 0) {
        $pos = $start
        foreach ($inner in $nested) {
            $innerStart = $inner.Extent.StartOffset
            if ($innerStart -lt $pos) { continue }
            if ($innerStart -gt $pos) { $Spans.Add(([pscustomobject]@{ Start = $pos; Length = ($innerStart - $pos); Kind = 'string' })) }
            # Punctuation such as "$(" and ")" yields no span and stays plain, so the structure stands out.
            Add-ScriptHubPowerShellTokenSpan -Token $inner -Spans $Spans
            if ($inner.Extent.EndOffset -gt $pos) { $pos = $inner.Extent.EndOffset }
        }
        if ($pos -lt $end) { $Spans.Add(([pscustomobject]@{ Start = $pos; Length = ($end - $pos); Kind = 'string' })) }
        return
    }

    $kindName = Get-ScriptHubPowerShellTokenKind -Token $Token
    if ($kindName) { $Spans.Add(([pscustomobject]@{ Start = $start; Length = ($end - $start); Kind = $kindName })) }
}

# ---------------------------------------------------------------- Regex highlighters

$script:RegexOptions = [System.Text.RegularExpressions.RegexOptions]::Multiline -bor [System.Text.RegularExpressions.RegexOptions]::ExplicitCapture

# Group names are the span kinds. The first group that matched wins.
$script:JsonRegex = New-Object System.Text.RegularExpressions.Regex -ArgumentList (
    '(?<comment>//[^\r\n]*|/\*[\s\S]*?\*/)' +
    '|(?<key>"(?:[^"\\\r\n]|\\.)*"(?=\s*:))' +
    '|(?<string>"(?:[^"\\\r\n]|\\.)*")' +
    '|(?<number>-?\b\d+(?:\.\d+)?(?:[eE][+-]?\d+)?\b)' +
    '|(?<literal>\b(?:true|false|null)\b)'
), $script:RegexOptions

$script:XmlOuterRegex = New-Object System.Text.RegularExpressions.Regex -ArgumentList (
    '(?<comment><!--[\s\S]*?(?:-->|\z))' +
    '|(?<string><!\[CDATA\[[\s\S]*?(?:\]\]>|\z))' +
    '|(?<tag><[^<>]*>?)' +
    '|(?<literal>&(?:#\d+|#x[0-9a-fA-F]+|\w+);)'
), $script:RegexOptions

$script:XmlTagRegex = New-Object System.Text.RegularExpressions.Regex -ArgumentList (
    '(?<tag>^<[?!]|^</?|/?>$|\?>$)' +
    '|(?<tagname>(?<=^<[?!]|^</?)[\w:.-]+)' +
    '|(?<attribute>[\w:.-]+(?=\s*=))' +
    '|(?<string>"[^"]*"?|''[^'']*''?)'
), $script:RegexOptions

$script:ShellRegex = New-Object System.Text.RegularExpressions.Regex -ArgumentList (
    '(?<comment>(?<![\w$#])#[^\r\n]*)' +
    '|(?<dstring>"(?:[^"\\]|\\.)*"?)' +
    '|(?<string>''[^'']*''?)' +
    '|(?<variable>\$\{[^}\r\n]*\}|\$[A-Za-z_]\w*|\$[0-9@#?*!$-])' +
    '|(?<keyword>\b(?:if|then|else|elif|fi|for|while|until|do|done|case|esac|in|function|select|return|local|export|readonly|declare|set|unset|shift|exit|break|continue|source)\b)' +
    '|(?<number>\b\d+\b)'
), $script:RegexOptions

$script:ShellVariableRegex = New-Object System.Text.RegularExpressions.Regex -ArgumentList (
    '\$\{[^}\r\n]*\}|\$[A-Za-z_]\w*|\$[0-9@#?*!$-]'
), $script:RegexOptions

$script:MarkdownSourceRegex = New-Object System.Text.RegularExpressions.Regex -ArgumentList (
    '(?<code>^[ ]{0,3}(?<fence>```+|~~~+)[^\r\n]*(?:\r?\n|\r)[\s\S]*?(?:^[ ]{0,3}\k<fence>[ \t]*$|\z))' +
    '|(?<comment><!--[\s\S]*?(?:-->|\z))' +
    '|(?<heading>^[ ]{0,3}#{1,6}(?:[ \t][^\r\n]*)?$)' +
    '|(?<quote>^[ ]{0,3}>[^\r\n]*)' +
    '|(?<listmarker>^[ ]{0,3}(?:[-*_][ \t]*){3,}$)' +
    '|(?<listmarker>^[ \t]*(?:[-*+]|\d{1,9}[.)])(?=[ \t]))' +
    '|(?<code>`[^`\r\n]+`)' +
    '|(?<link>!?\[[^\]\r\n]*\]\([^)\r\n]*\))' +
    '|(?<strong>\*\*[^*\r\n]+\*\*|(?<!\w)__[^_\r\n]+__(?!\w))' +
    '|(?<emphasis>\*[^*\s\r\n](?:[^*\r\n]*[^*\s\r\n])?\*|(?<!\w)_[^_\s\r\n](?:[^_\r\n]*[^_\s\r\n])?_(?!\w))'
), $script:RegexOptions

function Get-ScriptHubRegexSpan {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)][string]$Text,
        [Parameter(Mandatory = $true)][System.Text.RegularExpressions.Regex]$Regex,
        [int]$Offset = 0
    )

    $names = @($Regex.GetGroupNames() | Where-Object { $_ -ne '0' -and $_ -ne 'fence' })
    foreach ($match in $Regex.Matches($Text)) {
        if ($match.Length -eq 0) { continue }
        foreach ($name in $names) {
            if ($match.Groups[$name].Success) {
                $kindName = if ($name -eq 'tagname') { 'tag' } else { $name }
                [pscustomobject]@{ Start = ($Offset + $match.Index); Length = $match.Length; Kind = $kindName }
                break
            }
        }
    }
}

function Get-ScriptHubXmlSpan {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param([Parameter(Mandatory = $true)][string]$Text)

    foreach ($match in $script:XmlOuterRegex.Matches($Text)) {
        if ($match.Groups['tag'].Success) {
            # Color the parts of the tag: brackets/name, attribute names, attribute values.
            Get-ScriptHubRegexSpan -Text $match.Value -Regex $script:XmlTagRegex -Offset $match.Index
            continue
        }
        foreach ($name in @('comment', 'string', 'literal')) {
            if ($match.Groups[$name].Success) {
                [pscustomobject]@{ Start = $match.Index; Length = $match.Length; Kind = $name }
                break
            }
        }
    }
}

function Get-ScriptHubShellSpan {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param([Parameter(Mandatory = $true)][string]$Text)

    foreach ($match in $script:ShellRegex.Matches($Text)) {
        if ($match.Groups['dstring'].Success) {
            # Variables inside double quotes keep their own color.
            $pos = $match.Index
            $end = $match.Index + $match.Length
            foreach ($var in $script:ShellVariableRegex.Matches($match.Value)) {
                $varStart = $match.Index + $var.Index
                if ($varStart -gt $pos) { [pscustomobject]@{ Start = $pos; Length = ($varStart - $pos); Kind = 'string' } }
                [pscustomobject]@{ Start = $varStart; Length = $var.Length; Kind = 'variable' }
                $pos = $varStart + $var.Length
            }
            if ($pos -lt $end) { [pscustomobject]@{ Start = $pos; Length = ($end - $pos); Kind = 'string' } }
            continue
        }
        foreach ($name in @('comment', 'string', 'variable', 'keyword', 'number')) {
            if ($match.Groups[$name].Success) {
                [pscustomobject]@{ Start = $match.Index; Length = $match.Length; Kind = $name }
                break
            }
        }
    }
}
