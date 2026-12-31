@{
    RootModule           = 'ScriptHub.psm1'

    # Set by build/New-ScriptHubVersion.ps1, like Prerelease below. 0.0.0 means an unreleased development build.
    ModuleVersion        = '1.0.0'

    GUID                 = '37d8b268-b826-4679-9437-3688cdb0d4a8'
    Author               = 'Matthew Miles'
    Copyright            = '(c) 2026 Matthew Miles. MIT License.'
    Description          = 'ScriptHub: a modern WPF script browser for GitHub repos, local folders and network shares. Browse a scripts folder, read the code with syntax highlighting, fill in the parameters in a form, and run a script in a new PowerShell window, elevated when it needs to be. Runs on Windows PowerShell 5.1 and PowerShell 7. Start with: Start-ScriptHub -Owner <owner> -Repo <repo>'

    PowerShellVersion    = '5.1'
    CompatiblePSEditions = @('Desktop', 'Core')

    FunctionsToExport    = @('Start-ScriptHub', 'Clear-ScriptHubCache', 'Update-ScriptHubHashes')
    CmdletsToExport      = @()
    VariablesToExport    = @()
    AliasesToExport      = @()

    PrivateData          = @{
        PSData = @{
            Prerelease   = 'beta4'
            Tags         = @('WPF', 'GUI', 'Scripts', 'GitHub', 'Windows', 'PSEdition_Desktop', 'PSEdition_Core')
            LicenseUri   = 'https://github.com/1eyeITguy/ScriptHub/blob/main/LICENSE'
            ProjectUri   = 'https://github.com/1eyeITguy/ScriptHub'
            ReleaseNotes = 'https://github.com/1eyeITguy/ScriptHub/blob/main/CHANGELOG.md'
        }
    }
}
