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
    Set-ScriptHubWindowChrome -Window $Window -Theme $Theme
}

function Switch-ScriptHubTheme {
    # Swaps the theme live; DynamicResource references update without rebuilding the window.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]$Window,
        [Parameter(Mandatory = $true)][ValidateSet('Dark', 'Light')][string]$Theme
    )

    $Window.Resources.MergedDictionaries[0] = Get-ScriptHubThemeDictionary -Theme $Theme
    Set-ScriptHubWindowChrome -Window $Window -Theme $Theme
}

function Set-ScriptHubWindowChrome {
    # Window icon, and a title bar that matches the theme. The window keeps its native frame; the dark title bar
    # is a DWM attribute (Windows 10 1809 and later). Failures only cost the look, never the window.
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Changes the window, not the system.')]
    param(
        [Parameter(Mandatory = $true)]$Window,
        [Parameter(Mandatory = $true)][ValidateSet('Dark', 'Light')][string]$Theme
    )

    if ($null -eq $Window.Icon) {
        try {
            if ($null -eq $script:AppIcon) {
                $uri = New-Object System.Uri -ArgumentList (Join-Path $script:ModuleRoot 'UI\ScriptHub.ico')
                $script:AppIcon = [System.Windows.Media.Imaging.BitmapFrame]::Create($uri, [System.Windows.Media.Imaging.BitmapCreateOptions]::None, [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad)
            }
            $Window.Icon = $script:AppIcon
        }
        catch { Write-Verbose "Could not load the window icon: $($_.Exception.Message)" }
    }

    $Window.Resources['ScriptHub.Theme'] = $Theme
    $handle = (New-Object System.Windows.Interop.WindowInteropHelper -ArgumentList $Window).Handle
    if ($handle -ne [IntPtr]::Zero) {
        Set-ScriptHubTitleBar -Handle $handle -Dark ($Theme -eq 'Dark')
    }
    elseif (-not $Window.Resources.Contains('ScriptHub.ChromeHooked')) {
        # Not shown yet: apply once the window has a handle, before it is first drawn.
        $Window.Resources['ScriptHub.ChromeHooked'] = $true
        $Window.Add_SourceInitialized({
                $hwnd = (New-Object System.Windows.Interop.WindowInteropHelper -ArgumentList $this).Handle
                Set-ScriptHubTitleBar -Handle $hwnd -Dark ($this.Resources['ScriptHub.Theme'] -eq 'Dark')
            })
    }
}
$script:AppIcon = $null

function Set-ScriptHubTitleBar {
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Changes the window, not the system.')]
    param([Parameter(Mandatory = $true)][IntPtr]$Handle, [bool]$Dark)

    if ($script:NativeFailed) { return }
    try {
        if (-not ('ScriptHubNative.TitleBar' -as [type])) {
            # C# 5 only: Windows PowerShell 5.1 compiles it with the .NET Framework compiler.
            Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace ScriptHubNative {
    public static class TitleBar {
        [DllImport("dwmapi.dll")]
        private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attribute, ref int value, int size);

        public static void SetDark(IntPtr hwnd, bool dark) {
            int value = dark ? 1 : 0;
            // 20 = DWMWA_USE_IMMERSIVE_DARK_MODE; Windows 10 before 20H1 used 19.
            if (DwmSetWindowAttribute(hwnd, 20, ref value, 4) != 0) { DwmSetWindowAttribute(hwnd, 19, ref value, 4); }
        }
    }
}
'@
        }
        [ScriptHubNative.TitleBar]::SetDark($Handle, $Dark)
    }
    catch {
        $script:NativeFailed = $true
        Write-Verbose "Could not set the title bar color: $($_.Exception.Message)"
    }
}
$script:NativeFailed = $false
