#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.5.0' }
# Repository rules: ASCII-only PowerShell sources and launchers, version consistency.

BeforeDiscovery {
    $repoRoot = Split-Path -Parent $PSScriptRoot
    $asciiFiles = New-Object System.Collections.Generic.List[hashtable]
    foreach ($folder in @('src', 'build', 'launcher')) {
        $path = Join-Path $repoRoot $folder
        if (-not (Test-Path -LiteralPath $path)) { continue }
        # Filter on Extension: 5.1's -Include also matches unrelated files (e.g. ScriptHub.ico).
        Get-ChildItem -LiteralPath $path -Recurse -File | Where-Object { @('.ps1', '.psm1', '.psd1', '.xaml') -contains $_.Extension.ToLowerInvariant() } | ForEach-Object {
            $asciiFiles.Add(@{ Path = $_.FullName; Name = $_.FullName.Substring($repoRoot.Length + 1) })
        }
    }
    $bootstrap = Join-Path $repoRoot 'bootstrap.ps1'
    if (Test-Path -LiteralPath $bootstrap) { $asciiFiles.Add(@{ Path = $bootstrap; Name = 'bootstrap.ps1' }) }
}

BeforeAll {
    $repoRoot = Split-Path -Parent $PSScriptRoot
}

Describe 'ASCII-only sources' {
    It '<Name> is pure ASCII with no BOM' -ForEach $asciiFiles {
        $bytes = [System.IO.File]::ReadAllBytes($Path)
        $offenders = New-Object System.Collections.Generic.List[string]
        $line = 1
        foreach ($b in $bytes) {
            if ($b -eq 10) { $line++ }
            elseif ($b -gt 127) { $offenders.Add("line $line (0x{0:X2})" -f $b); if ($offenders.Count -ge 5) { break } }
        }
        ($offenders -join ', ') | Should -BeNullOrEmpty
    }
}

Describe 'Version consistency' {
    BeforeAll {
        $moduleInfo = Test-ModuleManifest -Path (Join-Path $repoRoot 'src\ScriptHub\ScriptHub.psd1') -ErrorAction Stop
        $manifest = @{ Version = $moduleInfo.Version.ToString() }
        if ($moduleInfo.PrivateData.PSData['Prerelease']) { $manifest.Version += '-' + $moduleInfo.PrivateData.PSData['Prerelease'] }
        $changelog = [System.IO.File]::ReadAllText((Join-Path $repoRoot 'CHANGELOG.md'), [System.Text.Encoding]::UTF8)
    }

    It 'CHANGELOG.md has an [Unreleased] section' {
        $changelog | Should -Match '(?m)^## \[Unreleased\]'
    }

    It 'manifest version matches the newest CHANGELOG release (0.0.0 before the first release)' {
        $match = [regex]::Match($changelog, '(?m)^## \[(\d[^\]]*)\] - \d{4}-\d{2}-\d{2}')
        if ($match.Success) {
            $manifest.Version | Should -Be $match.Groups[1].Value
        }
        else {
            $manifest.Version | Should -Be '0.0.0'
        }
    }

    It 'manifest version is X.Y.Z or X.Y.Z-beta1 (26.12.26.3: the last date-based alpha)' {
        $manifest.Version | Should -Match '^(26\.12\.26\.3|\d+\.\d+\.\d+(-(alpha|beta|rc)[1-9])?)$'
    }
}

