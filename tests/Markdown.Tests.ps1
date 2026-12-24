#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.5.0' }
# Markdown parser tests (WPF-free). Must pass under both powershell.exe (5.1) and pwsh (7).

BeforeAll {
    $repoRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $repoRoot 'src\ScriptHub\ScriptHub.psd1') -Force

    function ConvertFrom-Md {
        param([string]$Text)
        $result = @(InModuleScope ScriptHub -Parameters @{ Text = $Text } { param($Text) ConvertFrom-ScriptHubMarkdown -Text $Text })
        Write-Output -NoEnumerate $result
    }
    function ConvertFrom-MdInline {
        param([string]$Text)
        $result = @(InModuleScope ScriptHub -Parameters @{ Text = $Text } { param($Text) ConvertFrom-ScriptHubMarkdownInline -Text $Text })
        Write-Output -NoEnumerate $result
    }
}

AfterAll {
    Remove-Module ScriptHub -Force -ErrorAction SilentlyContinue
}

Describe 'Markdown blocks' {
    It 'parses ATX and setext headings' {
        $blocks = ConvertFrom-Md "# One`n### Three ###`nTwo`n---`nBig`n==="
        $blocks.Count | Should -Be 4
        $blocks[0].Type | Should -Be 'heading'; $blocks[0].Level | Should -Be 1; $blocks[0].Text | Should -Be 'One'
        $blocks[1].Level | Should -Be 3; $blocks[1].Text | Should -Be 'Three'
        $blocks[2].Level | Should -Be 2; $blocks[2].Text | Should -Be 'Two'
        $blocks[3].Level | Should -Be 1; $blocks[3].Text | Should -Be 'Big'
    }

    It 'joins paragraph lines and keeps hard breaks' {
        $blocks = ConvertFrom-Md "line one`nline two  `nline three`n`nnext"
        $blocks.Count | Should -Be 2
        $blocks[0].Text | Should -Be "line one line two`nline three"
        $blocks[1].Text | Should -Be 'next'
    }

    It 'parses fenced code with a language, keeping content verbatim' {
        $blocks = ConvertFrom-Md "``````powershell`n# not a heading`n  indented`n```````nafter"
        $blocks[0].Type | Should -Be 'code'
        $blocks[0].Language | Should -Be 'powershell'
        $blocks[0].Text | Should -Be "# not a heading`n  indented"
        $blocks[1].Type | Should -Be 'paragraph'
    }

    It 'treats an unclosed fence as code to the end' {
        $blocks = ConvertFrom-Md "~~~`ncode"
        $blocks[0].Type | Should -Be 'code'
        $blocks[0].Text | Should -Be 'code'
    }

    It 'parses nested bullet, numbered and task lists' {
        $blocks = ConvertFrom-Md "- a`n  - b`n    - c`n- d`n`n3. three`n4. four`n`n- [x] done`n- [ ] todo"
        $blocks.Count | Should -Be 3
        $items = $blocks[0].Items
        @($items | ForEach-Object { $_.Text }) | Should -Be @('a', 'b', 'c', 'd')
        @($items | ForEach-Object { $_.Level }) | Should -Be @(0, 1, 2, 0)
        $blocks[1].Items[0].Ordered | Should -BeTrue
        $blocks[1].Items[0].Start | Should -Be 3
        $blocks[2].Items[0].Task | Should -BeTrue
        $blocks[2].Items[1].Task | Should -BeFalse
        $blocks[2].Items[1].Text | Should -Be 'todo'
    }

    It 'appends continuation lines to the list item' {
        $blocks = ConvertFrom-Md "- first`n  continued`n- second"
        $blocks[0].Items[0].Text | Should -Be 'first continued'
        $blocks[0].Items.Count | Should -Be 2
    }

    It 'parses block quotes recursively' {
        $blocks = ConvertFrom-Md "> # Quoted`n> text"
        $blocks[0].Type | Should -Be 'quote'
        $blocks[0].Blocks[0].Type | Should -Be 'heading'
        $blocks[0].Blocks[1].Text | Should -Be 'text'
    }

    It 'parses tables with alignment and escaped pipes' {
        $blocks = ConvertFrom-Md "| A | B | C |`n|:--|:-:|--:|`n| 1 | a\|b | 3 |"
        $blocks[0].Type | Should -Be 'table'
        $blocks[0].Header | Should -Be @('A', 'B', 'C')
        $blocks[0].Align | Should -Be @('left', 'center', 'right')
        $blocks[0].Rows[0] | Should -Be @('1', 'a|b', '3')
    }

    It 'parses horizontal rules' {
        $blocks = ConvertFrom-Md "a`n`n***`n`nb"
        $blocks[1].Type | Should -Be 'rule'
    }

    It 'parses the fixture README without errors' {
        $path = Join-Path $PSScriptRoot 'fixtures\sample-scripts\README.md'
        $text = [System.IO.File]::ReadAllText($path, [System.Text.Encoding]::UTF8)
        $blocks = ConvertFrom-Md $text
        $types = @($blocks | ForEach-Object { $_.Type })
        foreach ($type in @('heading', 'paragraph', 'list', 'code', 'table', 'quote', 'rule')) { $types | Should -Contain $type }
    }
}

