#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.5.0' }
# WPF smoke tests: the XAML loads with the themes, and the confirmation dialog and badge pills build.
# Needs an STA thread (pwsh and powershell.exe both default to STA); skipped otherwise.

BeforeAll {
    $repoRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $repoRoot 'src\ScriptHub\ScriptHub.psd1') -Force
    $script:IsSta = ([System.Threading.Thread]::CurrentThread.GetApartmentState() -eq [System.Threading.ApartmentState]::STA)
    if ($script:IsSta) { Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml }
}

AfterAll {
    Remove-Module ScriptHub -Force -ErrorAction SilentlyContinue
}

Describe 'Run UI (WPF)' {
    It 'loads the main window with every Run element, in <Theme>' -ForEach @(@{ Theme = 'Dark' }, @{ Theme = 'Light' }) {
        if (-not $script:IsSta) { Set-ItResult -Skipped -Because 'WPF needs an STA thread'; return }
        $missing = InModuleScope ScriptHub -Parameters @{ Theme = $Theme } {
            param($Theme)
            $window = Import-ScriptHubXaml -Path (Join-Path $script:ModuleRoot 'UI\MainWindow.xaml')
            Initialize-ScriptHubResourceDictionary -Window $window -Theme $Theme
            $names = 'RunBar', 'BtnRun', 'RunOptions', 'RbShellPwsh', 'RbShellWinPS', 'ChkElevated', 'TxtRunStatus', 'ParamHost',
            'BtnParamToggle', 'TxtParamChevron', 'TxtParamHeader', 'ParamSetHost', 'CmbParamSet', 'ParamScroll', 'GridParams',
            'MetaRow', 'PnlBadges', 'TxtSynopsis',
            'Banner', 'TxtBanner', 'BtnBannerRetry', 'BtnBannerClose', 'UpdateBanner', 'TxtUpdateBanner', 'BtnReleaseNotes',
            'BtnSkipVersion', 'BtnUpdateClose', 'StatusIntegrity', 'TxtStatusIntegrity', 'StatusPwsh', 'TxtStatusPwsh'
            @($names | Where-Object { $null -eq $window.FindName($_) })
            foreach ($key in 'BadgePill', 'FormTextBox', 'Brush.Badge.Admin', 'Brush.Error', 'Brush.Popup', 'Brush.RunBar',
                'Brush.Badge.Verified', 'Brush.Badge.Mismatch', 'Brush.Badge.Unlisted') {
                if ($null -eq $window.TryFindResource($key)) { "resource:$key" }
            }
        }
        $missing | Should -BeNullOrEmpty
    }

    It 'loads the confirmation dialog with its named parts' {
        if (-not $script:IsSta) { Set-ItResult -Skipped -Because 'WPF needs an STA thread'; return }
        $missing = InModuleScope ScriptHub {
            $dialog = Import-ScriptHubXaml -Path (Join-Path $script:ModuleRoot 'UI\ConfirmRun.xaml')
            Initialize-ScriptHubResourceDictionary -Window $dialog -Theme 'Dark'
            $grid = $dialog.FindName('GridConfirmInfo')
            Add-ScriptHubInfoRow -Grid $grid -Label 'SHA256' -Value ('A' * 64) -Monospace
            if ($grid.Children.Count -ne 2) { 'info row' }
            @('TxtConfirmTitle', 'TxtConfirmSubtitle', 'WarnHost', 'TxtConfirmWarning', 'ChkDontAsk', 'BtnConfirmRun', 'TxtConfirmRun', 'BtnCancel' |
                    Where-Object { $null -eq $dialog.FindName($_) })
        }
        $missing | Should -BeNullOrEmpty
    }

    It 'loads the loading window with its named parts, in <Theme>' -ForEach @(@{ Theme = 'Dark' }, @{ Theme = 'Light' }) {
        if (-not $script:IsSta) { Set-ItResult -Skipped -Because 'WPF needs an STA thread'; return }
        $missing = InModuleScope ScriptHub -Parameters @{ Theme = $Theme } {
            param($Theme)
            $window = Import-ScriptHubXaml -Path (Join-Path $script:ModuleRoot 'UI\Loading.xaml')
            Initialize-ScriptHubResourceDictionary -Window $window -Theme $Theme
            @('TxtLoadingTitle', 'TxtLoadingStage', 'LoadingErrorHost', 'TxtLoadingError', 'PbLoading', 'BtnLoadingCancel', 'BtnLoadingRetry' |
                    Where-Object { $null -eq $window.FindName($_) })
        }
        $missing | Should -BeNullOrEmpty
    }

    It 'builds integrity pills' {
        if (-not $script:IsSta) { Set-ItResult -Skipped -Because 'WPF needs an STA thread'; return }
        $texts = InModuleScope ScriptHub {
            foreach ($status in 'Verified', 'Mismatch', 'NotListed', 'NoHashFile') {
                $badge = Get-ScriptHubIntegrityBadge -Integrity ([pscustomobject]@{ Status = $status; Expected = 'A'; Actual = 'B' })
                if ($badge) { $pill = Build-ScriptHubBadgePill -Badge $badge; $pill.Child.Children[$pill.Child.Children.Count - 1].Text } else { '-' }
            }
        }
        $texts | Should -Be @('Verified', 'Hash mismatch', 'Not listed', '-')
    }

    It 'builds a badge pill for every badge kind' {
        if (-not $script:IsSta) { Set-ItResult -Skipped -Because 'WPF needs an STA thread'; return }
        $texts = InModuleScope ScriptHub {
            $info = Get-ScriptHubScriptInfo -Text "#Requires -RunAsAdministrator`n#Requires -Version 7.0`n# scripthub: tags=reboot,readonly,custom`n'x'"
            foreach ($badge in $info.Badges) {
                $pill = Build-ScriptHubBadgePill -Badge $badge
                $pill.Child.Children[$pill.Child.Children.Count - 1].Text
            }
        }
        $texts | Should -Be @('Admin', 'PS 7+', 'Reboot', 'Read-only', 'custom')
    }

    It 'gives .ps1 tree nodes a raw (bindable) badge collection' {
        if (-not $script:IsSta) { Set-ItResult -Skipped -Because 'WPF needs an STA thread'; return }
        $fixture = Join-Path (Split-Path -Parent $PSScriptRoot) 'tests\fixtures\sample-scripts'
        $result = InModuleScope ScriptHub -Parameters @{ Fixture = $fixture } {
            param($Fixture)
            $tree = Get-ScriptTree -Root $Fixture
            $nodes = @(Add-ScriptHubTreeBadgeSlot -Tree $tree)
            $value = $nodes[0].PSObject.Properties['TreeBadges'].Value
            [pscustomobject]@{ Count = $nodes.Count; IsRaw = ($value -is [System.Collections.IEnumerable] -and $value -isnot [psobject]); Type = $value.GetType().Name }
        }
        $result.Count | Should -BeGreaterThan 5
        $result.Type | Should -Match 'ObservableCollection'
        $result.IsRaw | Should -BeTrue
    }
}

