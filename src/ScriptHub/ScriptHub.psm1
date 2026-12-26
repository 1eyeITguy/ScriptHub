# ScriptHub module loader. Must stay compatible with Windows PowerShell 5.1 (see SPEC 3.1).
Set-StrictMode -Version 2.0

$script:ModuleRoot = $PSScriptRoot
$script:UI = $null   # window state while the GUI is open (see Private/Show-ScriptHubWindow.ps1)

# Version and maturity are read from ScriptHub.psd1 with the PowerShell parser (SafeGetValue: data only, no code
# runs). The module's own info can't be used: while this file runs, its Version is still 0.0. Import-PowerShellDataFile
# is avoided on purpose: when 5.1 inherits PowerShell 7's PSModulePath it can resolve to an unloadable copy.
$script:ModuleVersion = [version]'0.0.0'   # 0.0.0 = dev build (no manifest next to this file)
$script:ModuleMaturity = 'Alpha'
$manifestPath = Join-Path $PSScriptRoot 'ScriptHub.psd1'
if (Test-Path -LiteralPath $manifestPath) {
    try {
        $manifestAst = [System.Management.Automation.Language.Parser]::ParseFile($manifestPath, [ref]$null, [ref]$null)
        $manifestTable = $manifestAst.Find({ param($node) $node -is [System.Management.Automation.Language.HashtableAst] }, $false)
        $manifestData = $manifestTable.SafeGetValue()
        if ($manifestData['ModuleVersion']) {
            $script:ModuleVersion = [version]$manifestData['ModuleVersion']
            $script:ModuleMaturity = 'Stable'
            $psData = $null
            if ($manifestData['PrivateData'] -is [hashtable]) { $psData = $manifestData['PrivateData']['PSData'] }
            if ($psData -is [hashtable]) {
                foreach ($tag in @($psData['Tags'])) {
                    if ($tag -eq 'Alpha' -or $tag -eq 'Beta') { $script:ModuleMaturity = $tag }
                }
            }
        }
    }
    catch { Write-Verbose "Could not read the version from ${manifestPath}: $($_.Exception.Message)" }
}
Remove-Variable -Name manifestPath, manifestAst, manifestTable, manifestData, psData, tag -ErrorAction SilentlyContinue
foreach ($folder in @('Private', 'Public')) {
    $folderPath = Join-Path $PSScriptRoot $folder
    foreach ($file in @(Get-ChildItem -LiteralPath $folderPath -Filter '*.ps1' -File | Sort-Object Name)) {
        . $file.FullName
    }
}
Remove-Variable -Name folder, folderPath, file -ErrorAction SilentlyContinue

Export-ModuleMember -Function 'Start-ScriptHub', 'Clear-ScriptHubCache', 'Update-ScriptHubHashes'
