#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.5.0' }
# Repository rules (SPEC 3.1, 17.2, 17.4): ASCII-only PowerShell sources and launchers, version consistency.

BeforeDiscovery {
    $repoRoot = Split-Path -Parent $PSScriptRoot
    $asciiFiles = New-Object System.Collections.Generic.List[hashtable]
    foreach ($folder in @('src', 'build', 'launcher')) {
        $path = Join-Path $repoRoot $folder
        if (-not (Test-Path -LiteralPath $path)) { continue }
        Get-ChildItem -LiteralPath $path -Recurse -File -Include '*.ps1', '*.psm1', '*.psd1', '*.xaml' | ForEach-Object {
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
        $manifest = @{ ModuleVersion = $moduleInfo.Version.ToString() }
        $changelog = [System.IO.File]::ReadAllText((Join-Path $repoRoot 'CHANGELOG.md'), [System.Text.Encoding]::UTF8)
    }

    It 'CHANGELOG.md has an [Unreleased] section' {
        $changelog | Should -Match '(?m)^## \[Unreleased\]'
    }

    It 'manifest version matches the newest CHANGELOG release (0.0.0 before the first release)' {
        $match = [regex]::Match($changelog, '(?m)^## \[(\d+\.\d+\.\d+\.\d+)\] - \d{4}-\d{2}-\d{2}')
        if ($match.Success) {
            $manifest.ModuleVersion | Should -Be $match.Groups[1].Value
        }
        else {
            $manifest.ModuleVersion | Should -Be '0.0.0'
        }
    }

    It 'manifest version is 0.0.0 or date-based YY.M.D.N' {
        $manifest.ModuleVersion | Should -Match '^(0\.0\.0|\d{2}\.([1-9]|1[0-2])\.([1-9]|[12]\d|3[01])\.[1-9]\d*)$'
    }
}
