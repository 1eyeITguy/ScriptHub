#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.5.0' }
# Smoke tests for the WPF document builders (no window is shown). WPF needs an STA thread, so these
# are skipped when Pester runs on an MTA thread.

BeforeDiscovery {
    $isSta = [System.Threading.Thread]::CurrentThread.GetApartmentState() -eq [System.Threading.ApartmentState]::STA
}

BeforeAll {
    $repoRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $repoRoot 'src\ScriptHub\ScriptHub.psd1') -Force
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml
    $fixture = Join-Path $PSScriptRoot 'fixtures\sample-scripts'
}

AfterAll {
    Remove-Module ScriptHub -Force -ErrorAction SilentlyContinue
}

Describe 'WPF document builders' -Skip:(-not $isSta) {
    It 'builds a highlighted code document with a gutter for every fixture text file' {
        $results = InModuleScope ScriptHub -Parameters @{ Root = $fixture } {
            param($Root)
            $tree = Get-ScriptTree -Root $Root
            foreach ($file in @(Get-ScriptTreeNode -Tree $tree -FilesOnly)) {
                $content = Get-ScriptHubFileText -Path $file.FullPath
                $code = Build-ScriptHubCodeDocument -Text $content.Text -Language (Get-ScriptHubLanguage -Name $file.Extension)
                $expectedLines = [regex]::Split($content.Text, '\r\n|\n|\r').Length
                [pscustomobject]@{ Path = $file.RelativePath; Ok = ($code.LineCount -eq $expectedLines -and $code.Document.Blocks.Count -eq 1); Lines = $code.LineCount }
            }
        }
        @($results).Count | Should -BeGreaterThan 5
        @($results | Where-Object { -not $_.Ok }) | Should -BeNullOrEmpty
    }

    It 'keeps the document text identical to the source text' {
        $text = "function A {`r`n    'x' # c`r`n}`r`n"
        $roundTrip = InModuleScope ScriptHub -Parameters @{ Text = $text } {
            param($Text)
            $code = Build-ScriptHubCodeDocument -Text $Text -Language 'powershell'
            $range = New-Object System.Windows.Documents.TextRange -ArgumentList $code.Document.ContentStart, $code.Document.ContentEnd
            $range.Text
        }
        ($roundTrip -replace '\r\n', "`n").TrimEnd("`n") | Should -Be (($text -replace '\r\n', "`n").TrimEnd("`n"))
    }

    It 'maps document text to positions, across colored runs and added paragraphs' {
        $result = InModuleScope ScriptHub {
            $text = "`$a = 'x' # one`r`nGet-Item `$a`r`n"
            $code = Build-ScriptHubCodeDocument -Text $text -Language 'powershell'
            $doc = $code.Document
            # A line added in edit mode (Enter) is a new paragraph: it gets the document's line height, no margin.
            $added = New-Object System.Windows.Documents.Paragraph -ArgumentList (New-Object System.Windows.Documents.Run -ArgumentList 'Write-Output 1')
            $doc.Blocks.Add($added)
            $map = Get-ScriptHubDocumentMap -Document $doc
            $found = Find-ScriptHubTextMatch -Text $map.Text -Query 'item $a'
            $start = Get-ScriptHubDocumentPointer -Map $map -Offset $found.Starts[0]
            $end = Get-ScriptHubDocumentPointer -Map $map -Offset ($found.Starts[0] + $found.Lengths[0]) -End
            [pscustomobject]@{
                Text       = $map.Text
                LineStarts = $map.LineStarts
                Range      = (New-Object System.Windows.Documents.TextRange -ArgumentList $start, $end).Text
                Margin     = $added.Margin.Top
                LineHeight = $added.LineHeight
            }
        }
        $result.Text | Should -BeExactly "`$a = 'x' # one`nGet-Item `$a`n`nWrite-Output 1"
        $result.LineStarts | Should -Be @(0, 15, 27, 28)
        $result.Range | Should -BeExactly 'Item $a'
        $result.Margin | Should -Be 0
        $result.LineHeight | Should -Be 20
    }

    It 'maps every theme brush to a system color under High Contrast' {
        $result = InModuleScope ScriptHub {
            foreach ($theme in 'Dark', 'Light') {
                $dictionary = Import-ScriptHubXaml -Path (Join-Path $script:ModuleRoot ('UI\Themes\{0}.xaml' -f $theme))
                Set-ScriptHubHighContrastBrush -Dictionary $dictionary
                $system = @([System.Windows.SystemColors]::WindowColor, [System.Windows.SystemColors]::WindowTextColor, [System.Windows.SystemColors]::HighlightColor,
                    [System.Windows.SystemColors]::HighlightTextColor, [System.Windows.SystemColors]::HotTrackColor)
                [pscustomobject]@{
                    Theme      = $theme
                    Unmapped   = @($dictionary.Keys | Where-Object { $dictionary[$_] -is [System.Windows.Media.SolidColorBrush] -and $system -notcontains $dictionary[$_].Color })
                    Background = $dictionary['Brush.Background'].Color -eq [System.Windows.SystemColors]::WindowColor
                    Text       = $dictionary['Brush.Syntax.Keyword'].Color -eq [System.Windows.SystemColors]::WindowTextColor
                    Selection  = $dictionary['Brush.Selection'].Color -eq [System.Windows.SystemColors]::HighlightColor
                    SelText    = $dictionary['Brush.SelectionText'].Color -eq [System.Windows.SystemColors]::HighlightTextColor
                }
            }
        }
        foreach ($entry in $result) {
            $entry.Unmapped | Should -BeNullOrEmpty
            $entry.Background | Should -BeTrue
            $entry.Text | Should -BeTrue
            $entry.Selection | Should -BeTrue
            $entry.SelText | Should -BeTrue
        }
    }

    It 'builds a Markdown preview of the fixture README with every block type' {
        $summary = InModuleScope ScriptHub -Parameters @{ Root = $fixture } {
            param($Root)
            $path = Join-Path $Root 'README.md'
            $text = [System.IO.File]::ReadAllText($path, [System.Text.Encoding]::UTF8)
            $doc = Build-ScriptHubMarkdownDocument -Text $text -BaseDirectory $Root -RootDirectory $Root
            @($doc.Blocks | ForEach-Object { $_.GetType().Name } | Sort-Object -Unique)
        }
        foreach ($type in @('Paragraph', 'List', 'Table', 'Section', 'BlockUIContainer')) { $summary | Should -Contain $type }
    }

    It 'renders an existing relative image and alt text for a missing one' {
        $kinds = InModuleScope ScriptHub -Parameters @{ Root = $fixture } {
            param($Root)
            $context = @{ BaseDirectory = $Root; RootDirectory = $Root }
            (Build-ScriptHubMarkdownImage -Url 'images/sample.png' -Alt 'ok' -Context $context).GetType().Name
            (Build-ScriptHubMarkdownImage -Url 'images/missing.png' -Alt 'gone' -Context $context).GetType().Name
            (Build-ScriptHubMarkdownImage -Url '../../outside.png' -Alt 'nope' -Context $context).GetType().Name
        }
        $kinds | Should -Be @('InlineUIContainer', 'Run', 'Run')
    }
}