Describe 'New-ScriptHubVersion.ps1' {
    BeforeEach {
        $work = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        foreach ($folder in 'build', 'src\ScriptHub') { $null = New-Item -ItemType Directory -Path (Join-Path $work $folder) }
        Copy-Item -LiteralPath (Join-Path $repoRoot 'build\New-ScriptHubVersion.ps1') -Destination (Join-Path $work 'build')
        Copy-Item -LiteralPath (Join-Path $repoRoot 'src\ScriptHub\ScriptHub.psd1'), (Join-Path $repoRoot 'src\ScriptHub\ScriptHub.psm1') -Destination (Join-Path $work 'src\ScriptHub')
        # A fixed changelog, not the real one: these tests must also pass on the release commit and after it.
        $url = 'https://github.com/1eyeITguy/ScriptHub'
        $lines = '# Changelog', '', '## [Unreleased]', '', '- New.', '', '## [26.12.26.3] - 2026-12-26', '', '- Old.', '',
            "[Unreleased]: $url/compare/v26.12.26.3...HEAD", "[26.12.26.3]: $url/releases/tag/v26.12.26.3", ''
        [System.IO.File]::WriteAllText((Join-Path $work 'CHANGELOG.md'), ($lines -join "`n"))
        $script = Join-Path $work 'build\New-ScriptHubVersion.ps1'
        $psd1 = Join-Path $work 'src\ScriptHub\ScriptHub.psd1'
        # The real manifest loses the Alpha tag with the first beta; put it back so its removal is still tested.
        $text = [System.IO.File]::ReadAllText($psd1) -replace "@\('Alpha', ", '@(' -replace '(Tags\s*=\s*@\()', "`$1'Alpha', "
        [System.IO.File]::WriteAllText($psd1, $text)
    }

    It 'sets a beta, then the next beta, then the stable release' {
        foreach ($version in '1.0.0-beta1', '1.0.0-beta2', '1.0.0') {
            & $script -Version $version 6>$null | Should -Be $version
            # Not Test-ModuleManifest: 5.1 caches the result for a path and version.
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($psd1, [ref]$null, [ref]$null)
            $data = $ast.Find({ param($node) $node -is [System.Management.Automation.Language.HashtableAst] }, $false).SafeGetValue()
            $core, $label = $version -split '-'
            $data.ModuleVersion | Should -Be $core
            [string]$data.PrivateData.PSData['Prerelease'] | Should -Be ([string]$label)
            $data.PrivateData.PSData['Tags'] | Should -Not -Contain 'Alpha'
            $log = [System.IO.File]::ReadAllText((Join-Path $work 'CHANGELOG.md'))
            [regex]::Match($log, '(?m)^## \[(\d[^\]]*)\]').Groups[1].Value | Should -Be $version
            $log | Should -Match ('(?m)^\[Unreleased\]: \S+/compare/v{0}\.\.\.HEAD' -f [regex]::Escape($version))
        }
        $log | Should -Match '(?m)^\[1\.0\.0\]: \S+/compare/v1\.0\.0-beta2\.\.\.v1\.0\.0'
        $log | Should -Match '(?m)^\[1\.0\.0-beta1\]: \S+/compare/v26\.12\.26\.3\.\.\.v1\.0\.0-beta1'
    }

    It 'refuses <Version>' -ForEach @(@{ Version = '26.12.28.1' }, @{ Version = '1.0.0-beta10' }, @{ Version = '1.0.0-beta.1' }, @{ Version = 'v1.0.0' }) {
        { & $script -Version $Version } | Should -Throw
    }

    It 'refuses to go back' {
        $null = & $script -Version '1.0.0' 6>$null
        { & $script -Version '1.0.0-beta2' } | Should -Throw '*not newer*'
    }
}

