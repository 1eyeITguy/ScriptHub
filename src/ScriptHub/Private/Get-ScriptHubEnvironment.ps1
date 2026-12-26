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

function Get-ScriptHubVersionLabel {
    # 'ScriptHub 26.12.26.3 (Alpha)' for the status bar; -Short gives '26.12.26.3 Alpha' for the toolbar.
    [CmdletBinding()]
    [OutputType([string])]
    param([switch]$Short)

    $version = $(if ($script:ModuleVersion -eq [version]'0.0.0') { 'dev' } else { [string]$script:ModuleVersion })
    $maturity = $(if ($version -eq 'dev' -or $script:ModuleMaturity -eq 'Stable') { '' } else { $script:ModuleMaturity })
    if ($Short) { return ('{0} {1}' -f $version, $maturity).Trim() }
    if ($maturity) { return ('ScriptHub {0} ({1})' -f $version, $maturity) }
    return ('ScriptHub ' + $version)
}
