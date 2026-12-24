#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.5.0' }
# Tokenizer tests (WPF-free). Must pass under both powershell.exe (5.1) and pwsh (7).

BeforeAll {
    $repoRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $repoRoot 'src\ScriptHub\ScriptHub.psd1') -Force

    # Returns @{ '<text of span>' = '<kind>' } (first occurrence wins) for easy assertions.
    function Get-SpanMap {
        param([string]$Text, [string]$Language)
        $spans = InModuleScope ScriptHub -Parameters @{ Text = $Text; Language = $Language } {
            param($Text, $Language)
            @(Get-ScriptHubSyntaxSpan -Text $Text -Language $Language)
        }
        $map = @{}
        foreach ($span in $spans) {
            $key = $Text.Substring($span.Start, $span.Length)
            if (-not $map.ContainsKey($key)) { $map[$key] = $span.Kind }
        }
        return $map
    }

    function Get-Span {
        param([string]$Text, [string]$Language)
        InModuleScope ScriptHub -Parameters @{ Text = $Text; Language = $Language } {
            param($Text, $Language)
            @(Get-ScriptHubSyntaxSpan -Text $Text -Language $Language)
        }
    }
}

AfterAll {
    Remove-Module ScriptHub -Force -ErrorAction SilentlyContinue
}

Describe 'Get-ScriptHubLanguage' {
    It 'maps <Name> to <Expected>' -ForEach @(
        @{ Name = '.ps1'; Expected = 'powershell' }
        @{ Name = '.PSM1'; Expected = 'powershell' }
        @{ Name = 'pwsh'; Expected = 'powershell' }
        @{ Name = '.json'; Expected = 'json' }
        @{ Name = '.xml'; Expected = 'xml' }
        @{ Name = '.config'; Expected = 'xml' }
        @{ Name = '.sh'; Expected = 'shell' }
        @{ Name = 'bash'; Expected = 'shell' }
        @{ Name = '.md'; Expected = 'markdown' }
        @{ Name = '.txt'; Expected = 'plain' }
        @{ Name = ''; Expected = 'plain' }
    ) {
        InModuleScope ScriptHub -Parameters @{ Name = $Name } { param($Name) Get-ScriptHubLanguage -Name $Name } | Should -Be $Expected
    }
}

Describe 'PowerShell highlighting' {
    BeforeAll {
        $code = @'
<# .SYNOPSIS Demo #>
function Get-Thing {
    [CmdletBinding()]
    param([string]$Name = "Hi $env:USERNAME")
    # comment
    foreach ($i in 1..3) { Write-Output -InputObject $Name.ToUpper() }
    @splat = @{}
}
'@
        $map = Get-SpanMap -Text $code -Language 'powershell'
    }

    It 'colors comments, including comment-based help' {
        $map['<# .SYNOPSIS Demo #>'] | Should -Be 'comment'
        $map['# comment'] | Should -Be 'comment'
    }
    It 'colors keywords' {
        $map['function'] | Should -Be 'keyword'
        $map['param'] | Should -Be 'keyword'
        $map['foreach'] | Should -Be 'keyword'
        $map['in'] | Should -Be 'keyword'
    }
    It 'colors the function name like a command' { $map['Get-Thing'] | Should -Be 'command' }
    It 'colors commands, parameters, members and types' {
        $map['Write-Output'] | Should -Be 'command'
        $map['-InputObject'] | Should -Be 'parameter'
        $map['ToUpper'] | Should -Be 'member'
        $map['string'] | Should -Be 'type'
        $map['CmdletBinding'] | Should -Be 'type'
    }
    It 'colors variables and numbers' {
        $map['$Name'] | Should -Be 'variable'
        $map['$i'] | Should -Be 'variable'
        $map['1'] | Should -Be 'number'
    }
    It 'splits expandable strings so embedded variables keep their color' {
        $map['"Hi '] | Should -Be 'string'
        $map['$env:USERNAME'] | Should -Be 'variable'
        $map['"'] | Should -Be 'string'
    }
    It 'returns sorted, non-overlapping spans' {
        $spans = Get-Span -Text $code -Language 'powershell'
        $spans.Count | Should -BeGreaterThan 10
        for ($n = 1; $n -lt $spans.Count; $n++) {
            $spans[$n].Start | Should -BeGreaterOrEqual ($spans[$n - 1].Start + $spans[$n - 1].Length)
        }
    }
    It 'still highlights a script with syntax errors' {
        $map2 = Get-SpanMap -Text 'function Broken { Write-Host "x"' -Language 'powershell'
        $map2['Write-Host'] | Should -Be 'command'
    }
}

