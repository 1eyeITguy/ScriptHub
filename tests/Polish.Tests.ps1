#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.5.0' }
# Tree search, the tree display model, Favorites / Recent / last file, GitHub links (all WPF-free).
# Must pass under both powershell.exe (5.1) and pwsh (7). Keep this file ASCII.

BeforeAll {
    $repoRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $repoRoot 'src\ScriptHub\ScriptHub.psd1') -Force
    $script:Fixtures = Join-Path $repoRoot 'tests\fixtures\sample-scripts'

    function Get-TestTree {
        InModuleScope ScriptHub -Parameters @{ Root = $script:Fixtures } {
            param($Root)
            $tree = Get-ScriptTree -Root $Root
            $null = @(Add-ScriptHubTreeBadgeSlot -Tree $tree)
            # What the background badge scan stores for the search.
            foreach ($node in @(Get-ScriptTreeNode -Tree $tree -FilesOnly | Where-Object { $_.Extension -eq '.ps1' })) {
                $meta = Get-ScriptHubScriptInfo -Text ([System.IO.File]::ReadAllText($node.FullPath)) -Path $node.FullPath
                $node.SearchSynopsis = [string]$meta.Synopsis
                $node.SearchTags = [string[]]@(Get-ScriptHubSearchTag -Badges @($meta.Badges))
            }
            $tree
        }
    }
    function Get-DisplayFile {
        # Flattens display items to the relative paths of their files (depth first).
        param($Items)
        foreach ($item in @($Items)) {
            if ($item.IsFolder) { Get-DisplayFile -Items $item.Children } else { $item.RelativePath }
        }
    }
    function New-TestSource {
        param([string]$Kind = 'GitHub', [string]$SubPath = '', [string]$Root = 'C:\cache\files', [string]$RepoRoot = 'C:\cache\files')
        [pscustomobject]@{ Kind = $Kind; Owner = 'Contoso'; Repo = 'IT-Scripts'; Ref = 'main'; Sha = 'abc1234def'; SubPath = $SubPath; Root = $Root; RepoRoot = $RepoRoot; Label = 'Contoso/IT-Scripts' }
    }
}

Describe 'Search query' {
    It 'splits terms and tag: filters' {
        $q = InModuleScope ScriptHub { ConvertTo-ScriptHubSearchQuery -Text '  WiFi  tag:Admin reset ' }
        $q.Terms | Should -Be @('wifi', 'reset')
        $q.Tags | Should -Be @('admin')
        $q.IsEmpty | Should -BeFalse
        (InModuleScope ScriptHub { ConvertTo-ScriptHubSearchQuery -Text '   ' }).IsEmpty | Should -BeTrue
        (InModuleScope ScriptHub { ConvertTo-ScriptHubSearchQuery -Text 'tag:' }).IsEmpty | Should -BeTrue
    }

    It 'turns badges into tag words' {
        $badges = @(
            [pscustomobject]@{ Name = 'Admin'; Kind = 'admin' },
            [pscustomobject]@{ Name = 'PS 7+'; Kind = 'shell' },
            [pscustomobject]@{ Name = 'Read-only'; Kind = 'readonly' },
            [pscustomobject]@{ Name = 'Apps'; Kind = 'tag' })
        $tags = @(InModuleScope ScriptHub -Parameters @{ B = $badges } { param($B) Get-ScriptHubSearchTag -Badges $B })
        foreach ($expected in 'admin', 'ps7', 'pwsh', 'readonly', 'apps') { $tags | Should -Contain $expected }
    }
}