Describe 'Long text in the small windows' {
    It '<Name> keeps inside <File>' -ForEach @(
        @{ File = 'About.xaml'; Name = 'TxtAboutVersion' }
        @{ File = 'About.xaml'; Name = 'TxtAboutUpdate' }
        @{ File = 'ConfirmRun.xaml'; Name = 'TxtConfirmTitle' }
        @{ File = 'Loading.xaml'; Name = 'TxtLoadingTitle' }
    ) {
        InModuleScope ScriptHub -Parameters @{ File = $File; Name = $Name } {
            param($File, $Name)
            $window = Import-ScriptHubXaml -Path (Join-Path $script:ModuleRoot ('UI\' + $File))
            $block = $window.FindName($Name)
            $block.Visibility = [System.Windows.Visibility]::Visible
            $block.Text = 'Latest code from main, commit cff254a (not a release; newer than 1.0.0-beta1) ' * 3
            $content = $window.Content
            $size = New-Object System.Windows.Size -ArgumentList 460, 1000
            $content.Measure($size)
            $content.Arrange((New-Object System.Windows.Rect -ArgumentList $size))
            $right = $block.TranslatePoint((New-Object System.Windows.Point -ArgumentList $block.ActualWidth, 0), $content).X
            $block.ActualWidth | Should -BeGreaterThan 100
            $right | Should -BeLessOrEqual 460
            if ($Name -eq 'TxtAboutVersion') { $block.ActualHeight | Should -BeGreaterThan 30 }   # wrapped, not trimmed
        }
    }
}
