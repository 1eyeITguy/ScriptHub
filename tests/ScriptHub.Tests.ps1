#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.5.0' }
# Unit tests for the WPF-free core. Must pass under both powershell.exe (5.1) and pwsh (7).

BeforeAll {
    $repoRoot = Split-Path -Parent $PSScriptRoot
    $manifestPath = Join-Path $repoRoot 'src\ScriptHub\ScriptHub.psd1'
    Import-Module $manifestPath -Force

    # Work on a copy of the fixture so runtime-only items can be added.
    $fixtureSource = Join-Path $PSScriptRoot 'fixtures\sample-scripts'
    $script:Fixture = Join-Path $TestDrive 'sample-scripts'
    Copy-Item -LiteralPath $fixtureSource -Destination $script:Fixture -Recurse

    # Empty folder, and a folder whose only file is excluded: both must be hidden.
    $null = New-Item -ItemType Directory -Path (Join-Path $script:Fixture 'Empty Folder')

    # Hidden file and a .git folder: never shown.
    $hidden = Join-Path $script:Fixture 'Install\hidden.ps1'
    [System.IO.File]::WriteAllText($hidden, 'Write-Output hidden')
    (Get-Item -LiteralPath $hidden -Force).Attributes = 'Hidden'
    $null = New-Item -ItemType Directory -Path (Join-Path $script:Fixture '.git')
    [System.IO.File]::WriteAllText((Join-Path $script:Fixture '.git\config.json'), '{}')
    [System.IO.File]::WriteAllText((Join-Path $script:Fixture '.github.json'), '{}')
    $null = New-Item -ItemType Directory -Path (Join-Path $script:Fixture '.vscode')
    [System.IO.File]::WriteAllText((Join-Path $script:Fixture '.vscode\settings.json'), '{}')

    # Large (~1 MB) script and a binary file disguised as .ps1.
    $line = '# ' + ('x' * 98) + "`r`n"
    $large = New-Object System.Text.StringBuilder
    for ($i = 0; $i -lt 10500; $i++) { $null = $large.Append($line) }
    $null = New-Item -ItemType Directory -Path (Join-Path $script:Fixture 'Large')
    [System.IO.File]::WriteAllText((Join-Path $script:Fixture 'Large\big.ps1'), $large.ToString())
    [System.IO.File]::WriteAllBytes((Join-Path $script:Fixture 'Large\binary.ps1'), [byte[]](0x4D, 0x5A, 0x90, 0x00, 0x03, 0x00, 0x00, 0x00))

    $script:SettingsDir = Join-Path $TestDrive 'settings'
    $env:SCRIPTHUB_SETTINGS_DIR = $script:SettingsDir

    $script:Tree = InModuleScope ScriptHub -Parameters @{ Root = $script:Fixture } {
        param($Root)
        Get-ScriptTree -Root $Root
    }
    $script:AllFiles = InModuleScope ScriptHub -Parameters @{ Tree = $script:Tree } {
        param($Tree)
        @(Get-ScriptTreeNode -Tree $Tree -FilesOnly | ForEach-Object { $_.RelativePath })
    }
}

AfterAll {
    Remove-Item Env:\SCRIPTHUB_SETTINGS_DIR -ErrorAction SilentlyContinue
    Remove-Module ScriptHub -Force -ErrorAction SilentlyContinue
}

Describe 'Module manifest' {
    It 'is valid and targets Windows PowerShell 5.1 and PowerShell 7' {
        $manifest = Test-ModuleManifest -Path $manifestPath -ErrorAction Stop
        $manifest.PowerShellVersion | Should -Be ([version]'5.1')
        $manifest.CompatiblePSEditions | Should -Contain 'Desktop'
        $manifest.CompatiblePSEditions | Should -Contain 'Core'
    }

    It 'exports the public commands only' {
        $exported = @((Get-Module ScriptHub).ExportedFunctions.Keys | Sort-Object)
        $exported | Should -Be @('Clear-ScriptHubCache', 'Start-ScriptHub', 'Update-ScriptHubHashes')
    }
}

