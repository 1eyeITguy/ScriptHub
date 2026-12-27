# Facts about the current process (shell, elevation). WPF-free.

function Get-ScriptHubEnvironment {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param()

    $identity = [System.Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object System.Security.Principal.WindowsPrincipal -ArgumentList $identity
    $isAdmin = $principal.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)
    $isSystem = ($null -ne $identity.User) -and ($identity.User.Value -eq 'S-1-5-18')

    $edition = 'Desktop'
    if ($PSVersionTable.ContainsKey('PSEdition')) { $edition = [string]$PSVersionTable.PSEdition }
    $version = $PSVersionTable.PSVersion
    $shellLabel = if ($edition -eq 'Core') {
        'pwsh {0}' -f $version
    }
    else {
        'Windows PowerShell {0}.{1}' -f $version.Major, $version.Minor
    }

    $pwsh = Find-ScriptHubPwsh
    $pwshPath = $null
    $pwshVersion = $null
    if ($pwsh) { $pwshPath = $pwsh.Path; $pwshVersion = $pwsh.Version }

    return [pscustomobject]@{
        PSEdition  = $edition
        PSVersion  = $version
        ShellLabel = $shellLabel
        IsElevated = ($isAdmin -or $isSystem)
        IsSystem   = $isSystem
        UserName   = $identity.Name
        PwshPath    = $pwshPath
        PwshVersion = $pwshVersion
        VSCodePath  = Find-ScriptHubVSCode
    }
}

function Find-ScriptHubVSCode {
    # Code.exe (or the Insiders build) for "Open in VS Code", or $null. Looks next to the 'code' command on
    # PATH, then in the user and machine install folders.
    [CmdletBinding()]
    [OutputType([string])]
    param()

    $candidates = New-Object System.Collections.Generic.List[string]
    foreach ($pair in @(@('code.cmd', 'Code.exe'), @('code-insiders.cmd', 'Code - Insiders.exe'))) {
        foreach ($command in @(Get-Command -Name $pair[0] -CommandType Application -ErrorAction SilentlyContinue)) {
            if (-not $command.Source) { continue }
            $candidates.Add((Join-Path -Path (Split-Path -Path (Split-Path -Path $command.Source -Parent) -Parent) -ChildPath $pair[1]))
            $candidates.Add($command.Source)
        }
    }
    $bases = @($env:ProgramW6432, $env:ProgramFiles)
    if ($env:LOCALAPPDATA) { $bases = @((Join-Path -Path $env:LOCALAPPDATA -ChildPath 'Programs')) + $bases }
    foreach ($base in $bases) {
        if ($base) { $candidates.Add((Join-Path -Path $base -ChildPath 'Microsoft VS Code\Code.exe')) }
    }
    foreach ($candidate in $candidates) {
        if ([System.IO.File]::Exists($candidate)) { return $candidate }
    }
    return $null
}

$script:PwshInstallHint = 'Install it with: winget install --id Microsoft.PowerShell (or from https://aka.ms/powershell).'

function Find-ScriptHubPwsh {
    # PowerShell 7 (pwsh.exe) for the Run bar: @{ Path; Version } or $null. Looks at the current process,
    # PATH, the default install folders and the Microsoft Store alias. Version is $null when it can't be read
    # (the Store alias is a 0-byte link).
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param()

    $candidates = New-Object System.Collections.Generic.List[string]
    if ($PSVersionTable.ContainsKey('PSEdition') -and $PSVersionTable.PSEdition -eq 'Core') {
        try {
            $self = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
            if ([System.IO.Path]::GetFileName($self) -eq 'pwsh.exe') { $candidates.Add($self) }
        }
        catch { $null = $_ }
    }
    foreach ($command in @(Get-Command -Name 'pwsh.exe' -CommandType Application -ErrorAction SilentlyContinue)) {
        if ($command.Source) { $candidates.Add($command.Source) }
    }
    foreach ($programFiles in @($env:ProgramW6432, $env:ProgramFiles)) {
        if (-not $programFiles) { continue }
        foreach ($folder in @('PowerShell\7', 'PowerShell\7-preview')) {
            $candidates.Add((Join-Path -Path (Join-Path -Path $programFiles -ChildPath $folder) -ChildPath 'pwsh.exe'))
        }
    }
    if ($env:LOCALAPPDATA) { $candidates.Add((Join-Path -Path $env:LOCALAPPDATA -ChildPath 'Microsoft\WindowsApps\pwsh.exe')) }

    foreach ($candidate in $candidates) {
        if (-not [System.IO.File]::Exists($candidate)) { continue }
        $version = $null
        try {
            $info = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($candidate)
            if ([string]$info.ProductVersion -match '^(\d+\.\d+(\.\d+)?)') { $version = [version]$Matches[1] }
        }
        catch { $version = $null }
        if ($null -ne $version -and $version.Major -lt 7) { continue }
        return [pscustomobject]@{ Path = $candidate; Version = $version }
    }
    return $null
}