Describe 'JSON highlighting' {
    It 'separates keys, strings, numbers and literals' {
        $map = Get-SpanMap -Text '{ "name": "x", "n": -1.5e3, "ok": true, "none": null }' -Language 'json'
        $map['"name"'] | Should -Be 'key'
        $map['"x"'] | Should -Be 'string'
        $map['-1.5e3'] | Should -Be 'number'
        $map['true'] | Should -Be 'literal'
        $map['null'] | Should -Be 'literal'
    }
}

Describe 'XML highlighting' {
    It 'colors tags, attributes, values, comments and entities' {
        $map = Get-SpanMap -Text '<?xml version="1.0"?><!-- c --><add key="E" value=''T'' />&amp;' -Language 'xml'
        $map['<?'] | Should -Be 'tag'
        $map['xml'] | Should -Be 'tag'
        $map['add'] | Should -Be 'tag'
        $map['version'] | Should -Be 'attribute'
        $map['"1.0"'] | Should -Be 'string'
        $map["'T'"] | Should -Be 'string'
        $map['<!-- c -->'] | Should -Be 'comment'
        $map['&amp;'] | Should -Be 'literal'
    }
}

Describe 'Shell highlighting' {
    It 'colors comments, keywords, strings and variables (also inside double quotes)' {
        $text = "#!/usr/bin/env bash`nif [ -n `"`$NAME`" ]; then echo 'hi' # note`nfi"
        $map = Get-SpanMap -Text $text -Language 'shell'
        $map['#!/usr/bin/env bash'] | Should -Be 'comment'
        $map['if'] | Should -Be 'keyword'
        $map['fi'] | Should -Be 'keyword'
        $map["'hi'"] | Should -Be 'string'
        $map['$NAME'] | Should -Be 'variable'
        $map['# note'] | Should -Be 'comment'
    }
    It 'does not treat $# as a comment' {
        $map = Get-SpanMap -Text 'echo $#' -Language 'shell'
        $map['$#'] | Should -Be 'variable'
    }
}

Describe 'Markdown source highlighting' {
    It 'colors headings, list markers, emphasis, code, links and quotes' {
        $text = "# Title`n- item **bold** and *it* ``code```n> quote`n[a](http://x)`n``````ps1`nWrite-Host`n``````"
        $map = Get-SpanMap -Text $text -Language 'markdown'
        $map['# Title'] | Should -Be 'heading'
        $map['-'] | Should -Be 'listmarker'
        $map['**bold**'] | Should -Be 'strong'
        $map['*it*'] | Should -Be 'emphasis'
        $map['`code`'] | Should -Be 'code'
        $map['> quote'] | Should -Be 'quote'
        $map['[a](http://x)'] | Should -Be 'link'
        $map["``````ps1`nWrite-Host`n``````"] | Should -Be 'code'
    }
    It 'does not italicize snake_case words' {
        $map = Get-SpanMap -Text 'use my_var_name here' -Language 'markdown'
        $map.Count | Should -Be 0
    }
}

Describe 'Plain and empty text' {
    It 'returns no spans for plain text or empty input' {
        @(Get-Span -Text 'anything' -Language 'plain').Count | Should -Be 0
        @(Get-Span -Text '' -Language 'powershell').Count | Should -Be 0
    }
}