Describe 'Get-ScriptTree' {
    It 'lists folders first, then files, each sorted case-insensitively' {
        $names = @($script:Tree.Children | ForEach-Object { $_.Name })
        $names | Should -Be @('Config', 'Install', 'Large', 'Linux', 'Network', 'Tools', 'Unicode', 'README.md')
    }

    It 'sorts nested folders before files' {
        $network = $script:Tree.Children | Where-Object { $_.Name -eq 'Network' }
        @($network.Children | ForEach-Object { $_.Name }) | Should -Be @('Cleanup', 'Get-IPInfo.ps1')
    }

    It 'hides empty folders and folders with no included files' {
        $names = @($script:Tree.Children | ForEach-Object { $_.Name })
        $names | Should -Not -Contain 'Empty Folder'
        $names | Should -Not -Contain 'Docs'
    }

    It 'skips dot-names, hidden files and non-included extensions' {
        $script:AllFiles | Should -Not -Contain 'Install/hidden.ps1'
        $script:AllFiles | Should -Not -Contain '.github.json'
        $script:AllFiles | Should -Not -Contain '.vscode/settings.json'
        ($script:AllFiles | Where-Object { $_ -like '.git/*' }) | Should -BeNullOrEmpty
        ($script:AllFiles | Where-Object { $_ -like '*.txt' }) | Should -BeNullOrEmpty
    }

    It 'keeps names with spaces and non-ASCII characters' {
        $script:AllFiles | Should -Contain 'Network/Cleanup/Flush DNS.ps1'
        $script:AllFiles | Should -Contain ('Unicode/Caf' + [char]0x00E9 + ' Script.ps1')
    }

    It 'builds forward-slash relative paths, lower-case extensions and counts' {
        $file = InModuleScope ScriptHub -Parameters @{ Tree = $script:Tree } {
            param($Tree)
            Get-ScriptTreeNode -Tree $Tree -FilesOnly | Where-Object { $_.Name -eq '7zip.ps1' }
        }
        $file.RelativePath | Should -Be 'Install/7zip.ps1'
        $file.Extension | Should -Be '.ps1'
        $file.IsFolder | Should -BeFalse
        $file.Size | Should -BeGreaterThan 0
        $script:Tree.FileCount | Should -Be $script:AllFiles.Count
    }

    It 'honours -Include' {
        $tree = InModuleScope ScriptHub -Parameters @{ Root = $script:Fixture } {
            param($Root)
            Get-ScriptTree -Root $Root -Include '*.md'
        }
        $files = InModuleScope ScriptHub -Parameters @{ Tree = $tree } {
            param($Tree)
            @(Get-ScriptTreeNode -Tree $Tree -FilesOnly | ForEach-Object { $_.RelativePath })
        }
        $files | Should -Be @('Network/Cleanup/README.md', 'README.md')
    }

    It 'throws a clear error for a missing folder' {
        { InModuleScope ScriptHub { Get-ScriptTree -Root 'C:\does\not\exist\scripthub' } } | Should -Throw '*Folder not found*'
    }
}

Describe 'Get-ScriptHubFileText' {
    It 'decodes UTF-8 without a BOM correctly' {
        $path = Join-Path $script:Fixture ('Unicode\Caf' + [char]0x00E9 + ' Script.ps1')
        $result = InModuleScope ScriptHub -Parameters @{ Path = $path } { param($Path) Get-ScriptHubFileText -Path $Path }
        $result.IsBinary | Should -BeFalse
        $result.Text | Should -BeLike ('*Gr' + [char]0x00FC + [char]0x00DF + 'e aus K' + [char]0x00F6 + 'ln*')
    }

    It 'strips a UTF-8 BOM' {
        $path = Join-Path $TestDrive 'bom.ps1'
        [System.IO.File]::WriteAllText($path, 'Write-Output 1', (New-Object System.Text.UTF8Encoding -ArgumentList $true))
        $result = InModuleScope ScriptHub -Parameters @{ Path = $path } { param($Path) Get-ScriptHubFileText -Path $Path }
        $result.Text | Should -BeExactly 'Write-Output 1'
    }

    It 'decodes UTF-16 LE with a BOM instead of calling it binary' {
        $path = Join-Path $TestDrive 'utf16.ps1'
        [System.IO.File]::WriteAllText($path, 'Write-Output 2', [System.Text.Encoding]::Unicode)
        $result = InModuleScope ScriptHub -Parameters @{ Path = $path } { param($Path) Get-ScriptHubFileText -Path $Path }
        $result.IsBinary | Should -BeFalse
        $result.Text | Should -BeExactly 'Write-Output 2'
    }

    It 'reports binary files' {
        $path = Join-Path $script:Fixture 'Large\binary.ps1'
        $result = InModuleScope ScriptHub -Parameters @{ Path = $path } { param($Path) Get-ScriptHubFileText -Path $Path }
        $result.IsBinary | Should -BeTrue
        $result.Text | Should -BeExactly ''
    }

    It 'reads a 1 MB file' {
        $path = Join-Path $script:Fixture 'Large\big.ps1'
        $result = InModuleScope ScriptHub -Parameters @{ Path = $path } { param($Path) Get-ScriptHubFileText -Path $Path }
        $result.Size | Should -BeGreaterThan 1000000
        $result.Text.Length | Should -Be $result.Size
    }

    It 'formats sizes with an invariant decimal point' {
        InModuleScope ScriptHub {
            Format-ScriptHubFileSize -Bytes 512 | Should -Be '512 B'
            Format-ScriptHubFileSize -Bytes 1536 | Should -Be '1.5 KB'
            Format-ScriptHubFileSize -Bytes 1048576 | Should -Be '1 MB'
        }
    }
}