Describe 'Markdown inlines' {
    It 'parses bold, italic, code and strikethrough' {
        $nodes = ConvertFrom-MdInline 'a **b** *c* `d` ~~e~~'
        @($nodes | ForEach-Object { $_.Kind }) | Should -Be @('text', 'strong', 'text', 'emphasis', 'text', 'code', 'text', 'strike')
        $nodes[1].Children[0].Text | Should -Be 'b'
        $nodes[5].Text | Should -Be 'd'
    }

    It 'parses links, autolinks, bare URLs and images' {
        $nodes = ConvertFrom-MdInline '[site](https://example.com) <https://a.b> see https://c.d/x. ![alt](img/p.png)'
        $links = @($nodes | Where-Object { $_.Kind -eq 'link' })
        @($links | ForEach-Object { $_.Url }) | Should -Be @('https://example.com', 'https://a.b', 'https://c.d/x')
        $links[0].Children[0].Text | Should -Be 'site'
        $image = $nodes | Where-Object { $_.Kind -eq 'image' }
        $image.Url | Should -Be 'img/p.png'
        $image.Alt | Should -Be 'alt'
    }

    It 'handles nesting, escapes and snake_case' {
        $nodes = ConvertFrom-MdInline '**bold `code`** \*not\* my_var_name'
        $nodes[0].Kind | Should -Be 'strong'
        $nodes[0].Children[1].Kind | Should -Be 'code'
        (($nodes | Where-Object { $_.Kind -eq 'text' } | ForEach-Object { $_.Text }) -join '') | Should -Be ' *not* my_var_name'
    }

    It 'turns a newline into a line break' {
        $nodes = ConvertFrom-MdInline "a`nb"
        $nodes[1].Kind | Should -Be 'break'
    }
}

Describe 'Resolve-ScriptHubRepoPath' {
    It 'resolves relative paths inside the root and rejects escapes and absolute URLs' {
        InModuleScope ScriptHub {
            Resolve-ScriptHubRepoPath -Url 'images/a.png' -BaseDirectory 'C:\repo\docs' -RootDirectory 'C:\repo' | Should -Be 'C:\repo\docs\images\a.png'
            Resolve-ScriptHubRepoPath -Url '/top.png' -BaseDirectory 'C:\repo\docs' -RootDirectory 'C:\repo' | Should -Be 'C:\repo\top.png'
            Resolve-ScriptHubRepoPath -Url '../a.png' -BaseDirectory 'C:\repo\docs' -RootDirectory 'C:\repo' | Should -Be 'C:\repo\a.png'
            Resolve-ScriptHubRepoPath -Url '../../evil.png' -BaseDirectory 'C:\repo\docs' -RootDirectory 'C:\repo' | Should -BeNullOrEmpty
            Resolve-ScriptHubRepoPath -Url 'https://x/y.png' -BaseDirectory 'C:\repo' -RootDirectory 'C:\repo' | Should -BeNullOrEmpty
            Resolve-ScriptHubRepoPath -Url '#anchor' -BaseDirectory 'C:\repo' -RootDirectory 'C:\repo' | Should -BeNullOrEmpty
        }
    }
}
