#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.5.0' }
# GitHub source (zip extraction, cache, offline fallback), scripthub.json, integrity, update notice.
# No network: downloads are mocked and zips are built in TestDrive. Must pass under 5.1 and 7.

BeforeAll {
    $repoRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $repoRoot 'src\ScriptHub\ScriptHub.psd1') -Force
    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem

    function New-TestZip {
        # Entries: hashtable name -> text. Optional zip comment (written into the end-of-central-directory record).
        param([string]$Path, [hashtable]$Entries, [string]$Comment = '')
        $stream = [System.IO.File]::Create($Path)
        try {
            $zip = New-Object System.IO.Compression.ZipArchive -ArgumentList $stream, ([System.IO.Compression.ZipArchiveMode]::Create)
            try {
                foreach ($name in $Entries.Keys) {
                    $entry = $zip.CreateEntry($name)
                    if ($name.EndsWith('/')) { continue }
                    $writer = New-Object System.IO.StreamWriter -ArgumentList $entry.Open(), (New-Object System.Text.UTF8Encoding -ArgumentList $false)
                    try { $writer.Write([string]$Entries[$name]) } finally { $writer.Dispose() }
                }
            }
            finally { $zip.Dispose() }
        }
        finally { $stream.Dispose() }
        if ($Comment) {
            $bytes = [System.IO.File]::ReadAllBytes($Path)
            $commentBytes = [System.Text.Encoding]::ASCII.GetBytes($Comment)
            $bytes[$bytes.Length - 2] = [byte]($commentBytes.Length % 256)
            $bytes[$bytes.Length - 1] = [byte][Math]::Floor($commentBytes.Length / 256)
            [System.IO.File]::WriteAllBytes($Path, [byte[]]($bytes + $commentBytes))
        }
        return $Path
    }

    function Write-TestFile {
        param([string]$Path, [string]$Text)
        $dir = [System.IO.Path]::GetDirectoryName($Path)
        if (-not [System.IO.Directory]::Exists($dir)) { $null = [System.IO.Directory]::CreateDirectory($dir) }
        [System.IO.File]::WriteAllText($Path, $Text, (New-Object System.Text.UTF8Encoding -ArgumentList $false))
    }

    $script:Sha = 'a1b2c3d4e5f60718293a4b5c6d7e8f9012345678'
}

Describe 'Repo name validation' {
    It 'accepts <Owner>/<Repo>@<Ref>' -TestCases @(
        @{ Owner = 'contoso'; Repo = 'it-scripts'; Ref = '' }
        @{ Owner = 'a-b1'; Repo = 'my.repo_x'; Ref = 'feature/new-thing' }
        @{ Owner = '1eyeITguy'; Repo = 'ScriptHub'; Ref = 'v26.12.24.1' }
    ) {
        param($Owner, $Repo, $Ref)
        InModuleScope ScriptHub -Parameters @{ O = $Owner; R = $Repo; F = $Ref } { param($O, $R, $F) { Assert-ScriptHubRepoName -Owner $O -Repo $R -Ref $F } | Should -Not -Throw }
    }

    It 'rejects <Owner>/<Repo>@<Ref>' -TestCases @(
        @{ Owner = 'bad owner'; Repo = 'x'; Ref = '' }
        @{ Owner = '-x'; Repo = 'x'; Ref = '' }
        @{ Owner = 'x'; Repo = '..'; Ref = '' }
        @{ Owner = 'x'; Repo = 'a/b'; Ref = '' }
        @{ Owner = 'x'; Repo = 'y'; Ref = '../main' }
        @{ Owner = 'x'; Repo = 'y'; Ref = 'main?x=1' }
        @{ Owner = 'x'; Repo = 'y'; Ref = '/main' }
    ) {
        param($Owner, $Repo, $Ref)
        InModuleScope ScriptHub -Parameters @{ O = $Owner; R = $Repo; F = $Ref } { param($O, $R, $F) { Assert-ScriptHubRepoName -Owner $O -Repo $R -Ref $F } | Should -Throw }
    }

    It 'Start-ScriptHub rejects a bad repo name before any download' {
        Mock -ModuleName ScriptHub Save-ScriptHubDownload { throw 'should not be called' }
        { Start-ScriptHub -Owner 'bad owner' -Repo 'x' -Headless } | Should -Throw -ErrorId 'ScriptHub.InvalidRepo,Start-ScriptHub'
        { Start-ScriptHub -Owner 'ok' -Repo 'x' -Path '..\up' -Headless } | Should -Throw -ErrorId 'ScriptHub.InvalidArgument,Start-ScriptHub'
        Should -Invoke -ModuleName ScriptHub Save-ScriptHubDownload -Times 0 -Exactly
    }

    It 'builds the public and token archive URLs' {
        InModuleScope ScriptHub {
            Get-ScriptHubArchiveUri -Owner 'o' -Repo 'r' -Ref 'main' -Token '' | Should -Be 'https://github.com/o/r/archive/main.zip'
            Get-ScriptHubArchiveUri -Owner 'o' -Repo 'r' -Ref 'v1' -Token 'abc' | Should -Be 'https://api.github.com/repos/o/r/zipball/v1'
        }
    }
}

Describe 'Archive extraction' {
    It 'strips the single top folder and reads the commit SHA from the zip comment' {
        $zip = New-TestZip -Path (Join-Path $TestDrive 'a.zip') -Comment $script:Sha -Entries @{
            'repo-main/'                    = ''
            'repo-main/README.md'           = '# hi'
            'repo-main/scripts/Get-X.ps1'   = 'Get-Date'
        }
        $dest = Join-Path $TestDrive 'out-a'
        $result = InModuleScope ScriptHub -Parameters @{ Z = $zip; D = $dest } { param($Z, $D) Expand-ScriptHubArchive -ZipPath $Z -Destination $D }
        $result.FileCount | Should -Be 2
        Test-Path (Join-Path $dest 'README.md') | Should -BeTrue
        Test-Path (Join-Path $dest 'scripts\Get-X.ps1') | Should -BeTrue
        InModuleScope ScriptHub -Parameters @{ Z = $zip } { param($Z) Get-ScriptHubZipComment -Path $Z } | Should -Be $script:Sha
    }

    It 'keeps the layout when there is no common top folder' {
        $zip = New-TestZip -Path (Join-Path $TestDrive 'b.zip') -Entries @{ 'one.ps1' = '1'; 'dir/two.ps1' = '2' }
        $dest = Join-Path $TestDrive 'out-b'
        $null = InModuleScope ScriptHub -Parameters @{ Z = $zip; D = $dest } { param($Z, $D) Expand-ScriptHubArchive -ZipPath $Z -Destination $D }
        Test-Path (Join-Path $dest 'one.ps1') | Should -BeTrue
        Test-Path (Join-Path $dest 'dir\two.ps1') | Should -BeTrue
        InModuleScope ScriptHub -Parameters @{ Z = $zip } { param($Z) Get-ScriptHubZipComment -Path $Z } | Should -Be ''
    }

    It 'refuses zip-slip entries (<Name>) and writes nothing outside the destination' -TestCases @(
        @{ Name = 'top/../../evil.txt' }
        @{ Name = '../evil.txt' }
        @{ Name = 'top/C:/evil.txt' }
    ) {
        param($Name)
        $folder = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $null = New-Item -ItemType Directory -Path $folder
        $zip = New-TestZip -Path (Join-Path $folder 'evil.zip') -Entries @{ 'top/ok.txt' = 'ok'; $Name = 'pwned' }
        $dest = Join-Path $folder 'inner\out'
        { InModuleScope ScriptHub -Parameters @{ Z = $zip; D = $dest } { param($Z, $D) Expand-ScriptHubArchive -ZipPath $Z -Destination $D } } | Should -Throw '*Unsafe path*'
        Test-Path (Join-Path $folder 'evil.txt') | Should -BeFalse
        Test-Path (Join-Path $folder 'inner\evil.txt') | Should -BeFalse
    }
}