Describe 'Settings' {
    BeforeEach {
        if (Test-Path -LiteralPath $script:SettingsDir) { Remove-Item -LiteralPath $script:SettingsDir -Recurse -Force }
    }

    It 'returns defaults when no settings file exists' {
        $settings = InModuleScope ScriptHub { Read-ScriptHubSetting }
        $settings.Theme | Should -Be 'Dark'
        $settings.TreeWidth | Should -Be 300
    }

    It 'round-trips values and keeps unknown keys' {
        InModuleScope ScriptHub {
            $settings = Read-ScriptHubSetting
            $settings.Theme = 'Light'
            $settings.TreeWidth = 420
            $settings.FutureSetting = 'kept'
            Save-ScriptHubSetting -Settings $settings
        }
        $file = Join-Path $script:SettingsDir 'settings.json'
        Test-Path -LiteralPath $file | Should -BeTrue
        $reloaded = InModuleScope ScriptHub { Read-ScriptHubSetting }
        $reloaded.Theme | Should -Be 'Light'
        $reloaded.TreeWidth | Should -Be 420
        $reloaded.FutureSetting | Should -Be 'kept'
    }

    It 'falls back to defaults when the file is corrupt' {
        $null = New-Item -ItemType Directory -Path $script:SettingsDir -Force
        [System.IO.File]::WriteAllText((Join-Path $script:SettingsDir 'settings.json'), '{ not json')
        $settings = InModuleScope ScriptHub { Read-ScriptHubSetting }
        $settings.Theme | Should -Be 'Dark'
    }
}

Describe 'Resolve-ScriptHubTheme' {
    It 'maps Dark and Light directly and unknown values to Dark' {
        InModuleScope ScriptHub {
            Resolve-ScriptHubTheme -Theme 'Light' | Should -Be 'Light'
            Resolve-ScriptHubTheme -Theme 'Dark' | Should -Be 'Dark'
            Resolve-ScriptHubTheme -Theme '' | Should -Be 'Dark'
            Resolve-ScriptHubTheme -Theme 'System' | Should -BeIn @('Dark', 'Light')
        }
    }
}

Describe 'Get-ScriptHubEnvironment' {
    It 'describes the current shell and elevation' {
        $environment = InModuleScope ScriptHub { Get-ScriptHubEnvironment }
        $environment.PSEdition | Should -BeIn @('Desktop', 'Core')
        $environment.ShellLabel | Should -Not -BeNullOrEmpty
        $environment.IsElevated | Should -BeOfType [bool]
    }
}

Describe 'Start-ScriptHub -Headless' {
    It 'returns a summary of the fixture without opening a window' {
        $summary = Start-ScriptHub -LocalPath $script:Fixture -Headless -PassThru
        $summary.FileCount | Should -Be $script:AllFiles.Count
        $summary.ScriptCount | Should -BeGreaterThan 5
        $summary.ParseErrorCount | Should -Be 0
        $summary.HighlightErrorCount | Should -Be 0
        $summary.HighlightedFiles | Should -BeGreaterThan 5
        $summary.SyntaxSpanCount | Should -BeGreaterThan 100
        $summary.BinaryFiles | Should -Contain 'Large/binary.ps1'
        $summary.FolderCount | Should -BeGreaterThan 5
        $summary.FilesByType['.ps1'] | Should -BeGreaterThan 5
    }

    It 'applies -Path as a subfolder of -LocalPath' {
        $summary = Start-ScriptHub -LocalPath $script:Fixture -Path 'Network' -Headless
        $summary.Files | Should -Be @('Cleanup/Flush DNS.ps1', 'Cleanup/README.md', 'Get-IPInfo.ps1')
    }

    It 'reports parse errors as non-terminating errors' {
        $broken = Join-Path $TestDrive 'broken'
        $null = New-Item -ItemType Directory -Path $broken
        [System.IO.File]::WriteAllText((Join-Path $broken 'bad.ps1'), 'function Oops {')
        $summary = Start-ScriptHub -LocalPath $broken -Headless -ErrorVariable parseErrors -ErrorAction SilentlyContinue
        $summary.ParseErrorCount | Should -BeGreaterThan 0
        $parseErrors.Count | Should -BeGreaterThan 0
    }

    It 'fails clearly for a folder that does not exist' {
        { Start-ScriptHub -LocalPath (Join-Path $TestDrive 'missing') -Headless } | Should -Throw '*Folder not found*'
    }

    It 'reports a GitHub repo that does not exist (no cached copy)' {
        Mock -ModuleName ScriptHub Save-ScriptHubDownload {
            $e = New-Object System.Exception -ArgumentList 'Not found (check the owner, repo and ref; a private repo needs -Token).'
            $e.Data['Kind'] = 'NotFound'
            throw $e
        }
        $env:SCRIPTHUB_SETTINGS_DIR = Join-Path $TestDrive 'gh-data'
        try {
            { Start-ScriptHub -Owner 'contoso' -Repo 'scripts' -Headless } | Should -Throw -ErrorId 'ScriptHub.RepoNotFound,Start-ScriptHub'
        }
        finally { Remove-Item Env:\SCRIPTHUB_SETTINGS_DIR -ErrorAction SilentlyContinue }
    }
}
