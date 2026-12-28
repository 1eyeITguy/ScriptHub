# ScriptHub module loader. Everything here must also run on Windows PowerShell 5.1.
Set-StrictMode -Version 2.0

$script:ModuleRoot = $PSScriptRoot
$script:UI = $null   # window state while the GUI is open (Show-ScriptHubWindow.ps1)

# Version, maturity and project links come from ScriptHub.psd1, read with the parser (SafeGetValue runs no code).
# The module's own info can't be used: while this file runs its Version is still 0.0. Import-PowerShellDataFile is
# avoided because 5.1 started from PowerShell 7 inherits a PSModulePath where it can resolve to an unloadable copy.
$script:ModuleVersion = [version]'0.0.0'   # 0.0.0 = dev build
$script:ModuleVersionText = '0.0.0'        # with the pre-release label: '1.0.0-beta1'. Matches the release tag.
$script:ModulePrerelease = ''              # 'beta1', '' for a stable release
$script:ModuleMaturity = 'Alpha'           # Alpha, Beta, RC or Stable
$script:ModuleInfo = @{
    Author     = 'Matthew Miles'
    Copyright  = '(c) 2026 Matthew Miles. MIT License.'
    ProjectUri = 'https://github.com/1eyeITguy/ScriptHub'
    LicenseUri = 'https://github.com/1eyeITguy/ScriptHub/blob/main/LICENSE'
}
$manifestPath = Join-Path $PSScriptRoot 'ScriptHub.psd1'
if (Test-Path -LiteralPath $manifestPath) {
    try {
        $manifestAst = [System.Management.Automation.Language.Parser]::ParseFile($manifestPath, [ref]$null, [ref]$null)
        $manifest = $manifestAst.Find({ param($node) $node -is [System.Management.Automation.Language.HashtableAst] }, $false).SafeGetValue()
        $psData = @{}
        if ($manifest['PrivateData'] -is [hashtable] -and $manifest['PrivateData']['PSData'] -is [hashtable]) { $psData = $manifest['PrivateData']['PSData'] }
        foreach ($key in 'Author', 'Copyright') { if ($manifest[$key]) { $script:ModuleInfo[$key] = [string]$manifest[$key] } }
        foreach ($key in 'ProjectUri', 'LicenseUri') { if ($psData[$key]) { $script:ModuleInfo[$key] = ([string]$psData[$key]).TrimEnd('/') } }
        if ($manifest['ModuleVersion']) {
            $script:ModuleVersion = [version]$manifest['ModuleVersion']
            $script:ModuleVersionText = [string]$manifest['ModuleVersion']
            $script:ModulePrerelease = [string]$psData['Prerelease']
            if ($script:ModulePrerelease) { $script:ModuleVersionText += '-' + $script:ModulePrerelease }
            if ($script:ModulePrerelease -like 'alpha*' -or @($psData['Tags']) -contains 'Alpha') { $script:ModuleMaturity = 'Alpha' }   # the tag: 26.12.26.x only
            elseif ($script:ModulePrerelease -like 'beta*') { $script:ModuleMaturity = 'Beta' }
            elseif ($script:ModulePrerelease) { $script:ModuleMaturity = 'RC' }
            else { $script:ModuleMaturity = 'Stable' }
        }
    }
    catch { Write-Verbose "Could not read ${manifestPath}: $($_.Exception.Message)" }
}
Remove-Variable -Name manifestPath, manifestAst, manifest, psData, key, tag -ErrorAction SilentlyContinue

foreach ($folder in @('Private', 'Public')) {
    foreach ($file in @(Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot $folder) -Filter '*.ps1' -File | Sort-Object Name)) {
        . $file.FullName
    }
}
Remove-Variable -Name folder, file -ErrorAction SilentlyContinue

# Release download, branch download (launcher $HubVer = 'main') or git checkout: see build.txt.
$script:ModuleBuild = Read-ScriptHubBuildInfo -Path (Join-Path $PSScriptRoot 'build.txt') -Version $script:ModuleVersionText

Export-ModuleMember -Function 'Start-ScriptHub', 'Clear-ScriptHubCache', 'Update-ScriptHubHashes'
