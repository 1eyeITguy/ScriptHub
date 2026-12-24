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

    $pwshPath = $null
    $pwshCommand = Get-Command -Name 'pwsh.exe' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($pwshCommand) { $pwshPath = $pwshCommand.Source }

    return [pscustomobject]@{
        PSEdition  = $edition
        PSVersion  = $version
        ShellLabel = $shellLabel
        IsElevated = ($isAdmin -or $isSystem)
        IsSystem   = $isSystem
        UserName   = $identity.Name
        PwshPath   = $pwshPath
    }
}

function Get-ScriptHubVersionLabel {
    [CmdletBinding()]
    [OutputType([string])]
    param()

    if ($script:ModuleVersion -eq [version]'0.0.0') { return 'ScriptHub dev' }
    $label = 'ScriptHub {0}' -f $script:ModuleVersion
    if ($script:ModuleMaturity -ne 'Stable') { $label += ' ({0})' -f $script:ModuleMaturity }
    return $label
}