Describe 'Find in file' {
    It 'finds every match, ignoring case unless asked' {
        $r = InModuleScope ScriptHub { Find-ScriptHubTextMatch -Text 'Get-Item get-item GET-ITEM' -Query 'get-item' }
        $r.Starts | Should -Be @(0, 9, 18)
        $r.Lengths | Should -Be @(8, 8, 8)
        (InModuleScope ScriptHub { Find-ScriptHubTextMatch -Text 'Get-Item get-item' -Query 'get-item' -MatchCase }).Starts | Should -Be @(9)
    }

    It 'treats the query as text, not a pattern, unless Regex is on' {
        (InModuleScope ScriptHub { Find-ScriptHubTextMatch -Text 'a.b axb (c)' -Query 'a.b' }).Starts | Should -Be @(0)
        (InModuleScope ScriptHub { Find-ScriptHubTextMatch -Text 'a.b axb (c)' -Query 'a.b' -Regex }).Starts | Should -Be @(0, 4)
        (InModuleScope ScriptHub { Find-ScriptHubTextMatch -Text 'a.b axb (c)' -Query '(c)' }).Starts | Should -Be @(8)
    }

    It 'matches whole words, also for words that start or end with a symbol' {
        (InModuleScope ScriptHub { Find-ScriptHubTextMatch -Text '$path $pathName path' -Query 'path' -WholeWord }).Starts | Should -Be @(1, 16)
        (InModuleScope ScriptHub { Find-ScriptHubTextMatch -Text '$path $pathName' -Query '$path' -WholeWord }).Starts | Should -Be @(0)
    }

    It 'reports a bad pattern, skips empty matches and stops at the limit' {
        (InModuleScope ScriptHub { Find-ScriptHubTextMatch -Text 'x' -Query '[oops' -Regex }).Error | Should -Not -BeNullOrEmpty
        (InModuleScope ScriptHub { Find-ScriptHubTextMatch -Text "a`nb" -Query '^' -Regex }).Starts.Length | Should -Be 0
        (InModuleScope ScriptHub { Find-ScriptHubTextMatch -Text "a`nb" -Query '^\w' -Regex }).Starts | Should -Be @(0, 2)
        (InModuleScope ScriptHub { Find-ScriptHubTextMatch -Text ('ab' * 50) -Query 'a' -Limit 10 }).Starts.Length | Should -Be 10
        (InModuleScope ScriptHub { Find-ScriptHubTextMatch -Text 'abc' -Query '' }).Starts.Length | Should -Be 0
    }

    It 'finds where the next match after a position is' {
        InModuleScope ScriptHub { Get-ScriptHubLowerBound -Sorted @(3, 8, 8, 20) -Value 8 } | Should -Be 1
        InModuleScope ScriptHub { Get-ScriptHubLowerBound -Sorted @(3, 8, 8, 20) -Value 9 } | Should -Be 3
        InModuleScope ScriptHub { Get-ScriptHubLowerBound -Sorted @(3, 8, 8, 20) -Value 21 } | Should -Be 4
        InModuleScope ScriptHub { Get-ScriptHubLowerBound -Sorted @() -Value 1 } | Should -Be 0
    }
}