Describe 'Launchers' {
    It '<Name> parses without errors' -ForEach @(@{ Name = 'launcher\launcher.ps1' }, @{ Name = 'bootstrap.ps1' }) {
        $errors = $null
        $null = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $repoRoot $Name), [ref]$null, [ref]$errors)
        @($errors).Count | Should -Be 0
    }

    It '<Name> downloads ScriptHub from the repo named in the manifest' -ForEach @(@{ Name = 'launcher\launcher.ps1' }, @{ Name = 'bootstrap.ps1' }) {
        $moduleInfo = Test-ModuleManifest -Path (Join-Path $repoRoot 'src\ScriptHub\ScriptHub.psd1') -ErrorAction Stop
        $projectRepo = ([string]$moduleInfo.PrivateData.PSData.ProjectUri) -replace '^https://github\.com/', ''
        $text = [System.IO.File]::ReadAllText((Join-Path $repoRoot $Name))
        $text | Should -Match ([regex]::Escape("'$projectRepo'"))
    }

    It '<Name> picks the newest stable release, and a pre-release only until there is one' -ForEach @(@{ Name = 'launcher\launcher.ps1' }, @{ Name = 'bootstrap.ps1' }) {
        # Runs the selection line from the file itself.
        $line = [regex]::Match([System.IO.File]::ReadAllText((Join-Path $repoRoot $Name)), '(?m)^\s*(\$latest = @\(@\(.+?)\r?$').Groups[1].Value
        $line | Should -Not -BeNullOrEmpty
        $releases = @([pscustomobject]@{ tag_name = 'v1.1.0-beta1'; prerelease = $true }, [pscustomobject]@{ tag_name = 'v1.0.0'; prerelease = $false }, [pscustomobject]@{ tag_name = 'v0.9.0'; prerelease = $false })
        . ([scriptblock]::Create($line))
        $latest.tag_name | Should -Be 'v1.0.0'
        $releases = @($releases[0])
        . ([scriptblock]::Create($line))
        $latest.tag_name | Should -Be 'v1.1.0-beta1'
        $releases = @()
        . ([scriptblock]::Create($line))
        $latest | Should -BeNullOrEmpty
    }

    It '<Name> unloads ScriptHub and removes its temp folder when the window closes' -ForEach @(
        @{ Name = 'launcher\launcher.ps1'; Arguments = '' }
        @{ Name = 'bootstrap.ps1'; Arguments = '-Owner contoso -Repo it-scripts -HubVer v1.0.0' }
    ) {
        # In a new process with its own TEMP, and a small stand-in module instead of the download.
        $work = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $temp = Join-Path $work 'temp'
        $source = Join-Path $work 'zip\ScriptHub-1.0.0\src\ScriptHub'
        $null = New-Item -ItemType Directory -Path $temp, $source
        [System.IO.File]::WriteAllText((Join-Path $source 'ScriptHub.psd1'), "@{ RootModule = 'ScriptHub.psm1'; ModuleVersion = '1.0.0'; FunctionsToExport = 'Start-ScriptHub' }")
        [System.IO.File]::WriteAllText((Join-Path $source 'ScriptHub.psm1'), 'function Start-ScriptHub { param($Owner, $Repo) "STARTED $Owner/$Repo" }')
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [System.IO.Compression.ZipFile]::CreateFromDirectory((Join-Path $work 'zip'), (Join-Path $work 'hub.zip'))
        $test = @"
`$env:TEMP = '$temp'; `$env:TMP = '$temp'; `$env:LOCALAPPDATA = '$temp'
function Invoke-RestMethod { [pscustomobject]@{ tag_name = 'v1.0.0'; prerelease = `$false; draft = `$false } }
function Invoke-WebRequest { param([switch]`$UseBasicParsing, `$Uri, `$OutFile, `$UserAgent) Copy-Item -LiteralPath '$work\hub.zip' -Destination `$OutFile }
& '$(Join-Path $repoRoot $Name)' $Arguments
'LOADED ' + @(Get-Module ScriptHub).Count
'LEFT ' + @(Get-ChildItem -LiteralPath '$temp' -Filter 'shub-*').Count
"@
        $file = Join-Path $work 'test.ps1'
        [System.IO.File]::WriteAllText($file, $test)
        $shell = (Get-Process -Id $PID).Path
        $output = (& $shell -NoProfile -ExecutionPolicy Bypass -File $file 2>&1 | Out-String)
        $output | Should -Match 'STARTED \S+/\S+'
        $output | Should -Match 'LOADED 0'
        $output | Should -Match 'LEFT 0'
    }

    It 'the launcher sets $HubVer to a release tag, main, or blank' {
        $text = [System.IO.File]::ReadAllText((Join-Path $repoRoot 'launcher\launcher.ps1'))
        $text | Should -Match "(?m)^\s*\`$HubVer\s*=\s*'(v\d+\.\d+\.\d+(-(alpha|beta|rc)\d)?|main|)'"
    }
}
