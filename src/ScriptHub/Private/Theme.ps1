# Theme resolution (WPF-free) and theme dictionary loading/swapping (WPF).

function Resolve-ScriptHubTheme {
    # Maps Dark/Light/System to the concrete theme to show.
    [CmdletBinding()]
    [OutputType([string])]
    param([string]$Theme)

    if ($Theme -eq 'Light') { return 'Light' }
    if ($Theme -ne 'System') { return 'Dark' }

    try {
        $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
        $value = Get-ItemProperty -Path $key -Name 'AppsUseLightTheme' -ErrorAction Stop
        if ($value.AppsUseLightTheme -eq 1) { return 'Light' }
    }
    catch {
        Write-Verbose "Could not read the Windows app theme; using Dark. $($_.Exception.Message)"
    }
    return 'Dark'
}

function Import-ScriptHubXaml {
    # Loads a XAML file (UTF-8) into a WPF object.
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Path)

    $text = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
    return [System.Windows.Markup.XamlReader]::Parse($text)
}

function Get-ScriptHubThemeDictionary {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][ValidateSet('Dark', 'Light')][string]$Theme)

    return (Import-ScriptHubXaml -Path (Join-Path $script:ModuleRoot ('UI\Themes\{0}.xaml' -f $Theme)))
}

function Initialize-ScriptHubResourceDictionary {
    # Merges [0] theme dictionary and [1] control styles into the window. Switch-ScriptHubTheme replaces [0].
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$Window,
        [Parameter(Mandatory = $true)][ValidateSet('Dark', 'Light')][string]$Theme
    )

    $dictionaries = $Window.Resources.MergedDictionaries
    $dictionaries.Clear()
    $dictionaries.Add((Get-ScriptHubThemeDictionary -Theme $Theme))
    $dictionaries.Add((Import-ScriptHubXaml -Path (Join-Path $script:ModuleRoot 'UI\Styles\Controls.xaml')))
}

function Switch-ScriptHubTheme {
    # Swaps the theme live; DynamicResource references update without rebuilding the window.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$Window,
        [Parameter(Mandatory = $true)][ValidateSet('Dark', 'Light')][string]$Theme
    )

    $Window.Resources.MergedDictionaries[0] = Get-ScriptHubThemeDictionary -Theme $Theme
}