Describe 'Tree display model' {
    BeforeAll { $script:Tree = Get-TestTree }

    It 'shows folder icons and descriptions from scripthub.json' {
        $folders = @{ 'network' = [pscustomobject]@{ Icon = [string][char]0xE968; Description = 'Network tools' } }
        $display = InModuleScope ScriptHub -Parameters @{ T = $script:Tree; F = $folders } { param($T, $F) Get-ScriptHubTreeDisplay -Tree $T -Folders $F }
        $network = @($display.Items | Where-Object { $_.Name -eq 'Network' })[0]
        $network.HasIcon | Should -BeTrue
        $network.Icon | Should -Be ([string][char]0xE968)
        $network.Tip | Should -Be "Network`nNetwork tools"
        $install = @($display.Items | Where-Object { $_.Name -eq 'Install' })[0]
        $install.HasIcon | Should -BeFalse
        $install.Tip | Should -Be 'Install'
    }

    It 'shows the whole tree, folders collapsed, when not searching' {
        $display = InModuleScope ScriptHub -Parameters @{ T = $script:Tree } { param($T) Get-ScriptHubTreeDisplay -Tree $T }
        $display.Searching | Should -BeFalse
        @($display.Items | Where-Object { $_.Kind -eq 'folder' }).Count | Should -BeGreaterThan 0
        @($display.Items | Where-Object { $_.IsExpanded }).Count | Should -Be 0
        @(Get-DisplayFile -Items $display.Items).Count | Should -Be $script:Tree.FileCount
        # Every display node has the same properties (Set-StrictMode 2 in the module).
        $names = ($display.Items[0].PSObject.Properties.Name | Sort-Object) -join ','
        foreach ($item in $display.Items) { (($item.PSObject.Properties.Name | Sort-Object) -join ',') | Should -Be $names }
    }

    It 'filters on name and path, expanding matching folders and counting matches' {
        $display = InModuleScope ScriptHub -Parameters @{ T = $script:Tree } {
            param($T) Get-ScriptHubTreeDisplay -Tree $T -Query (ConvertTo-ScriptHubSearchQuery -Text 'net')
        }
        $files = @(Get-DisplayFile -Items $display.Items)
        $files | Should -Contain 'Network/Get-IPInfo.ps1'
        $files | Should -Contain 'Network/Cleanup/Flush DNS.ps1'   # folder name matches
        $files | Should -Not -Contain 'Install/7zip.ps1'
        $display.MatchCount | Should -Be $files.Count
        $network = $display.Items | Where-Object { $_.Name -eq 'Network' }
        $network.IsExpanded | Should -BeTrue
        $network.Detail | Should -Be ([string]$files.Count)
    }

    It 'matches the synopsis, and needs every term' {
        $one = InModuleScope ScriptHub -Parameters @{ T = $script:Tree } { param($T) Get-ScriptHubTreeDisplay -Tree $T -Query (ConvertTo-ScriptHubSearchQuery -Text 'ipv4 adapter') }
        @(Get-DisplayFile -Items $one.Items) | Should -Be @('Network/Get-IPInfo.ps1')
        $none = InModuleScope ScriptHub -Parameters @{ T = $script:Tree } { param($T) Get-ScriptHubTreeDisplay -Tree $T -Query (ConvertTo-ScriptHubSearchQuery -Text 'ipv4 zebra') }
        $none.MatchCount | Should -Be 0
        @($none.Items).Count | Should -Be 0
    }

    It 'filters by tag:' {
        $display = InModuleScope ScriptHub -Parameters @{ T = $script:Tree } { param($T) Get-ScriptHubTreeDisplay -Tree $T -Query (ConvertTo-ScriptHubSearchQuery -Text 'tag:readonly') }
        $files = @(Get-DisplayFile -Items $display.Items)
        $files | Should -Contain 'Network/Get-IPInfo.ps1'
        $files | Should -Not -Contain 'Install/7zip.ps1'
    }

    It 'shows content-search results with match counts' {
        $display = InModuleScope ScriptHub -Parameters @{ T = $script:Tree } {
            param($T) Get-ScriptHubTreeDisplay -Tree $T -ContentMatches @{ 'Network/Get-IPInfo.ps1' = 3; 'README.md' = 1 }
        }
        @(Get-DisplayFile -Items $display.Items) | Should -Be @('Network/Get-IPInfo.ps1', 'README.md')
        (($display.Items | Where-Object { $_.Name -eq 'Network' }).Children | Select-Object -First 1).Detail | Should -Be '3 matches'
        ($display.Items | Where-Object { $_.Name -eq 'README.md' }).Detail | Should -Be '1 match'
    }

    It 'adds Favorites and Recent folders on top, hiding missing files, and keeps expansion state' {
        $display = InModuleScope ScriptHub -Parameters @{ T = $script:Tree } {
            param($T)
            Get-ScriptHubTreeDisplay -Tree $T -Favorites @('Network/Get-IPInfo.ps1', 'Gone/Missing.ps1') -Recent @('Install/7zip.ps1', 'install/7ZIP.ps1') `
                -Expanded @{ 'recent:' = $false; 'tree:Install' = $true }
        }
        $display.Items[0].Kind | Should -Be 'favorites'
        @($display.Items[0].Children).Count | Should -Be 1
        $display.Items[0].Children[0].Detail | Should -Be 'Network'
        $display.Items[0].Children[0].IsFavorite | Should -BeTrue
        $display.Items[0].IsExpanded | Should -BeTrue
        $display.Items[1].Kind | Should -Be 'recent'
        @($display.Items[1].Children).Count | Should -Be 1   # duplicates (case-insensitive) collapse
        $display.Items[1].IsExpanded | Should -BeFalse
        ($display.Items | Where-Object { $_.Name -eq 'Install' }).IsExpanded | Should -BeTrue
        # The real tree marks the favorite too.
        $network = $display.Items | Where-Object { $_.Name -eq 'Network' }
        ($network.Children | Where-Object { $_.Name -eq 'Get-IPInfo.ps1' }).IsFavorite | Should -BeTrue
    }

    It 'hides Favorites and Recent while searching' {
        $display = InModuleScope ScriptHub -Parameters @{ T = $script:Tree } {
            param($T) Get-ScriptHubTreeDisplay -Tree $T -Query (ConvertTo-ScriptHubSearchQuery -Text 'zip') -Favorites @('Network/Get-IPInfo.ps1')
        }
        @($display.Items | Where-Object { $_.Kind -eq 'favorites' }).Count | Should -Be 0
    }
}

Describe 'Content search' {
    It 'counts case-insensitive matches, skips binary files, and uses the cache' {
        $root = Join-Path $TestDrive 'content'
        $null = New-Item -ItemType Directory -Path (Join-Path $root 'sub') -Force
        [System.IO.File]::WriteAllText((Join-Path $root 'a.ps1'), "Restart-Computer`nrestart-computer -Force`n")
        [System.IO.File]::WriteAllText((Join-Path $root 'sub\b.md'), 'nothing here')
        [System.IO.File]::WriteAllBytes((Join-Path $root 'bin.json'), [byte[]](0x52, 0x65, 0x73, 0x00, 0x74))
        $cache = [hashtable]::Synchronized(@{})
        $results = @(InModuleScope ScriptHub -Parameters @{ R = $root; C = $cache } {
                param($R, $C) Find-ScriptHubContentMatch -Root $R -Paths @('a.ps1', 'sub/b.md', 'bin.json', 'missing.ps1') -Text 'RESTART-computer' -Cache $C
            })
        $results.Count | Should -Be 1
        $results[0].Path | Should -Be 'a.ps1'
        $results[0].Count | Should -Be 2
        $cache.Count | Should -Be 3

        # Runs from its own text, as the search runspace does (no module there).
        $text = InModuleScope ScriptHub { (Get-Command -Name 'Find-ScriptHubContentMatch' -CommandType Function).ScriptBlock.ToString() }
        $ps = [System.Management.Automation.PowerShell]::Create()
        try {
            $null = $ps.AddScript($text).AddParameter('Root', $root).AddParameter('Paths', [string[]]@('a.ps1', 'sub/b.md')).AddParameter('Text', 'here')
            $out = @($ps.Invoke())
            $out.Count | Should -Be 1
            $out[0].Path | Should -Be 'sub/b.md'
        }
        finally { $ps.Dispose() }
    }
}

Describe 'Favorites, Recent and the last file' {
    It 'keys favorites by repo and path inside the repo, so other folders and refs see them' {
        $settings = @{}
        $sub = New-TestSource -SubPath 'cloudscripts'
        InModuleScope ScriptHub -Parameters @{ S = $settings; Src = $sub } {
            param($S, $Src)
            Set-ScriptHubFavorite -Settings $S -Source $Src -RelativePath 'Deploy.ps1' -Favorite $true | Should -BeTrue
            Set-ScriptHubFavorite -Settings $S -Source $Src -RelativePath 'Wipe.ps1' -Favorite $true | Out-Null
            Set-ScriptHubFavorite -Settings $S -Source $Src -RelativePath 'Wipe.ps1' -Favorite $false | Should -BeFalse
        }
        $settings.Favorites['github:contoso/it-scripts'] | Should -Be @('cloudscripts/Deploy.ps1')

        $whole = New-TestSource
        @(InModuleScope ScriptHub -Parameters @{ S = $settings; Src = $whole } { param($S, $Src) Get-ScriptHubFavoritePath -Settings $S -Source $Src }) | Should -Be @('cloudscripts/Deploy.ps1')
        InModuleScope ScriptHub -Parameters @{ S = $settings; Src = $sub } { param($S, $Src) Test-ScriptHubFavorite -Settings $S -Source $Src -RelativePath 'deploy.ps1' } | Should -BeTrue
        $other = New-TestSource -SubPath 'other'
        @(InModuleScope ScriptHub -Parameters @{ S = $settings; Src = $other } { param($S, $Src) Get-ScriptHubFavoritePath -Settings $S -Source $Src }).Count | Should -Be 0
    }

    It 'reads favorites back from settings.json' {
        $dir = Join-Path $TestDrive 'settings-fav'
        $null = New-Item -ItemType Directory -Path $dir -Force
        $src = New-TestSource
        InModuleScope ScriptHub -Parameters @{ D = $dir; Src = $src } {
            param($D, $Src)
            $s = Read-ScriptHubSetting -Directory $D
            $null = Set-ScriptHubFavorite -Settings $s -Source $Src -RelativePath 'a/b.ps1' -Favorite $true
            Set-ScriptHubLastFile -Settings $s -Source $Src -RelativePath 'a/b.ps1'
            Save-ScriptHubSetting -Settings $s -Directory $D
            $again = Read-ScriptHubSetting -Directory $D
            @(Get-ScriptHubFavoritePath -Settings $again -Source $Src) | Should -Be @('a/b.ps1')
            Get-ScriptHubLastFile -Settings $again -Source $Src | Should -Be 'a/b.ps1'
            # Adding to a map read back from JSON works (PSCustomObject -> hashtable).
            $null = Set-ScriptHubFavorite -Settings $again -Source $Src -RelativePath 'c.ps1' -Favorite $true
            @(Get-ScriptHubFavoritePath -Settings $again -Source $Src) | Should -Be @('a/b.ps1', 'c.ps1')
        }
    }

    It 'builds Recent from the run history, newest first, honoring Remove from Recent and Clear Recent' {
        $src = New-TestSource -SubPath 'cloudscripts'
        $t0 = [datetime]::UtcNow.AddMinutes(-10)
        $history = @(
            [pscustomobject]@{ timestamp = $t0.AddMinutes(5).ToString('o'); source = 'github:Contoso/IT-Scripts/cloudscripts'; script = 'Deploy.ps1' },
            [pscustomobject]@{ timestamp = $t0.AddMinutes(4).ToString('o'); source = 'github:Contoso/IT-Scripts'; script = 'cloudscripts/Wipe.ps1' },
            [pscustomobject]@{ timestamp = $t0.AddMinutes(3).ToString('o'); source = 'github:Contoso/IT-Scripts/cloudscripts'; script = 'Deploy.ps1' },
            [pscustomobject]@{ timestamp = $t0.AddMinutes(2).ToString('o'); source = 'github:Other/Repo'; script = 'x.ps1' },
            [pscustomobject]@{ timestamp = $t0.AddMinutes(1).ToString('o'); source = 'github:Contoso/IT-Scripts'; script = 'outside/y.ps1' })
        $settings = @{}
        $recent = @(InModuleScope ScriptHub -Parameters @{ S = $settings; Src = $src; H = $history } { param($S, $Src, $H) Get-ScriptHubRecentPath -Settings $S -Source $Src -History $H })
        $recent | Should -Be @('Deploy.ps1', 'Wipe.ps1')

        InModuleScope ScriptHub -Parameters @{ S = $settings; Src = $src } { param($S, $Src) Hide-ScriptHubRecent -Settings $S -Source $Src -RelativePath 'Deploy.ps1' }
        @(InModuleScope ScriptHub -Parameters @{ S = $settings; Src = $src; H = $history } { param($S, $Src, $H) Get-ScriptHubRecentPath -Settings $S -Source $Src -History $H }) | Should -Be @('Wipe.ps1')

        # A run after "Remove from Recent" shows it again.
        $newer = @([pscustomobject]@{ timestamp = [datetime]::UtcNow.AddMinutes(1).ToString('o'); source = 'github:contoso/it-scripts/cloudscripts'; script = 'Deploy.ps1' }) + $history
        @(InModuleScope ScriptHub -Parameters @{ S = $settings; Src = $src; H = $newer } { param($S, $Src, $H) Get-ScriptHubRecentPath -Settings $S -Source $Src -History $H }) | Should -Be @('Deploy.ps1', 'Wipe.ps1')

        InModuleScope ScriptHub -Parameters @{ S = $settings; Src = $src } { param($S, $Src) Hide-ScriptHubRecent -Settings $S -Source $Src -All }
        @(InModuleScope ScriptHub -Parameters @{ S = $settings; Src = $src; H = $history } { param($S, $Src, $H) Get-ScriptHubRecentPath -Settings $S -Source $Src -History $H }).Count | Should -Be 0
    }

    It 'maps local runs by full path' {
        $src = New-TestSource -Kind 'Local' -Root 'C:\scripts\tools' -RepoRoot 'C:\scripts' -SubPath 'tools'
        $history = @(
            [pscustomobject]@{ timestamp = [datetime]::UtcNow.ToString('o'); source = 'C:\scripts'; script = 'tools/a.ps1' },
            [pscustomobject]@{ timestamp = [datetime]::UtcNow.ToString('o'); source = 'C:\scripts\tools'; script = 'sub/b.ps1' },
            [pscustomobject]@{ timestamp = [datetime]::UtcNow.ToString('o'); source = 'C:\other'; script = 'c.ps1' })
        @(InModuleScope ScriptHub -Parameters @{ Src = $src; H = $history } { param($Src, $H) Get-ScriptHubRecentPath -Settings @{} -Source $Src -History $H }) | Should -Be @('a.ps1', 'sub/b.ps1')
    }
}

Describe 'GitHub links' {
    It 'builds blob, tree and raw URLs with encoded paths and slash-separated refs' {
        $src = New-TestSource -SubPath 'cloud scripts'
        $src.Ref = 'feature/new ui'
        InModuleScope ScriptHub -Parameters @{ Src = $src } {
            param($Src)
            Get-ScriptHubGitHubUrl -Source $Src -RelativePath 'Install/7 zip.ps1' | Should -Be 'https://github.com/Contoso/IT-Scripts/blob/feature/new%20ui/cloud%20scripts/Install/7%20zip.ps1'
            Get-ScriptHubGitHubUrl -Source $Src -RelativePath 'Install' -IsFolder | Should -Be 'https://github.com/Contoso/IT-Scripts/tree/feature/new%20ui/cloud%20scripts/Install'
            Get-ScriptHubGitHubUrl -Source $Src -RelativePath 'a.ps1' -Raw | Should -Be 'https://raw.githubusercontent.com/Contoso/IT-Scripts/abc1234def/cloud%20scripts/a.ps1'
        }
    }
}

Describe 'About' {
    It 'reports version, author and links from the manifest' {
        $info = InModuleScope ScriptHub {
            Get-ScriptHubAboutInfo -Environment ([pscustomobject]@{ PSEdition = 'Desktop'; PSVersion = [version]'5.1.26100.1'; PwshVersion = $null })
        }
        $manifest = Import-PowerShellDataFile -Path (Join-Path (Split-Path -Parent $PSScriptRoot) 'src\ScriptHub\ScriptHub.psd1')
        $info.Author | Should -Be 'Matthew Miles'
        $version = [string]$manifest.ModuleVersion
        if ($manifest.PrivateData.PSData['Prerelease']) { $version += '-' + $manifest.PrivateData.PSData['Prerelease'] }
        $info.Version | Should -Be $version
        $info.VersionText | Should -Be ('Version {0}' -f $version)
        $info.ProjectUri | Should -Be 'https://github.com/1eyeITguy/ScriptHub'
        $info.ReleaseUri | Should -Be ('https://github.com/1eyeITguy/ScriptHub/releases/tag/v{0}' -f $version)
        $info.PowerShell | Should -Be 'Windows PowerShell 5.1.26100.1 (PowerShell 7 not installed)'
    }

    It 'builds the Copy details text' {
        $text = InModuleScope ScriptHub {
            $info = Get-ScriptHubAboutInfo -Environment ([pscustomobject]@{ PSEdition = 'Core'; PSVersion = [version]'7.6.1'; PwshVersion = [version]'7.6.1' })
            ConvertTo-ScriptHubAboutText -Info $info -Source 'GitHub: Contoso/IT-Scripts'
        }
        $text | Should -Match '^ScriptHub Version '
        $text | Should -Match 'PowerShell: PowerShell 7\.6\.1\r?\n'
        $text | Should -Match 'Source: GitHub: Contoso/IT-Scripts'
    }

    It 'tells a release download, a branch download and a git checkout apart (build.txt)' {
        $sha = 'cff254a' + ('0' * 57)
        $cases = @(
            @{ Text = "$sha`r`nHEAD -> main, tag: v1.0.0-beta1`r`n"; Kind = 'Release'; Branch = '' }
            @{ Text = "$sha`nHEAD -> main`n"; Kind = 'Branch'; Branch = 'main' }
            @{ Text = "$($sha.Substring(0, 40))`norigin/feature/x, tag: v1.0.0`n"; Kind = 'Branch'; Branch = 'feature/x' }
            @{ Text = "$sha`n`n"; Kind = 'Branch'; Branch = 'branch' }
            @{ Text = "`$Format:%H`$`n`$Format:%D`$`n"; Kind = 'Source'; Branch = '' }
        )
        foreach ($case in $cases) {
            $path = Join-Path $TestDrive 'build.txt'
            [System.IO.File]::WriteAllText($path, $case.Text)
            $info = InModuleScope ScriptHub -Parameters @{ P = $path } { param($P) Read-ScriptHubBuildInfo -Path $P -Version '1.0.0-beta1' }
            $info.Kind | Should -Be $case.Kind
            $info.Branch | Should -Be $case.Branch
            if ($case.Kind -ne 'Source') { $info.Commit | Should -Be 'cff254a' }
        }
        (InModuleScope ScriptHub { Read-ScriptHubBuildInfo -Path (Join-Path $TestDrive 'missing.txt') }).Kind | Should -Be 'Source'
    }

    It 'labels a branch download as such, not as the last release' {
        $labels = InModuleScope ScriptHub {
            $saved = $script:ModuleBuild
            try {
                $script:ModuleBuild = [pscustomobject]@{ Kind = 'Branch'; Commit = 'cff254a'; Branch = 'main' }
                $info = Get-ScriptHubAboutInfo -Environment ([pscustomobject]@{ PSEdition = 'Core'; PSVersion = [version]'7.6.1'; PwshVersion = [version]'7.6.1' })
                [pscustomobject]@{ Short = (Get-ScriptHubVersionLabel -Short); Long = (Get-ScriptHubVersionLabel); About = $info.VersionText; Link = $info.ReleaseUri }
            }
            finally { $script:ModuleBuild = $saved }
        }
        $labels.Short | Should -Be 'main cff254a'
        $labels.Long | Should -Match '^ScriptHub main cff254a \(after \d'
        $labels.About | Should -Match '^Latest code from main, commit cff254a \(not a release'
        $labels.Link | Should -Be 'https://github.com/1eyeITguy/ScriptHub/commits/main'
    }
}