Describe 'Download, cache and offline fallback' {
    BeforeEach {
        $script:CacheRoot = Join-Path $TestDrive ('cache-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
        $global:ScriptHubTestZip = New-TestZip -Path (Join-Path $TestDrive ('repo-' + [guid]::NewGuid().ToString('N') + '.zip')) -Comment $script:Sha -Entries @{
            'it-scripts-main/scripts/Hello.ps1' = "'hello'"
            'it-scripts-main/README.md'         = '# IT scripts'
            'it-scripts-main/scripthub.json'    = '{ "title": "Contoso IT", "path": "scripts" }'
        }
        $global:ScriptHubTestCalls = New-Object System.Collections.Generic.List[string]
    }
    AfterAll {
        Remove-Variable -Scope Global -Name ScriptHubTestZip, ScriptHubTestCalls -ErrorAction SilentlyContinue
    }

    It 'resolves the default branch, downloads, extracts and caches with cache.json' {
        Mock -ModuleName ScriptHub Save-ScriptHubDownload {
            $global:ScriptHubTestCalls.Add($Uri)
            if ($Uri -like 'https://api.github.com/repos/*' -and -not $OutFile) { return '{ "default_branch": "trunk" }' }
            [System.IO.File]::Copy($global:ScriptHubTestZip, $OutFile, $true)
            return $OutFile
        }
        $result = InModuleScope ScriptHub -Parameters @{ C = $script:CacheRoot } { param($C) Get-ScriptHubRepoArchive -Owner 'contoso' -Repo 'it-scripts' -CacheRoot $C }
        $result.Ref | Should -Be 'trunk'
        $result.Sha | Should -Be $script:Sha
        $result.FromCache | Should -BeFalse
        Test-Path (Join-Path $result.Root 'scripts\Hello.ps1') | Should -BeTrue
        $global:ScriptHubTestCalls[0] | Should -Be 'https://api.github.com/repos/contoso/it-scripts'
        $global:ScriptHubTestCalls[1] | Should -Be 'https://github.com/contoso/it-scripts/archive/trunk.zip'

        $cacheJson = Get-Content -LiteralPath (Join-Path (Split-Path $result.Root -Parent) 'cache.json') -Raw | ConvertFrom-Json
        $cacheJson.ref | Should -Be 'trunk'
        $cacheJson.sha | Should -Be $script:Sha
        # Short folder names keep paths well under MAX_PATH.
        $result.Root.Length | Should -BeLessThan ($script:CacheRoot.Length + 60)
    }

    It 'falls back from main to master when the API is unreachable' {
        Mock -ModuleName ScriptHub Save-ScriptHubDownload {
            $global:ScriptHubTestCalls.Add($Uri)
            $e = New-Object System.Exception -ArgumentList 'nope'
            if ($Uri -like 'https://api.github.com/*') { $e.Data['Kind'] = 'RateLimit'; throw $e }
            if ($Uri -like '*/main.zip') { $e.Data['Kind'] = 'NotFound'; throw $e }
            [System.IO.File]::Copy($global:ScriptHubTestZip, $OutFile, $true)
            return $OutFile
        }
        $result = InModuleScope ScriptHub -Parameters @{ C = $script:CacheRoot } { param($C) Get-ScriptHubRepoArchive -Owner 'contoso' -Repo 'it-scripts' -CacheRoot $C }
        $result.Ref | Should -Be 'master'
        @($global:ScriptHubTestCalls | Where-Object { $_ -like '*.zip' }).Count | Should -Be 2
    }

    It 'uses the cached copy when offline, and throws when there is none' {
        Mock -ModuleName ScriptHub Save-ScriptHubDownload {
            [System.IO.File]::Copy($global:ScriptHubTestZip, $OutFile, $true)
            return $OutFile
        }
        $online = InModuleScope ScriptHub -Parameters @{ C = $script:CacheRoot } { param($C) Get-ScriptHubRepoArchive -Owner 'contoso' -Repo 'it-scripts' -Ref 'main' -CacheRoot $C }

        Mock -ModuleName ScriptHub Save-ScriptHubDownload {
            $e = New-Object System.Exception -ArgumentList 'No network connection (could not resolve github.com).'
            $e.Data['Kind'] = 'Network'
            throw $e
        }
        $offline = InModuleScope ScriptHub -Parameters @{ C = $script:CacheRoot } { param($C) Get-ScriptHubRepoArchive -Owner 'contoso' -Repo 'it-scripts' -CacheRoot $C }
        $offline.FromCache | Should -BeTrue
        $offline.Offline | Should -BeTrue
        $offline.Ref | Should -Be 'main'
        $offline.Root | Should -Be $online.Root
        $offline.Sha | Should -Be $script:Sha
        $offline.Error | Should -Match 'No network'

        # A pinned ref that was never downloaded has no fallback.
        $failure = $null
        try { InModuleScope ScriptHub -Parameters @{ C = $script:CacheRoot } { param($C) Get-ScriptHubRepoArchive -Owner 'contoso' -Repo 'it-scripts' -Ref 'v9' -CacheRoot $C } }
        catch { $failure = $_ }
        $failure | Should -Not -BeNullOrEmpty
        $failure.Exception.Message | Should -Match 'Could not download contoso/it-scripts: No network'

        # A repo that was never downloaded leaves no folder behind.
        try { InModuleScope ScriptHub -Parameters @{ C = $script:CacheRoot } { param($C) Get-ScriptHubRepoArchive -Owner 'contoso' -Repo 'typo' -CacheRoot $C } } catch { $null = $_ }
        InModuleScope ScriptHub -Parameters @{ C = $script:CacheRoot } { param($C) [System.IO.Directory]::Exists((Get-ScriptHubRepoCacheDirectory -Owner 'contoso' -Repo 'typo' -CacheRoot $C)) } | Should -BeFalse
        InModuleScope ScriptHub -Parameters @{ F = $failure } { param($F) Get-ScriptHubErrorKind -ErrorRecord $F } | Should -Be 'Network'
    }

    It 'keeps only the newest 3 refs' {
        Mock -ModuleName ScriptHub Save-ScriptHubDownload {
            [System.IO.File]::Copy($global:ScriptHubTestZip, $OutFile, $true)
            return $OutFile
        }
        foreach ($ref in 'r1', 'r2', 'r3', 'r4') {
            $null = InModuleScope ScriptHub -Parameters @{ C = $script:CacheRoot; F = $ref } { param($C, $F) Get-ScriptHubRepoArchive -Owner 'contoso' -Repo 'it-scripts' -Ref $F -CacheRoot $C }
            Start-Sleep -Milliseconds 20
        }
        $refs = InModuleScope ScriptHub -Parameters @{ C = $script:CacheRoot } {
            param($C)
            $dir = Get-ScriptHubRepoCacheDirectory -Owner 'contoso' -Repo 'it-scripts' -CacheRoot $C
            foreach ($d in [System.IO.Directory]::GetDirectories($dir)) { (Read-ScriptHubCacheInfo -Directory $d).Ref }
        }
        @($refs | Sort-Object) | Should -Be @('r2', 'r3', 'r4')
    }

    It 'Start-ScriptHub -Headless works against a (mocked) GitHub repo, honoring scripthub.json path and title' {
        Mock -ModuleName ScriptHub Save-ScriptHubDownload {
            if (-not $OutFile) { return '{ "default_branch": "main" }' }
            [System.IO.File]::Copy($global:ScriptHubTestZip, $OutFile, $true)
            return $OutFile
        }
        $env:SCRIPTHUB_SETTINGS_DIR = Join-Path $TestDrive ('data-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
        try {
            $summary = Start-ScriptHub -Owner 'contoso' -Repo 'it-scripts' -Headless
            $summary.Source | Should -Be 'GitHub'
            $summary.Ref | Should -Be 'main'
            $summary.Commit | Should -Be $script:Sha
            $summary.ScriptCount | Should -Be 1
            $summary.ContentRoot | Should -Match 'scripts$'
            Test-Path (Join-Path $env:SCRIPTHUB_SETTINGS_DIR 'cache') | Should -BeTrue

            Clear-ScriptHubCache -Owner 'contoso' -Repo 'it-scripts'
            @(Get-ChildItem -LiteralPath (Join-Path $env:SCRIPTHUB_SETTINGS_DIR 'cache')).Count | Should -Be 0
        }
        finally { Remove-Item Env:\SCRIPTHUB_SETTINGS_DIR -ErrorAction SilentlyContinue }
    }

    It 'reports a missing -Path folder inside the repo' {
        Mock -ModuleName ScriptHub Save-ScriptHubDownload {
            [System.IO.File]::Copy($global:ScriptHubTestZip, $OutFile, $true)
            return $OutFile
        }
        $env:SCRIPTHUB_SETTINGS_DIR = Join-Path $TestDrive ('data-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
        try {
            { Start-ScriptHub -Owner 'contoso' -Repo 'it-scripts' -Ref 'main' -Path 'nope' -Headless } | Should -Throw -ErrorId 'ScriptHub.FolderNotFound,Start-ScriptHub'
        }
        finally { Remove-Item Env:\SCRIPTHUB_SETTINGS_DIR -ErrorAction SilentlyContinue }
    }

    It 'accepts -Repo repo/folder and -Folder as shortcuts for -Path' {
        $global:ScriptHubTestZip = New-TestZip -Path (Join-Path $TestDrive ('sub-' + [guid]::NewGuid().ToString('N') + '.zip')) -Comment $script:Sha -Entries @{
            'OSD-main/cloudscripts/Deploy.ps1' = "'deploy'"
            'OSD-main/cloudscripts/Wipe.ps1'   = "'wipe'"
            'OSD-main/other/Skip.ps1'          = "'skip'"
        }
        Mock -ModuleName ScriptHub Save-ScriptHubDownload {
            $global:ScriptHubTestCalls.Add($Uri)
            [System.IO.File]::Copy($global:ScriptHubTestZip, $OutFile, $true)
            return $OutFile
        }
        $env:SCRIPTHUB_SETTINGS_DIR = Join-Path $TestDrive ('data-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
        try {
            foreach ($summary in @(
                    (Start-ScriptHub -Owner 'contoso' -Repo 'OSD/cloudscripts' -Ref 'main' -Headless),
                    (Start-ScriptHub -Owner 'contoso' -Repo 'OSD\cloudscripts\' -Ref 'main' -Headless),
                    (Start-ScriptHub -Owner 'contoso' -Repo 'OSD' -Folder 'cloudscripts' -Ref 'main' -Headless))) {
                $summary.ScriptCount | Should -Be 2
                $summary.ContentRoot | Should -Match 'cloudscripts$'
                $summary.Label | Should -Be 'contoso/OSD'
            }
            @($global:ScriptHubTestCalls) | Should -Contain 'https://github.com/contoso/OSD/archive/main.zip'
            { Start-ScriptHub -Owner 'contoso' -Repo 'OSD/cloudscripts' -Path 'other' -Headless } | Should -Throw -ErrorId 'ScriptHub.InvalidArgument,Start-ScriptHub'
            { Start-ScriptHub -Owner 'contoso' -Repo 'OSD/../x' -Headless } | Should -Throw -ErrorId 'ScriptHub.InvalidArgument,Start-ScriptHub'
        }
        finally { Remove-Item Env:\SCRIPTHUB_SETTINGS_DIR -ErrorAction SilentlyContinue }
    }

    Context '-ClearCacheOnExit' {
        BeforeEach {
            $env:SCRIPTHUB_SETTINGS_DIR = Join-Path $TestDrive ('data-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
            $script:RepoCache = InModuleScope ScriptHub { Get-ScriptHubRepoCacheDirectory -Owner 'contoso' -Repo 'it-scripts' }
            $script:OtherCache = InModuleScope ScriptHub { Get-ScriptHubRepoCacheDirectory -Owner 'contoso' -Repo 'other' }
            Write-TestFile -Path (Join-Path $script:RepoCache 'main-aaaaaa\files\x.ps1') -Text '1'
            Write-TestFile -Path (Join-Path $script:OtherCache 'main-aaaaaa\files\x.ps1') -Text '1'
            InModuleScope ScriptHub { $script:RunProcesses.Clear() }
            Mock -ModuleName ScriptHub Invoke-ScriptHubSourceLoad { return $null }   # closed while loading
            $global:ScriptHubTestRunRoot = Join-Path $env:SCRIPTHUB_SETTINGS_DIR 'run'
            Mock -ModuleName ScriptHub Get-ScriptHubRunRoot { return $global:ScriptHubTestRunRoot }
            $script:RunFolder = Join-Path $global:ScriptHubTestRunRoot ([guid]::NewGuid().ToString())
            Write-TestFile -Path (Join-Path $script:RunFolder 'run.clixml') -Text '1'
            Write-TestFile -Path (Join-Path $global:ScriptHubTestRunRoot 'keep\x.txt') -Text '1'
        }
        AfterEach {
            InModuleScope ScriptHub { $script:RunProcesses.Clear() }
            Remove-Item Env:\SCRIPTHUB_SETTINGS_DIR -ErrorAction SilentlyContinue
            Remove-Variable -Name ScriptHubTestRunRoot -Scope Global -ErrorAction SilentlyContinue
        }

        It 'removes run folders, but not one another run window is using' {
            $busy = Join-Path $global:ScriptHubTestRunRoot ([guid]::NewGuid().ToString())
            Write-TestFile -Path (Join-Path $busy 'edited.ps1') -Text '1'
            $start = New-Object System.Diagnostics.ProcessStartInfo -ArgumentList "$env:SystemRoot\System32\ping.exe", '-n 60 127.0.0.1'   # stays open, with or without a console
            $start.WorkingDirectory = $busy
            $start.UseShellExecute = $false
            $start.CreateNoWindow = $true
            $start.RedirectStandardOutput = $true
            $process = [System.Diagnostics.Process]::Start($start)
            try {
                InModuleScope ScriptHub { Clear-ScriptHubCacheOnExit -Owner 'contoso' -Repo 'it-scripts' }
                $process.HasExited | Should -BeFalse
                Test-Path -LiteralPath $script:RunFolder | Should -BeFalse
                Test-Path -LiteralPath (Join-Path $busy 'edited.ps1') | Should -BeTrue
                Test-Path -LiteralPath (Join-Path $global:ScriptHubTestRunRoot 'keep\x.txt') | Should -BeTrue
            }
            finally { if (-not $process.HasExited) { $process.Kill(); $process.WaitForExit() }; $process.Dispose() }
        }

        It 'Start-ScriptHub clears only this repo, and only with the switch' {
            if ([System.Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') { Set-ItResult -Skipped -Because 'mocks do not reach the STA runspace'; return }
            Start-ScriptHub -Owner 'contoso' -Repo 'it-scripts'
            Test-Path -LiteralPath $script:RepoCache | Should -BeTrue
            Start-ScriptHub -Owner 'contoso' -Repo 'it-scripts/scripts' -ClearCacheOnExit
            Test-Path -LiteralPath $script:RepoCache | Should -BeFalse
            Test-Path -LiteralPath $script:OtherCache | Should -BeTrue
        }

        It 'keeps the copy and warns while a script window is open, and ignores closed ones' {
            InModuleScope ScriptHub { $script:RunProcesses[$PID] = (Get-Process -Id $PID).ProcessName }
            $warnings = @(InModuleScope ScriptHub { Clear-ScriptHubCacheOnExit -Owner 'contoso' -Repo 'it-scripts' } 3>&1)
            [string]$warnings[0] | Should -Match 'still open'
            Test-Path -LiteralPath $script:RunFolder | Should -BeTrue
            Test-Path -LiteralPath $script:RepoCache | Should -BeTrue

            InModuleScope ScriptHub { $script:RunProcesses[$PID] = 'reused-id' }
            InModuleScope ScriptHub { Clear-ScriptHubCacheOnExit -Owner 'contoso' -Repo 'it-scripts' }
            Test-Path -LiteralPath $script:RepoCache | Should -BeFalse
        }
    }

    It '"Clear downloaded copies" keeps the copy on screen and removes the rest' {
        $cache = Join-Path $TestDrive ('cache-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
        $current = Join-Path $cache 'contoso-a-111111\main-aaaaaa\a-main'
        foreach ($folder in @($current, (Join-Path $cache 'contoso-a-111111\v1-bbbbbb\a-v1'), (Join-Path $cache 'contoso-b-222222\main-cccccc\b-main'))) {
            Write-TestFile -Path (Join-Path $folder 'x.ps1') -Text '12345'
        }
        $removed = InModuleScope ScriptHub -Parameters @{ C = $cache; K = (Join-Path $current 'scripts') } { param($C, $K) Remove-ScriptHubCachedCopy -CacheRoot $C -Keep $K }
        $removed.Count | Should -Be 2
        $removed.Bytes | Should -Be 10
        Test-Path -LiteralPath (Join-Path $current 'x.ps1') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $cache 'contoso-a-111111\v1-bbbbbb') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $cache 'contoso-b-222222') | Should -BeFalse

        (InModuleScope ScriptHub -Parameters @{ C = $cache } { param($C) Remove-ScriptHubCachedCopy -CacheRoot $C -Keep '' }).Count | Should -Be 1
        @(Get-ChildItem -LiteralPath $cache).Count | Should -Be 0
    }
}

Describe 'Network shares' {
    It 'converts a mapped drive path to its UNC path' {
        InModuleScope ScriptHub {
            ConvertTo-ScriptHubUncPath -Path 'Z:\it\scripts' -RemoteRoot '\\fs01\share' | Should -Be '\\fs01\share\it\scripts'
            ConvertTo-ScriptHubUncPath -Path 'Z:\' -RemoteRoot '\\fs01\share\' | Should -Be '\\fs01\share\'
            ConvertTo-ScriptHubUncPath -Path 'C:\Scripts' -RemoteRoot '' | Should -Be 'C:\Scripts'
            ConvertTo-ScriptHubUncPath -Path '\\fs01\share\x' | Should -Be '\\fs01\share\x'
            # A local fixed drive is left alone.
            ConvertTo-ScriptHubUncPath -Path ($env:SystemDrive + '\Windows') | Should -Be ($env:SystemDrive + '\Windows')
        }
    }

    It 'browses a UNC path' {
        $fixtures = (Resolve-Path (Join-Path $PSScriptRoot 'fixtures\sample-scripts')).ProviderPath
        $unc = '\\localhost\' + $fixtures.Substring(0, 1) + '$' + $fixtures.Substring(2)
        if (-not (Test-Path -LiteralPath $unc)) { Set-ItResult -Skipped -Because 'the admin share \\localhost\C$ is not reachable'; return }
        $summary = Start-ScriptHub -LocalPath $unc -Headless
        $summary.ContentRoot | Should -Be $unc
        $summary.ScriptCount | Should -BeGreaterThan 0
        @($summary.ParseErrors).Count | Should -Be 0
    }
}

Describe 'scripthub.json' {
    It 'reads every option' {
        $root = Join-Path $TestDrive 'm1'
        Write-TestFile -Path (Join-Path $root 'scripthub.json') -Text @'
{
  "title": " Contoso IT ",
  "path": "scripts/",
  "include": ["*.ps1", "*.md"],
  "exclude": ["**/draft/**"],
  "defaultShell": "powershell",
  "elevate": false,
  "confirmBeforeRun": false,
  "integrity": { "requirePinnedRef": true, "requireHashes": true }
}
'@
        $m = InModuleScope ScriptHub -Parameters @{ R = $root } { param($R) Read-ScriptHubManifest -Root $R }
        $m.Found | Should -BeTrue
        $m.Title | Should -Be 'Contoso IT'
        $m.Path | Should -Be 'scripts'
        $m.Include | Should -Be @('*.ps1', '*.md')
        $m.Exclude | Should -Be @('**/draft/**')
        $m.DefaultShell | Should -Be 'powershell'
        $m.Elevate | Should -BeFalse
        $m.ConfirmBeforeRun | Should -BeFalse
        $m.RequirePinnedRef | Should -BeTrue
        $m.RequireHashes | Should -BeTrue
        @($m.Warnings).Count | Should -Be 0
    }

    It 'ignores invalid values with warnings instead of failing' {
        $root = Join-Path $TestDrive 'm2'
        Write-TestFile -Path (Join-Path $root 'scripthub.json') -Text '{ "path": "../outside", "defaultShell": "bash", "elevate": "yes", "include": [1, "*.ps1"] }'
        $m = InModuleScope ScriptHub -Parameters @{ R = $root } { param($R) Read-ScriptHubManifest -Root $R }
        $m.Path | Should -Be ''
        $m.DefaultShell | Should -BeNullOrEmpty
        $m.Elevate | Should -BeNullOrEmpty
        $m.Include | Should -Be @('*.ps1')
        @($m.Warnings).Count | Should -Be 4
    }

    It 'reads folder icons and descriptions, keyed by lower-case tree path' {
        $root = Join-Path $TestDrive 'm5'
        Write-TestFile -Path (Join-Path $root 'scripthub.json') -Text @'
{
  "folders": {
    "Install": { "icon": "E896", "description": "Installs apps" },
    "Network\\Cleanup": { "icon": "\uE74D" },
    "Tools/": { "description": "  Odds and ends " },
    "../up": { "icon": "E896" },
    "Bad": { "icon": "not an icon" },
    "Text": "no object"
  }
}
'@
        $m = InModuleScope ScriptHub -Parameters @{ R = $root } { param($R) Read-ScriptHubManifest -Root $R }
        $m.Folders['install'].Icon | Should -Be ([string][char]0xE896)
        $m.Folders['install'].Description | Should -Be 'Installs apps'
        $m.Folders['network/cleanup'].Icon | Should -Be ([string][char]0xE74D)
        $m.Folders['tools'].Icon | Should -Be ''
        $m.Folders['tools'].Description | Should -Be 'Odds and ends'
        $m.Folders['bad'].Icon | Should -Be ''
        $m.Folders.ContainsKey('../up') | Should -BeFalse
        $m.Folders.ContainsKey('text') | Should -BeFalse
        @($m.Warnings).Count | Should -Be 3
    }

    It 'accepts icon characters and the usual ways of writing their code' {
        $results = InModuleScope ScriptHub {
            foreach ($value in @('E896', 'U+E896', '0xe896', '&#xE896;', '\uE896', ([string][char]0xE896), ' E896 ')) { ConvertTo-ScriptHubGlyph -Value $value }
        }
        @($results | Select-Object -Unique) | Should -Be @([string][char]0xE896)
        InModuleScope ScriptHub { ConvertTo-ScriptHubGlyph -Value '1F4C1' } | Should -Be ([char]::ConvertFromUtf32(0x1F4C1))
        InModuleScope ScriptHub { @('', 'folder', 'D800', 'E8') | ForEach-Object { ConvertTo-ScriptHubGlyph -Value $_ } } | Should -Be @('', '', '', '')
    }

    It 'blocks edited copies only when the repo requires hashes' {
        $source = [pscustomobject]@{ Manifest = [pscustomobject]@{ RequirePinnedRef = $false; RequireHashes = $true }; IsPinned = $true; Ref = 'v1' }
        $verified = [pscustomobject]@{ Status = 'Verified' }
        InModuleScope ScriptHub -Parameters @{ S = $source; I = $verified } { param($S, $I) Get-ScriptHubRunBlock -Source $S -Integrity $I } | Should -Be ''
        InModuleScope ScriptHub -Parameters @{ S = $source; I = $verified } { param($S, $I) Get-ScriptHubRunBlock -Source $S -Integrity $I -Edited } | Should -Match 'edited copy'
        $source.Manifest.RequireHashes = $false
        InModuleScope ScriptHub -Parameters @{ S = $source; I = $verified } { param($S, $I) Get-ScriptHubRunBlock -Source $S -Integrity $I -Edited } | Should -Be ''
    }

    It 'survives broken JSON' {
        $root = Join-Path $TestDrive 'm3'
        Write-TestFile -Path (Join-Path $root 'scripthub.json') -Text '{ not json'
        $m = InModuleScope ScriptHub -Parameters @{ R = $root } { param($R) Read-ScriptHubManifest -Root $R }
        $m.Found | Should -BeTrue
        @($m.Warnings).Count | Should -Be 1
    }

    It 'local source: manifest path, exclude and include apply; -Path wins' {
        $root = Join-Path $TestDrive 'm4'
        Write-TestFile -Path (Join-Path $root 'scripthub.json') -Text '{ "path": "scripts", "exclude": ["**/draft/**", "old-*"] }'
        Write-TestFile -Path (Join-Path $root 'scripts\A.ps1') -Text '1'
        Write-TestFile -Path (Join-Path $root 'scripts\draft\B.ps1') -Text '1'
        Write-TestFile -Path (Join-Path $root 'scripts\old-C.ps1') -Text '1'
        Write-TestFile -Path (Join-Path $root 'other\D.ps1') -Text '1'

        $summary = Start-ScriptHub -LocalPath $root -Headless
        $summary.ScriptCount | Should -Be 1
        $summary.ContentRoot | Should -Match 'scripts$'

        $other = Start-ScriptHub -LocalPath $root -Path 'other' -Headless
        $other.ScriptCount | Should -Be 1
        $other.ContentRoot | Should -Match 'other$'
    }
}

Describe 'Tree exclude globs' {
    It 'matches <Glob> against relative paths' -TestCases @(
        @{ Glob = '**/Cleanup/**'; Gone = 'Cleanup' }
        @{ Glob = 'Tools/Show-*'; Gone = 'Tools/Show-Parameters.ps1' }
        @{ Glob = '*.md'; Gone = 'README.md' }
    ) {
        param($Glob, $Gone)
        $fixture = Join-Path (Split-Path -Parent $PSScriptRoot) 'tests\fixtures\sample-scripts'
        $paths = InModuleScope ScriptHub -Parameters @{ F = $fixture; G = $Glob } {
            param($F, $G)
            (Get-ScriptTreeNode -Tree (Get-ScriptTree -Root $F -Exclude $G)).RelativePath
        }
        $paths | Should -Not -Contain $Gone
        @($paths).Count | Should -BeGreaterThan 5
    }
}

Describe 'Integrity (scripthub.hashes.json)' {
    BeforeAll {
        $script:HashRoot = Join-Path $TestDrive 'hashes'
        Write-TestFile -Path (Join-Path $script:HashRoot 'Lf.ps1') -Text "'a'`n'b'`n"
        Write-TestFile -Path (Join-Path $script:HashRoot 'Crlf.ps1') -Text "'a'`r`n'b'`r`n"
        Write-TestFile -Path (Join-Path $script:HashRoot 'sub\Other.ps1') -Text 'Get-Date'
        $script:HashResult = Update-ScriptHubHashes -Path $script:HashRoot
    }

    It 'writes a sorted, LF, ASCII hash file' {
        $script:HashResult.Changed | Should -BeTrue
        $script:HashResult.FileCount | Should -Be 3
        $bytes = [System.IO.File]::ReadAllBytes($script:HashResult.Path)
        [Array]::IndexOf($bytes, [byte]13) | Should -Be -1
        @($bytes | Where-Object { $_ -gt 127 }).Count | Should -Be 0
        $data = Get-Content -LiteralPath $script:HashResult.Path -Raw | ConvertFrom-Json
        $data.algorithm | Should -Be 'SHA256'
        @($data.files.PSObject.Properties.Name) | Should -Be @('Crlf.ps1', 'Lf.ps1', 'sub/Other.ps1')
    }

    It 'normalizes CRLF so both line endings hash the same' {
        $data = Get-Content -LiteralPath $script:HashResult.Path -Raw | ConvertFrom-Json
        $data.files.'Crlf.ps1' | Should -Be $data.files.'Lf.ps1'
    }

    It 'leaves the file alone when nothing changed' {
        $before = [System.IO.File]::ReadAllText($script:HashResult.Path)
        (Update-ScriptHubHashes -Path $script:HashRoot).Changed | Should -BeFalse
        [System.IO.File]::ReadAllText($script:HashResult.Path) | Should -Be $before
    }

    It 'reports Verified, Mismatch and NotListed, and hides the hash file from the tree' {
        Write-TestFile -Path (Join-Path $script:HashRoot 'New.ps1') -Text 'new'
        $source = InModuleScope ScriptHub -Parameters @{ R = $script:HashRoot } { param($R) Get-ScriptHubSource -LocalPath $R }
        $source.Hashes.Found | Should -BeTrue
        $status = InModuleScope ScriptHub -Parameters @{ S = $source; R = $script:HashRoot } {
            param($S, $R)
            @{
                Lf    = (Get-ScriptHubIntegrity -HashInfo $S.Hashes -FullPath (Join-Path $R 'Lf.ps1')).Status
                Other = (Get-ScriptHubIntegrity -HashInfo $S.Hashes -FullPath (Join-Path $R 'sub\Other.ps1')).Status
                New   = (Get-ScriptHubIntegrity -HashInfo $S.Hashes -FullPath (Join-Path $R 'New.ps1')).Status
            }
        }
        $status.Lf | Should -Be 'Verified'
        $status.Other | Should -Be 'Verified'
        $status.New | Should -Be 'NotListed'

        Write-TestFile -Path (Join-Path $script:HashRoot 'Lf.ps1') -Text "'tampered'"
        $summary = Start-ScriptHub -LocalPath $script:HashRoot -Headless -ErrorAction SilentlyContinue -ErrorVariable errs
        $summary.IntegrityMismatches | Should -Be @('Lf.ps1')
        @($errs | Where-Object { $_.FullyQualifiedErrorId -like 'ScriptHub.IntegrityMismatch*' }).Count | Should -Be 1
        $summary.FileCount | Should -Be 4   # scripthub.hashes.json is not listed
    }

    It 'NoHashFile when the repo has none' {
        $status = InModuleScope ScriptHub { (Get-ScriptHubIntegrity -HashInfo $null -FullPath 'C:\x.ps1').Status }
        $status | Should -Be 'NoHashFile'
    }

    It 'repo policy blocks Run for an unpinned ref or an unlisted file' {
        InModuleScope ScriptHub {
            $manifest = [pscustomobject]@{ RequirePinnedRef = $true; RequireHashes = $true }
            $branch = [pscustomobject]@{ Manifest = $manifest; IsPinned = $false; Ref = 'main' }
            $pinned = [pscustomobject]@{ Manifest = $manifest; IsPinned = $true; Ref = 'v1' }
            Get-ScriptHubRunBlock -Source $branch -Integrity ([pscustomobject]@{ Status = 'Verified' }) | Should -Match 'tag or commit'
            Get-ScriptHubRunBlock -Source $pinned -Integrity ([pscustomobject]@{ Status = 'NotListed' }) | Should -Match 'listed in scripthub.hashes.json'
            Get-ScriptHubRunBlock -Source $pinned -Integrity ([pscustomobject]@{ Status = 'Verified' }) | Should -Be ''
            # A mismatch is not a block: it needs "Run anyway".
            Get-ScriptHubRunBlock -Source $pinned -Integrity ([pscustomobject]@{ Status = 'Mismatch' }) | Should -Be ''
        }
    }

    It 'history records commit, integrity, override and cache use' {
        InModuleScope ScriptHub {
            $entry = New-ScriptHubRunHistoryEntry -Source 'github:o/r' -RelativePath 'a.ps1' -Ref 'main' -Sha256 'AB' -Commit 'abc' -Integrity 'Mismatch' -Override $true -FromCache $true
            $entry.commit | Should -Be 'abc'
            $entry.integrity | Should -Be 'Mismatch'
            $entry.override | Should -BeTrue
            $entry.cached | Should -BeTrue
        }
    }
}

Describe 'Repo defaults for the Run bar' {
    It 'scripthub.json defaultShell/elevate apply below the script header' {
        InModuleScope ScriptHub {
            $environment = [pscustomobject]@{ PwshPath = 'C:\pwsh.exe'; IsElevated = $false; IsSystem = $false }
            $plain = Get-ScriptHubScriptInfo -Text 'param()'
            $d = Get-ScriptHubRunDefault -Metadata $plain -Environment $environment -RepoShell 'powershell' -RepoElevate $false
            $d.Shell | Should -Be 'powershell'
            $d.Elevate | Should -BeFalse

            $header = Get-ScriptHubScriptInfo -Text "# scripthub: shell=pwsh; elevate=true`nparam()"
            $d = Get-ScriptHubRunDefault -Metadata $header -Environment $environment -RepoShell 'powershell' -RepoElevate $false
            $d.Shell | Should -Be 'pwsh'
            $d.Elevate | Should -BeTrue

            $admin = Get-ScriptHubScriptInfo -Text "#Requires -RunAsAdministrator`nparam()"
            (Get-ScriptHubRunDefault -Metadata $admin -Environment $environment -RepoElevate $false).Elevate | Should -BeTrue

            (Get-ScriptHubRunDefault -Metadata $plain -Environment $environment -RepoElevate $true).Elevate | Should -BeTrue
            $off = Get-ScriptHubScriptInfo -Text "# scripthub: elevate=false`nparam()"
            (Get-ScriptHubRunDefault -Metadata $off -Environment $environment -RepoElevate $true).Elevate | Should -BeFalse

            $noPwsh = [pscustomobject]@{ PwshPath = ''; IsElevated = $false; IsSystem = $false }
            $d = Get-ScriptHubRunDefault -Metadata $plain -Environment $noPwsh -RepoShell 'pwsh'
            $d.Shell | Should -Be 'powershell'
            $d.Note | Should -Be ''   # the repo default is a preference, not a requirement
        }
    }
}

Describe 'Update notice' {
    BeforeAll {
        $script:Releases = @'
[
  { "tag_name": "v26.12.26.3", "html_url": "https://example.invalid/old", "prerelease": true, "draft": false },
  { "tag_name": "v1.1.0-beta2", "html_url": "https://example.invalid/pre", "prerelease": true, "draft": false },
  { "tag_name": "v1.1.0-beta1", "html_url": "https://example.invalid/pre1", "prerelease": true, "draft": false },
  { "tag_name": "v1.0.1", "html_url": "https://example.invalid/stable", "prerelease": false, "draft": false },
  { "tag_name": "v2.0.0", "html_url": "https://example.invalid/draft", "prerelease": false, "draft": true },
  { "tag_name": "nightly", "html_url": "https://example.invalid/n", "prerelease": false, "draft": false }
]
'@
    }

    BeforeEach { Mock -ModuleName ScriptHub Test-ScriptHubGalleryVersion { $true } }   # no network

    It 'orders alpha, beta, rc and stable, and ignores date versions' {
        InModuleScope ScriptHub {
            $keys = @('v1.0.0-alpha9', '1.0.0-beta1', 'v1.0.0-beta2', 'v1.0.0-beta10', 'v1.0.0-rc1', 'v1.0.0', 'v1.0.1-beta1', 'v1.10.0') | ForEach-Object { (ConvertTo-ScriptHubReleaseVersion -Tag $_).Key }
            for ($i = 1; $i -lt $keys.Count; $i++) { $keys[$i] | Should -BeGreaterThan $keys[$i - 1] }
            foreach ($tag in 'v26.12.26.3', 'nightly', '', '1.0', 'v1.0.0-preview1') { ConvertTo-ScriptHubReleaseVersion -Tag $tag | Should -BeNullOrEmpty }
        }
    }

    It 'offers <Current> the update to <Expected>' -ForEach @(
        @{ Current = '26.12.26.3'; Maturity = 'Alpha'; Tag = 'v1.0.0-beta1'; Pre = 'true'; Expected = '1.0.0-beta1' }
        @{ Current = '1.0.0-beta1'; Maturity = 'Beta'; Tag = 'v1.0.0'; Pre = 'false'; Expected = '1.0.0' }
    ) {
        $json = '[{ "tag_name": "' + $Tag + '", "html_url": "u", "prerelease": ' + $Pre + ', "draft": false }]'
        $info = InModuleScope ScriptHub -Parameters @{ J = $json; C = $Current; M = $Maturity } {
            param($J, $C, $M)
            Get-ScriptHubUpdateInfo -Settings @{} -CurrentVersion $C -Maturity $M -InstallKind 'Gallery' -ReleasesJson $J
        }
        $info.Version | Should -Be $Expected
        $info.CanUpdate | Should -BeTrue
    }

    It 'Stable sees only stable releases' {
        $info = InModuleScope ScriptHub -Parameters @{ J = $script:Releases } {
            param($J)
            Get-ScriptHubUpdateInfo -Settings @{} -CurrentVersion '1.0.0' -Maturity 'Stable' -InstallKind 'Gallery' -ReleasesJson $J
        }
        $info.Version | Should -Be '1.0.1'
        $info.Hint | Should -BeNullOrEmpty
    }

    It 'Alpha/Beta see pre-releases too; launcher users get the $HubVer hint' {
        $info = InModuleScope ScriptHub -Parameters @{ J = $script:Releases } {
            param($J)
            Get-ScriptHubUpdateInfo -Settings @{} -CurrentVersion '1.0.0-beta1' -Maturity 'Beta' -InstallKind 'Launcher' -ReleasesJson $J
        }
        $info.Version | Should -Be '1.1.0-beta2'
        $info.IsPrerelease | Should -BeTrue
        $info.Hint | Should -Match 'HubVer'
        $info.CanUpdate | Should -BeFalse
    }

    It 'nothing when current, skipped, or a development build' {
        InModuleScope ScriptHub -Parameters @{ J = $script:Releases } {
            param($J)
            Get-ScriptHubUpdateInfo -Settings @{} -CurrentVersion '1.0.1' -Maturity 'Stable' -ReleasesJson $J | Should -BeNullOrEmpty
            Get-ScriptHubUpdateInfo -Settings @{ SkippedVersion = '1.0.1' } -CurrentVersion '1.0.0' -Maturity 'Stable' -ReleasesJson $J | Should -BeNullOrEmpty
            Get-ScriptHubUpdateInfo -Settings @{} -CurrentVersion '0.0.0' -Maturity 'Alpha' | Should -BeNullOrEmpty
        }
    }

    It 'asks GitHub at most once per 24 hours and never throws' {
        Mock -ModuleName ScriptHub Save-ScriptHubDownload { throw 'offline' }
        InModuleScope ScriptHub {
            $recent = @{ LastUpdateCheck = [datetime]::UtcNow.AddHours(-1).ToString('o'); LatestVersion = '1.0.1'; LatestVersionUrl = 'u'; LatestIsPrerelease = $false }
            (Get-ScriptHubUpdateInfo -Settings $recent -CurrentVersion '1.0.0' -Maturity 'Stable' -InstallKind 'Gallery').Version | Should -Be '1.0.1'
            # PowerShell 7 reads the stored stamp back as a DateTime.
            $recent.LastUpdateCheck = [datetime]::UtcNow.AddHours(-2)
            (Get-ScriptHubUpdateInfo -Settings $recent -CurrentVersion '1.0.0' -Maturity 'Stable' -InstallKind 'Gallery').Version | Should -Be '1.0.1'

            $old = @{ LastUpdateCheck = [datetime]::UtcNow.AddDays(-2).ToString('o') }
            Get-ScriptHubUpdateInfo -Settings $old -CurrentVersion '1.0.0' -Maturity 'Stable' | Should -BeNullOrEmpty
            # A failed check counts too: an offline PC doesn't wait for the timeout on every launch.
            Get-ScriptHubUpdateInfo -Settings $old -CurrentVersion '1.0.0' -Maturity 'Stable' | Should -BeNullOrEmpty
        }
        Should -Invoke -ModuleName ScriptHub Save-ScriptHubDownload -Times 1 -Exactly
    }

    It 'offers an installed copy only what the Gallery has, and looks again in an hour' {
        InModuleScope ScriptHub -Parameters @{ J = $script:Releases } {
            param($J)
            Mock Test-ScriptHubGalleryVersion { $Version -ne '1.1.0-beta2' }
            $settings = @{}
            (Get-ScriptHubUpdateInfo -Settings $settings -CurrentVersion '1.0.0-beta1' -Maturity 'Beta' -InstallKind 'Gallery' -ReleasesJson $J).Version | Should -Be '1.1.0-beta1'
            ([datetime]::UtcNow - (ConvertTo-ScriptHubUtcDate -Value $settings.LastUpdateCheck)).TotalHours | Should -BeGreaterThan 22
            (Get-ScriptHubUpdateInfo -Settings @{} -CurrentVersion '1.0.0-beta1' -Maturity 'Beta' -InstallKind 'Launcher' -ReleasesJson $J).Version | Should -Be '1.1.0-beta2'

            Mock Test-ScriptHubGalleryVersion { $false }
            Get-ScriptHubUpdateInfo -Settings @{} -CurrentVersion '1.0.0' -Maturity 'Stable' -InstallKind 'Gallery' -ReleasesJson $J | Should -BeNullOrEmpty
            Mock Test-ScriptHubGalleryVersion { throw 'unreachable' }
            Get-ScriptHubUpdateInfo -Settings @{} -CurrentVersion '1.0.0' -Maturity 'Stable' -InstallKind 'Gallery' -ReleasesJson $J | Should -BeNullOrEmpty
        }
    }

    It '-Force asks now, offers a skipped version, and reports a failure' {
        InModuleScope ScriptHub -Parameters @{ J = $script:Releases } {
            param($J)
            $recent = { @{ LastUpdateCheck = [datetime]::UtcNow.ToString('o'); LatestVersion = '1.0.0'; SkippedVersion = '1.0.1' } }
            Mock Save-ScriptHubDownload { $J }
            Get-ScriptHubUpdateInfo -Settings (& $recent) -CurrentVersion '1.0.0' -Maturity 'Stable' -InstallKind 'Gallery' | Should -BeNullOrEmpty
            (Get-ScriptHubUpdateInfo -Settings (& $recent) -CurrentVersion '1.0.0' -Maturity 'Stable' -InstallKind 'Gallery' -Force).Version | Should -Be '1.0.1'
            Mock Save-ScriptHubDownload { throw 'offline' }
            { Get-ScriptHubUpdateInfo -Settings (& $recent) -CurrentVersion '1.0.0' -Maturity 'Stable' -Force } | Should -Throw '*offline*'
        }
    }

    It 'honors -NoUpdateCheck and SCRIPTHUB_NO_UPDATE_CHECK' {
        InModuleScope ScriptHub {
            Test-ScriptHubUpdateCheckDisabled -NoUpdateCheck | Should -BeTrue
            $saved = $env:SCRIPTHUB_NO_UPDATE_CHECK
            try {
                $env:SCRIPTHUB_NO_UPDATE_CHECK = '1'
                Test-ScriptHubUpdateCheckDisabled | Should -BeTrue
                $env:SCRIPTHUB_NO_UPDATE_CHECK = $null
                Test-ScriptHubUpdateCheckDisabled | Should -BeFalse
            }
            finally { $env:SCRIPTHUB_NO_UPDATE_CHECK = $saved }
        }
    }
}

Describe 'PowerShell Gallery lookup' {
    It 'tells listed, missing and unlisted versions apart, and sends no token' {
        InModuleScope ScriptHub {
            Mock Save-ScriptHubDownload { '<d:Published m:type="Edm.DateTime">2026-12-31T15:17:59.883</d:Published>' }
            Test-ScriptHubGalleryVersion -Version '1.0.0-beta3' | Should -BeTrue
            Should -Invoke Save-ScriptHubDownload -Times 1 -Exactly -ParameterFilter { $Uri -like "https://www.powershellgallery.com/*Version='1.0.0-beta3')" -and -not $Token }
            Mock Save-ScriptHubDownload { '<d:Published m:type="Edm.DateTime">1900-01-01T00:00:00</d:Published>' }
            Test-ScriptHubGalleryVersion -Version '1.0.0-beta3' | Should -BeFalse
            Mock Save-ScriptHubDownload { $e = New-Object System.InvalidOperationException 'x'; $e.Data['Kind'] = 'NotFound'; throw $e }
            Test-ScriptHubGalleryVersion -Version '1.0.0-beta4' | Should -BeFalse
            Mock Save-ScriptHubDownload { throw 'timeout' }
            { Test-ScriptHubGalleryVersion -Version '1.0.0-beta4' } | Should -Throw '*Gallery could not be reached*'
        }
    }
}

Describe 'Background runspace' {
    It 'imports the module and runs a private function' {
        $value = InModuleScope ScriptHub {
            $job = Start-ScriptHubBackgroundJob -Command 'Get-ScriptHubCacheName' -Arguments @{ Text = 'Contoso/IT Scripts' }
            $result = Receive-ScriptHubBackgroundJob -Job $job
            if ($result.Error) { throw $result.Error }
            $result.Value
        }
        $value | Should -Match '^contoso_it_scripts-[0-9a-f]{6}$'
    }

    It 'returns errors instead of throwing' {
        $result = InModuleScope ScriptHub {
            $job = Start-ScriptHubBackgroundJob -Command 'Get-ScriptHubSource' -Arguments @{ LocalPath = 'C:\does\not\exist\anywhere' }
            Receive-ScriptHubBackgroundJob -Job $job
        }
        $result.Error | Should -Not -BeNullOrEmpty
        $result.Error.Message | Should -Match 'Folder not found'
    }
}