function Get-ScriptHubPwshTooltip {
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory = $true)][pscustomobject]$Environment)

    if (-not $Environment.PwshPath) { return ('PowerShell 7 is not installed. ' + $script:PwshInstallHint) }
    if ($Environment.PwshVersion) { return ('PowerShell {0} - {1}' -f $Environment.PwshVersion, $Environment.PwshPath) }
    return $Environment.PwshPath
}

function Get-ScriptHubPwshLabel {
    # 'PowerShell 7.6' / 'PowerShell 7' / 'PowerShell 7 (not installed)' for the Run bar.
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory = $true)][pscustomobject]$Environment)

    if (-not $Environment.PwshPath) { return 'PowerShell 7 (not installed)' }
    if ($Environment.PwshVersion) { return ('PowerShell {0}.{1}' -f $Environment.PwshVersion.Major, $Environment.PwshVersion.Minor) }
    return 'PowerShell 7'
}

function Read-ScriptHubBuildInfo {
    # What this copy of ScriptHub is. build.txt holds two git placeholders that GitHub fills in when it builds a
    # download zip: the commit, and the refs pointing at it ("HEAD -> main, tag: v26.12.26.3"). Kind is:
    #   Release  a release download (refs include the tag for this version)
    #   Branch   a branch download, e.g. launcher $HubVer = 'main': newer than the version in ScriptHub.psd1
    #   Source   a git checkout or a copy without build.txt (placeholders not filled in)
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param([Parameter(Mandatory = $true)][string]$Path, [version]$Version = '0.0.0')

    $info = [pscustomobject]@{ Kind = 'Source'; Commit = ''; Branch = '' }
    $lines = @()
    try { if ([System.IO.File]::Exists($Path)) { $lines = @([System.IO.File]::ReadAllLines($Path)) } } catch { Write-Verbose "Could not read ${Path}: $($_.Exception.Message)" }
    if ($lines.Count -lt 1 -or $lines[0].Trim() -notmatch '^[0-9a-f]{40}([0-9a-f]{24})?$') { return $info }
    $info.Commit = $lines[0].Trim().Substring(0, 7)
    $refs = @()
    if ($lines.Count -gt 1) { $refs = @($lines[1].Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
    if ($refs -contains ('tag: v' + $Version)) { $info.Kind = 'Release'; return $info }
    $info.Kind = 'Branch'
    foreach ($ref in $refs) {
        if ($ref -match '^HEAD -> (.+)$') { $info.Branch = $Matches[1]; break }
        if (-not $info.Branch -and $ref -notmatch '^(tag: |HEAD$)') { $info.Branch = $ref -replace '^origin/', '' }
    }
    if (-not $info.Branch) { $info.Branch = 'branch' }
    return $info
}

function Get-ScriptHubVersionLabel {
    # 'ScriptHub 26.12.26.3 (Alpha)' for the status bar; -Short gives '26.12.26.3 Alpha' for the toolbar.
    # A branch download (launcher $HubVer = 'main') says so: 'main cff254a', 'ScriptHub main cff254a (after 26.12.26.3 Alpha)'.
    [CmdletBinding()]
    [OutputType([string])]
    param([switch]$Short, [switch]$Release)   # -Release: the release this copy is based on, '26.12.26.3 Alpha'

    $version = $(if ($script:ModuleVersion -eq [version]'0.0.0') { 'dev' } else { [string]$script:ModuleVersion })
    if ($Release) { return ('{0} {1}' -f $version, $(if ($version -eq 'dev' -or $script:ModuleMaturity -eq 'Stable') { '' } else { $script:ModuleMaturity })).Trim() }
    $build = $script:ModuleBuild
    if ($build -and $build.Kind -eq 'Branch') {
        $branchText = '{0} {1}' -f $build.Branch, $build.Commit
        if ($Short) { return $branchText }
        return ('ScriptHub {0} (after {1})' -f $branchText, (Get-ScriptHubVersionLabel -Release))
    }
    $maturity = $(if ($version -eq 'dev' -or $script:ModuleMaturity -eq 'Stable') { '' } else { $script:ModuleMaturity })
    if ($Short) { return ('{0} {1}' -f $version, $maturity).Trim() }
    if ($maturity) { return ('ScriptHub {0} ({1})' -f $version, $maturity) }
    return ('ScriptHub ' + $version)
}
