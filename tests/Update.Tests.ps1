BeforeAll {
    Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) 'src\ScriptHub\ScriptHub.psd1') -Force

    # A fake modules folder: ScriptHub\<X.Y.Z>\PSGetModuleInfo.xml, as the two install tools write it.
    function New-FakeInstall {
        param([string[]]$Module, [string[]]$Resource)
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N') + '\Modules\ScriptHub')
        foreach ($version in @($Module) + @($Resource) | Where-Object { $_ }) {
            $folder = Join-Path $root ($version -split '-')[0]
            $null = New-Item -ItemType Directory -Path $folder -Force
            $tool = $(if ($Module -contains $version) { '<S N="PackageManagementProvider">NuGet</S>' } else { '<T>Microsoft.PowerShell.PSResourceGet.UtilClasses.ResourceType</T>' })
            [System.IO.File]::WriteAllText((Join-Path $folder 'PSGetModuleInfo.xml'), ('<S N="Version">{0}</S>{1}' -f $version, $tool))
        }
        return $root
    }
    function Get-Plan {
        param([string]$Root, [string]$Current, [string]$Version)
        InModuleScope ScriptHub -Parameters @{ R = (Join-Path $Root ($Current -split '-')[0]); C = $Current; V = $Version } {
            param($R, $C, $V)
            Get-ScriptHubUpdatePlan -Version $V -ModuleRoot $R -CurrentVersion $C -StartCommand 'Start-ScriptHub -Owner contoso -Repo it-scripts'
        }
    }
}

Describe 'Update commands' {
    It '<Current> -> <Version>: <Update>' -ForEach @(
        @{ Current = '1.0.0-beta1'; Version = '1.0.0-beta2'; Update = 'Update-Module ScriptHub -RequiredVersion 1.0.0-beta2 -AllowPrerelease -Force'; Replaces = '1.0.0-beta1' }
        @{ Current = '1.0.0-beta2'; Version = '1.0.0'; Update = 'Update-Module ScriptHub -RequiredVersion 1.0.0 -Force'; Replaces = '1.0.0-beta2' }
        @{ Current = '1.0.0'; Version = '1.0.1'; Update = 'Update-Module ScriptHub -RequiredVersion 1.0.1 -Force'; Replaces = '' }
        @{ Current = '1.0.0'; Version = '1.1.0-beta1'; Update = 'Update-Module ScriptHub -RequiredVersion 1.1.0-beta1 -AllowPrerelease -Force'; Replaces = '' }
    ) {
        $plan = Get-Plan -Root (New-FakeInstall -Module $Current) -Current $Current -Version $Version
        $plan.Commands | Should -BeExactly ("Remove-Module ScriptHub -ErrorAction SilentlyContinue`r`n" + $Update)
        $plan.Replaces | Should -BeExactly $Replaces
        [bool]$plan.Cleanup | Should -Be (-not $Replaces)   # the same X.Y.Z shares a folder: nothing is left behind
    }

    It 'uses Install-Module for a copy from Install-PSResource, which Update-Module refuses' {
        $plan = Get-Plan -Root (New-FakeInstall -Resource '1.0.0-beta1') -Current '1.0.0-beta1' -Version '1.0.0-beta2'
        $plan.Commands | Should -Match '(?m)^Install-Module ScriptHub -RequiredVersion 1\.0\.0-beta2 -AllowPrerelease -Scope CurrentUser -Force$'
        $plan.OldVersions.Count | Should -Be 0
    }

    It 'removes only older copies from Install-Module, and only when the new version is installed' {
        $root = New-FakeInstall -Module '1.0.0-beta2', '1.0.1', '2.0.0' -Resource '0.9.0'
        $plan = Get-Plan -Root $root -Current '1.0.1' -Version '1.1.0'
        $plan.OldVersions -join ',' | Should -BeExactly '1.0.0-beta2,1.0.1'
        $lines = $plan.Cleanup -split "`r`n"
        $lines[0] | Should -BeExactly 'if (Get-InstalledModule ScriptHub -RequiredVersion 1.1.0 -ErrorAction SilentlyContinue) {'
        $lines[1] | Should -BeExactly '    Uninstall-Module ScriptHub -RequiredVersion 1.0.0-beta2 -AllowPrerelease -Force'
        $lines[2] | Should -BeExactly '    Uninstall-Module ScriptHub -RequiredVersion 1.0.1 -Force'
        $lines[3] | Should -BeExactly '}'
    }

    It 'pastes as valid PowerShell: update, optional cleanup, then start' {
        $plan = Get-Plan -Root (New-FakeInstall -Module '1.0.0') -Current '1.0.0' -Version '1.0.1'
        foreach ($removeOld in $false, $true) {
            $text = InModuleScope ScriptHub -Parameters @{ P = $plan; R = $removeOld } { param($P, $R) Join-ScriptHubUpdatePlan -Plan $P -RemoveOld:$R }
            $errors = $null
            $null = [System.Management.Automation.Language.Parser]::ParseInput($text, [ref]$null, [ref]$errors)
            $errors.Count | Should -Be 0
            $text.Contains('Uninstall-Module') | Should -Be $removeOld
            $text | Should -Match 'Start-ScriptHub -Owner contoso -Repo it-scripts\r\n$'
        }
    }

    It 'rejects a version that is not a version' {
        { InModuleScope ScriptHub { Get-ScriptHubUpdatePlan -Version '1.0.1; Remove-Item C:\' } } | Should -Throw
    }
}

Describe 'Start command' {
    It 'opens the same scripts again and leaves out the token' {
        InModuleScope ScriptHub {
            Get-ScriptHubStartCommand -SourceArguments @{ Owner = 'contoso'; Repo = 'it-scripts'; Ref = ''; Token = 'secret'; Path = 'cloud scripts' } -ClearCacheOnExit |
                Should -BeExactly "Start-ScriptHub -Owner contoso -Repo it-scripts -Path 'cloud scripts' -ClearCacheOnExit"
            Get-ScriptHubStartCommand -SourceArguments @{ LocalPath = "C:\Bob's; scripts"; Include = @('*.ps1', '*.md') } |
                Should -BeExactly "Start-ScriptHub -LocalPath 'C:\Bob''s; scripts' -Include '*.ps1', '*.md'"
        }
    }
}

Describe 'Update window' {
    It 'shows the commands and offers cleanup only when there are older versions' {
        if ([System.Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') { Set-ItResult -Skipped -Because 'WPF needs an STA thread'; return }
        foreach ($case in @(@{ Current = '1.0.0'; Version = '1.0.1'; Visible = 'Visible' }, @{ Current = '1.0.0-beta1'; Version = '1.0.0-beta2'; Visible = 'Collapsed' })) {
            $plan = Get-Plan -Root (New-FakeInstall -Module $case.Current) -Current $case.Current -Version $case.Version
            InModuleScope ScriptHub -Parameters @{ P = $plan; Case = $case } {
                param($P, $Case)
                Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml
                $dialog = New-ScriptHubUpdateWindow -Plan $P -Version $Case.Version -CurrentVersion $Case.Current -Theme 'Dark' -Edition 'Desktop' -TokenNeeded
                $dialog.FindName('ChkUpdateCleanup').Visibility | Should -Be $Case.Visible
                $dialog.FindName('ChkUpdateCleanup').IsChecked | Should -BeFalse
                $dialog.FindName('TxtUpdateStep2').Text | Should -Match 'into Windows PowerShell and'
                $dialog.FindName('TxtUpdateNote').Text | Should -Match '-Token'
                $dialog.Close()
            }
        }
    }
}
