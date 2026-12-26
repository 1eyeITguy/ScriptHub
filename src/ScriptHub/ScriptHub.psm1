# ScriptHub module loader. Must stay compatible with Windows PowerShell 5.1 (see SPEC 3.1).
Set-StrictMode -Version 2.0

$script:ModuleRoot = $PSScriptRoot
$script:UI = $null   # window state while the GUI is open (see Private/Show-ScriptHubWindow.ps1)

# Version and maturity come from the manifest via the module's own info. Import-PowerShellDataFile is
# avoided on purpose: when 5.1 inherits PowerShell 7's PSModulePath it can resolve to an unloadable copy.
$thisModule = $ExecutionContext.SessionState.Module
$script:ModuleVersion = [version]'0.0.0'
$script:ModuleMaturity = 'Alpha'
if ($thisModule -and $thisModule.Version -gt [version]'0.0') {
    $script:ModuleVersion = $thisModule.Version
    $script:ModuleMaturity = 'Stable'
    $psData = $null
    if ($thisModule.PrivateData -is [hashtable] -and $thisModule.PrivateData.ContainsKey('PSData')) { $psData = $thisModule.PrivateData['PSData'] }
    if ($psData -is [hashtable] -and $psData.ContainsKey('Tags')) {
        foreach ($tag in @($psData['Tags'])) {
            if ($tag -eq 'Alpha' -or $tag -eq 'Beta') { $script:ModuleMaturity = $tag }
        }
    }
}
Remove-Variable -Name thisModule, psData, tag -ErrorAction SilentlyContinue

foreach ($folder in @('Private', 'Public')) {
    $folderPath = Join-Path $PSScriptRoot $folder
    foreach ($file in @(Get-ChildItem -LiteralPath $folderPath -Filter '*.ps1' -File | Sort-Object Name)) {
        . $file.FullName
    }
}
Remove-Variable -Name folder, folderPath, file -ErrorAction SilentlyContinue

Export-ModuleMember -Function 'Start-ScriptHub', 'Clear-ScriptHubCache', 'Update-ScriptHubHashes'
