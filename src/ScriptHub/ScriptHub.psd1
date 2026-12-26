@{
    RootModule           = 'ScriptHub.psm1'

    # Set by build/New-ScriptHubVersion.ps1 (YY.M.D.N). 0.0.0 means an unreleased development build.
    ModuleVersion        = '26.12.26.1'

    GUID                 = '37d8b268-b826-4679-9437-3688cdb0d4a8'
    Author               = 'Matthew Miles'
    Copyright            = '(c) 2026 Matthew Miles. MIT License.'
    Description          = 'ScriptHub: a modern WPF script browser for GitHub repos. Browse a scripts folder, read the code with syntax highlighting, and run a script elevated with one click. Runs on Windows PowerShell 5.1 and PowerShell 7.'

    PowerShellVersion    = '5.1'
    CompatiblePSEditions = @('Desktop', 'Core')

    FunctionsToExport    = @('Start-ScriptHub', 'Clear-ScriptHubCache', 'Update-ScriptHubHashes')
    CmdletsToExport      = @()
    VariablesToExport    = @()
    AliasesToExport      = @()

    PrivateData          = @{
        PSData = @{
            # 'Alpha' / 'Beta' is the maturity label (see SPEC 17.1). Remove it when declared stable.
            Tags         = @('Alpha', 'WPF', 'GUI', 'Scripts', 'GitHub', 'Windows', 'PSEdition_Desktop', 'PSEdition_Core')
            LicenseUri   = 'https://github.com/1eyeITguy/ScriptHub/blob/main/LICENSE'
            ProjectUri   = 'https://github.com/1eyeITguy/ScriptHub'
            ReleaseNotes = 'See CHANGELOG.md'
        }
    }
}
