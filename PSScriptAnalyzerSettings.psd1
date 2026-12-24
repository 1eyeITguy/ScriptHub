# PSScriptAnalyzer settings (SPEC 3.1, 17.4). The PSUseCompatible* rules fail the build on syntax,
# cmdlets, commands or types that Windows PowerShell 5.1 (or PowerShell 7) doesn't have.
@{
    Severity     = @('Error', 'Warning')

    ExcludeRules = @()

    Rules        = @{
        PSUseCompatibleSyntax   = @{
            Enable         = $true
            TargetVersions = @('5.1', '7.0')
        }

        PSUseCompatibleCmdlets  = @{
            compatibility = @('desktop-5.1.14393.206-windows', 'core-6.1.0-windows')
        }

        PSUseCompatibleCommands = @{
            Enable         = $true
            TargetProfiles = @(
                'win-48_x64_10.0.17763.0_5.1.17763.316_x64_4.0.30319.42000_framework'   # Windows 10, PowerShell 5.1
                'win-4_x64_10.0.18362.0_7.0.0_x64_3.1.2_core'                           # Windows 10, PowerShell 7.0
            )
        }

        PSUseCompatibleTypes    = @{
            Enable         = $true
            TargetProfiles = @(
                'win-48_x64_10.0.17763.0_5.1.17763.316_x64_4.0.30319.42000_framework'
                'win-4_x64_10.0.18362.0_7.0.0_x64_3.1.2_core'
            )
        }
    }
}
