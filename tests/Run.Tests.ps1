#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.5.0' }
# Script metadata/badges, Run defaults, parameter conversion, the wrapper, history (all WPF-free).
# Must pass under both powershell.exe (5.1) and pwsh (7). Non-ASCII is built with [char] so this file stays ASCII.

BeforeAll {
    $repoRoot = Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $repoRoot 'src\ScriptHub\ScriptHub.psd1') -Force

    function Get-Info {
        param([string]$Text)
        InModuleScope ScriptHub -Parameters @{ Text = $Text } { param($Text) Get-ScriptHubScriptInfo -Text $Text }
    }
    function Get-Param {
        param([string]$Text, [string]$Name)
        (Get-Info -Text $Text).Parameters | Where-Object { $_.Name -eq $Name }
    }
    function New-FakeEnvironment {
        param([string]$PwshPath = 'C:\Program Files\PowerShell\7\pwsh.exe', [bool]$IsElevated = $false, [bool]$IsSystem = $false, [version]$PwshVersion)
        [pscustomobject]@{ PwshPath = $PwshPath; PwshVersion = $PwshVersion; IsElevated = $IsElevated; IsSystem = $IsSystem; UserName = 'TEST\user' }
    }
    function Get-RunParameter {
        param([string]$Text, [hashtable]$Values, [string]$Set)
        $info = Get-Info -Text $Text
        InModuleScope ScriptHub -Parameters @{ Info = $info; Values = $Values; Set = $Set } {
            param($Info, $Values, $Set)
            Get-ScriptHubRunParameter -Metadata $Info -ParameterSet $Set -Values $Values
        }
    }

    $script:AllKinds = @'
[CmdletBinding(DefaultParameterSetName = 'Simple')]
param(
    [Parameter(Mandatory)][string]$Name,
    [ValidateSet('Red', 'Green')][string]$Color = 'Green',
    [int]$Count = 3,
    [byte]$Small,
    [double]$Ratio,
    [switch]$Loud,
    [bool]$Confirm = $true,
    [string[]]$Items,
    [datetime]$When,
    [System.DayOfWeek]$Day,
    [ValidateSet(1, 2, 3)][int]$Level,
    $Untyped,
    [securestring]$Secret,
    [pscredential]$Credential,
    [hashtable]$Table,
    [Parameter(ParameterSetName = 'Detailed', Mandatory = $true)][string]$Detail,
    [Parameter(Mandatory = $false)][string]$NotMandatory
)
'@
}

AfterAll {
    Remove-Module ScriptHub -Force -ErrorAction SilentlyContinue
}

Describe 'Get-ScriptHubScriptInfo: help and #Requires' {
    It 'reads synopsis, description and .PARAMETER help' {
        $info = Get-Info -Text "<#`n.SYNOPSIS`n    Does a thing.`n.DESCRIPTION`n    Longer text.`n.PARAMETER Path`n    Where to look.`n#>`nparam([string]`$Path)"
        $info.Synopsis | Should -Be 'Does a thing.'
        $info.Description | Should -Be 'Longer text.'
        $info.Parameters[0].Help | Should -Be 'Where to look.'
    }

    It 'falls back to HelpMessage when there is no .PARAMETER help' {
        (Get-Param -Text "param([Parameter(HelpMessage = 'Type it')][string]`$X)" -Name 'X').Help | Should -Be 'Type it'
    }

    It 'flags #Requires -RunAsAdministrator as Admin' {
        $info = Get-Info -Text "#Requires -RunAsAdministrator`n'x'"
        $info.RequiresAdmin | Should -BeTrue
        $info.Badges.Name | Should -Contain 'Admin'
        $info.Elevate | Should -BeTrue
    }

    It 'treats #Requires -PSEdition Desktop as PS 5.1 only' {
        $info = Get-Info -Text "#Requires -PSEdition Desktop`n'x'"
        $info.PreferredShell | Should -Be 'powershell'
        $info.Badges.Name | Should -Contain 'PS 5.1 only'
    }

    It 'treats #Requires -Version 7 as PS 7+' {
        $info = Get-Info -Text "#Requires -Version 7.0`n'x'"
        $info.PreferredShell | Should -Be 'pwsh'
        $info.Badges.Name | Should -Contain 'PS 7+'
    }

    It 'does not treat #Requires -Version 5.1 (a minimum) as 5.1 only' {
        $info = Get-Info -Text "#Requires -Version 5.1`n'x'"
        $info.PreferredShell | Should -BeNullOrEmpty
        @($info.Badges).Count | Should -Be 0
    }

    It 'returns empty collections (not null) for a script with nothing to report' {
        $info = Get-Info -Text "'hello'"
        , $info.Badges | Should -BeOfType [object[]]
        @($info.Badges).Count | Should -Be 0
        @($info.Parameters).Count | Should -Be 0
        $info.Synopsis | Should -Be ''
    }

    It 'does not throw on a script with syntax errors' {
        $info = Get-Info -Text "<#`n.SYNOPSIS`n    Broken`n#>`nfunction X { 'unclosed"
        $info.ParseErrorCount | Should -BeGreaterThan 0
    }
}

Describe 'Get-ScriptHubScriptInfo: scripthub header' {
    It 'reads tags, elevate and shell' {
        $info = Get-Info -Text "# scripthub: tags=reboot,admin,Custom; shell=pwsh`n'x'"
        $info.Tags | Should -Be @('reboot', 'admin', 'custom')
        $info.PreferredShell | Should -Be 'pwsh'
        $info.Badges.Name | Should -Be @('Admin', 'PS 7+', 'Reboot', 'custom')
    }

    It 'reads the header in CRLF files, after a help block too' -ForEach @(@{ Eol = "`n" }, @{ Eol = "`r`n" }) {
        $text = (@('<#', '.SYNOPSIS', '    Does x.', '#>', '# scripthub: tags=readonly; shell=pwsh; elevate=false', "'x'") -join $Eol)
        $info = Get-Info -Text $text
        $info.Tags | Should -Be @('readonly')
        $info.PreferredShell | Should -Be 'pwsh'
        $info.Elevate | Should -BeFalse
        $info.Synopsis | Should -Be 'Does x.'
    }

    It 'leaves elevation off unless the script asks for it: <Text>' -ForEach @(
        @{ Text = "'x'"; Expected = $false }
        @{ Text = "# scripthub: elevate=false`n'x'"; Expected = $false }
        @{ Text = "# scripthub: elevate=true`n'x'"; Expected = $true }
        @{ Text = "# scripthub: tags=admin`n'x'"; Expected = $true }
        @{ Text = "# scripthub: tags=admin; elevate=false`n'x'"; Expected = $false }
    ) {
        (Get-Info -Text $Text).Elevate | Should -Be $Expected
    }

    It 'keeps elevation on when #Requires -RunAsAdministrator says so, whatever the header says' {
        (Get-Info -Text "#Requires -RunAsAdministrator`n# scripthub: elevate=false`n'x'").Elevate | Should -BeTrue
    }

    It 'lets the header shell override #Requires' {
        (Get-Info -Text "#Requires -Version 7.0`n# scripthub: shell=powershell`n'x'").PreferredShell | Should -Be 'powershell'
    }

    It 'accepts the spec example "requires=pwsh7"' {
        (Get-Info -Text "# scripthub: requires=pwsh7; elevate=false`n'x'").PreferredShell | Should -Be 'pwsh'
    }

    It 'ignores unknown keys and invalid values' {
        $info = Get-Info -Text "# scripthub: colour=blue; shell=bash; elevate=maybe; junk`n'x'"
        $info.PreferredShell | Should -BeNullOrEmpty
        $info.HeaderElevate | Should -BeNullOrEmpty
        $info.Elevate | Should -BeFalse
    }

    It 'adds Read-only and Reboot (from .NOTES)' {
        $info = Get-Info -Text "<#`n.SYNOPSIS`n    x`n.NOTES`n    Reboot required afterwards.`n#>`n# scripthub: tags=readonly`n'x'"
        $info.Badges.Name | Should -Contain 'Read-only'
        $info.Badges.Name | Should -Contain 'Reboot'
    }
}

Describe 'Get-ScriptHubScriptInfo: parameters' {
    It 'maps <Name> to the <Kind> control' -ForEach @(
        @{ Name = 'Name'; Kind = 'string' }
        @{ Name = 'Color'; Kind = 'choice' }
        @{ Name = 'Count'; Kind = 'int' }
        @{ Name = 'Small'; Kind = 'int' }
        @{ Name = 'Ratio'; Kind = 'double' }
        @{ Name = 'Loud'; Kind = 'switch' }
        @{ Name = 'Confirm'; Kind = 'bool' }
        @{ Name = 'Items'; Kind = 'stringArray' }
        @{ Name = 'When'; Kind = 'datetime' }
        @{ Name = 'Day'; Kind = 'choice' }
        @{ Name = 'Level'; Kind = 'choice' }
        @{ Name = 'Untyped'; Kind = 'string' }
        @{ Name = 'Secret'; Kind = 'secure' }
        @{ Name = 'Credential'; Kind = 'secure' }
        @{ Name = 'Table'; Kind = 'unsupported' }
    ) {
        (Get-Param -Text $script:AllKinds -Name $Name).Kind | Should -Be $Kind
    }

    It 'lists ValidateSet and enum choices' {
        (Get-Param -Text $script:AllKinds -Name 'Color').Choices | Should -Be @('Red', 'Green')
        (Get-Param -Text $script:AllKinds -Name 'Day').Choices | Should -Contain 'Monday'
        (Get-Param -Text $script:AllKinds -Name 'Level').Choices | Should -Be @('1', '2', '3')
    }

    It 'keeps default values' {
        $count = Get-Param -Text $script:AllKinds -Name 'Count'
        $count.DefaultText | Should -Be '3'
        $count.DefaultValue | Should -Be 3
        (Get-Param -Text $script:AllKinds -Name 'Confirm').DefaultValue | Should -BeTrue
    }

    It 'reads parameter sets and the default set' {
        $info = Get-Info -Text $script:AllKinds
        $info.ParameterSets | Should -Be @('Simple', 'Detailed')
        $info.DefaultParameterSet | Should -Be 'Simple'
    }

    It 'knows which parameters apply to a set, and which are mandatory there' {
        $info = Get-Info -Text $script:AllKinds
        $simple = InModuleScope ScriptHub -Parameters @{ Info = $info } { param($Info) @(Get-ScriptHubParameterForSet -Parameters $Info.Parameters -ParameterSet 'Simple') }
        $detailed = InModuleScope ScriptHub -Parameters @{ Info = $info } { param($Info) @(Get-ScriptHubParameterForSet -Parameters $Info.Parameters -ParameterSet 'Detailed') }
        $simple.Parameter.Name | Should -Not -Contain 'Detail'
        ($detailed | Where-Object { $_.Parameter.Name -eq 'Detail' }).Mandatory | Should -BeTrue
        ($detailed | Where-Object { $_.Parameter.Name -eq 'Name' }).Mandatory | Should -BeTrue
        ($simple | Where-Object { $_.Parameter.Name -eq 'NotMandatory' }).Mandatory | Should -BeFalse
    }
}

Describe 'Get-ScriptHubRunDefault' {
    BeforeAll {
        function Get-Default {
            param([string]$Text, $Environment, [string]$Remembered)
            $info = Get-Info -Text $Text
            InModuleScope ScriptHub -Parameters @{ Info = $info; Environment = $Environment; Remembered = $Remembered } {
                param($Info, $Environment, $Remembered)
                Get-ScriptHubRunDefault -Metadata $Info -Environment $Environment -RememberedShell $Remembered
            }
        }
    }

    It 'prefers PowerShell 7 when it is installed' {
        (Get-Default -Text "'x'" -Environment (New-FakeEnvironment)).Shell | Should -Be 'pwsh'
    }

    It 'uses Windows PowerShell when pwsh is missing, and disables the PS7 option' {
        $default = Get-Default -Text "'x'" -Environment (New-FakeEnvironment -PwshPath '')
        $default.Shell | Should -Be 'powershell'
        $default.PwshAvailable | Should -BeFalse
        $default.Note | Should -Be ''
    }

    It 'honors the remembered choice' {
        (Get-Default -Text "'x'" -Environment (New-FakeEnvironment) -Remembered 'powershell').Shell | Should -Be 'powershell'
    }

    It 'lets the script preference win over the remembered choice' {
        (Get-Default -Text "#Requires -PSEdition Desktop`n'x'" -Environment (New-FakeEnvironment) -Remembered 'pwsh').Shell | Should -Be 'powershell'
        (Get-Default -Text "#Requires -Version 7.0`n'x'" -Environment (New-FakeEnvironment) -Remembered 'powershell').Shell | Should -Be 'pwsh'
    }

    It 'explains when a PS7 script has no pwsh to run in' {
        $default = Get-Default -Text "#Requires -Version 7.0`n'x'" -Environment (New-FakeEnvironment -PwshPath '')
        $default.Shell | Should -Be 'powershell'
        $default.Note | Should -Match 'PowerShell 7'
    }

    It 'blocks Run when a script requires PowerShell 7 and it is missing or too old' {
        $missing = Get-Default -Text "#Requires -Version 7.0`n'x'" -Environment (New-FakeEnvironment -PwshPath '')
        $missing.ShellBlock | Should -Match 'requires PowerShell 7, which is not installed.*winget install'
        $missing.NeedsPwsh | Should -BeTrue

        $core = Get-Default -Text "#Requires -PSEdition Core`n'x'" -Environment (New-FakeEnvironment -PwshPath '')
        $core.ShellBlock | Should -Match 'not installed'

        $old = Get-Default -Text "#Requires -Version 7.4`n'x'" -Environment (New-FakeEnvironment -PwshVersion '7.2.1')
        $old.ShellBlock | Should -Match 'requires PowerShell 7.4, but 7.2.1 is installed'

        # 7.6 and 7.6.0 are the same version.
        (Get-Default -Text "#Requires -Version 7.6.0`n'x'" -Environment (New-FakeEnvironment -PwshVersion '7.6')).ShellBlock | Should -Be ''
        # Unknown version (Store alias): not blocked.
        (Get-Default -Text "#Requires -Version 7.4`n'x'" -Environment (New-FakeEnvironment)).ShellBlock | Should -Be ''
        # A 'scripthub: shell=pwsh' preference is not a requirement.
        $preference = Get-Default -Text "# scripthub: shell=pwsh`n'x'" -Environment (New-FakeEnvironment -PwshPath '')
        $preference.ShellBlock | Should -Be ''
        $preference.Note | Should -Match 'winget'
    }

    It 'marks Desktop-only scripts' {
        $desktop = Get-Default -Text "#Requires -PSEdition Desktop`n'x'" -Environment (New-FakeEnvironment)
        $desktop.NeedsDesktop | Should -BeTrue
        $desktop.NeedsPwsh | Should -BeFalse
        $desktop.Shell | Should -Be 'powershell'
        (Get-Default -Text "'x'" -Environment (New-FakeEnvironment)).NeedsDesktop | Should -BeFalse
    }

    It 'labels the PowerShell 7 option with its version, or as not installed' {
        InModuleScope ScriptHub {
            Get-ScriptHubPwshLabel -Environment ([pscustomobject]@{ PwshPath = 'C:\p\pwsh.exe'; PwshVersion = [version]'7.6.10' }) | Should -Be 'PowerShell 7.6'
            Get-ScriptHubPwshLabel -Environment ([pscustomobject]@{ PwshPath = 'C:\p\pwsh.exe'; PwshVersion = $null }) | Should -Be 'PowerShell 7'
            Get-ScriptHubPwshLabel -Environment ([pscustomobject]@{ PwshPath = $null; PwshVersion = $null }) | Should -Be 'PowerShell 7 (not installed)'
            Get-ScriptHubPwshTooltip -Environment ([pscustomobject]@{ PwshPath = $null; PwshVersion = $null }) | Should -Match 'winget install --id Microsoft.PowerShell'
        }
    }

    It 'finds pwsh.exe and reads its version' {
        $expected = Get-Command pwsh.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $expected) { Set-ItResult -Skipped -Because 'PowerShell 7 is not installed'; return }
        $found = InModuleScope ScriptHub { Find-ScriptHubPwsh }
        $found.Path | Should -Not -BeNullOrEmpty
        [System.IO.File]::Exists($found.Path) | Should -BeTrue
        if ($found.Version) { $found.Version.Major | Should -BeGreaterOrEqual 7 }
        (InModuleScope ScriptHub { Get-ScriptHubEnvironment }).PwshPath | Should -Be $found.Path
    }

    It 'follows the script for elevation' {
        (Get-Default -Text "'x'" -Environment (New-FakeEnvironment)).Elevate | Should -BeFalse
        (Get-Default -Text "#Requires -RunAsAdministrator`n'x'" -Environment (New-FakeEnvironment)).Elevate | Should -BeTrue
    }

    It 'locks elevation on when ScriptHub is already elevated (or SYSTEM)' {
        $default = Get-Default -Text "# scripthub: elevate=false`n'x'" -Environment (New-FakeEnvironment -IsElevated $true -IsSystem $true)
        $default.Elevate | Should -BeTrue
        $default.ElevationLocked | Should -BeTrue
    }
}

Describe 'Get-ScriptHubRunParameter' {
    It 'blocks Run until mandatory values are filled' {
        $result = Get-RunParameter -Text $script:AllKinds -Values @{} -Set 'Simple'
        $result.IsValid | Should -BeFalse
        $result.Missing | Should -Be @('Name')
    }

    It 'passes strings exactly as typed (quotes, spaces, $, unicode)' {
        $evil = "  O'Brien `"x`" `$env:USERNAME `$(Get-Date) ; & | " + [char]0xE9 + [char]0x2713 + '  '
        $result = Get-RunParameter -Text $script:AllKinds -Values @{ Name = $evil } -Set 'Simple'
        $result.IsValid | Should -BeTrue
        $result.Parameters['Name'] | Should -BeExactly $evil
    }

    It 'does not pass empty optional values, unticked switches or unchanged bools' {
        $result = Get-RunParameter -Text $script:AllKinds -Values @{ Name = 'a'; Count = ''; Loud = $false; Confirm = $true; Items = "`r`n" } -Set 'Simple'
        @($result.Parameters.Keys) | Should -Be @('Name')
    }

    It 'passes a bool that differs from its default' {
        $result = Get-RunParameter -Text $script:AllKinds -Values @{ Name = 'a'; Confirm = $false } -Set 'Simple'
        $result.Parameters.Contains('Confirm') | Should -BeTrue
        $result.Parameters['Confirm'] | Should -BeFalse
    }

    It 'converts numbers, dates, arrays and choices to typed values' {
        $result = Get-RunParameter -Text $script:AllKinds -Set 'Simple' -Values @{
            Name = 'a'; Count = ' 42 '; Ratio = '1.5'; Loud = $true; Items = "one`r`n two `n`n2026-12-24"; When = '2026-12-24 14:30'; Color = 'Red'; Day = 'Friday'
        }
        $result.IsValid | Should -BeTrue
        $result.Parameters['Count'] | Should -BeOfType [int]
        $result.Parameters['Count'] | Should -Be 42
        $result.Parameters['Ratio'] | Should -Be 1.5
        $result.Parameters['Loud'] | Should -BeTrue
        $result.Parameters['Items'] | Should -Be @('one', ' two', '2026-12-24')
        $result.Parameters['When'] | Should -BeOfType [datetime]
        $result.Parameters['When'].Hour | Should -Be 14
        $result.Parameters['Color'] | Should -Be 'Red'
        $result.Display | Should -Contain 'Count = 42'
    }

    It 'rejects <Value> for <Name>' -ForEach @(
        @{ Name = 'Count'; Value = '12x' }
        @{ Name = 'Count'; Value = '1.5' }
        @{ Name = 'Small'; Value = '300' }
        @{ Name = 'Ratio'; Value = 'abc' }
        @{ Name = 'When'; Value = 'not a date' }
    ) {
        $result = Get-RunParameter -Text $script:AllKinds -Values @{ Name = 'a'; $Name = $Value } -Set 'Simple'
        $result.IsValid | Should -BeFalse
        $result.Errors.Contains($Name) | Should -BeTrue
    }

    It 'leaves SecureString and credentials to the run window (prompted only when mandatory)' {
        $result = Get-RunParameter -Text $script:AllKinds -Values @{ Name = 'a' } -Set 'Simple'
        $result.Prompted | Should -Not -Contain 'Secret'
        $result.Prompted | Should -Not -Contain 'Credential'
        (Get-RunParameter -Text "param([Parameter(Mandatory)][pscredential]`$Cred)" -Values @{}).Prompted | Should -Be @('Cred')
        $result.Parameters.Contains('Secret') | Should -BeFalse
    }

    It 'only passes parameters of the chosen set' {
        $result = Get-RunParameter -Text $script:AllKinds -Values @{ Name = 'a'; Detail = 'd' } -Set 'Simple'
        $result.Parameters.Contains('Detail') | Should -BeFalse
        $detailed = Get-RunParameter -Text $script:AllKinds -Values @{ Name = 'a' } -Set 'Detailed'
        $detailed.Missing | Should -Be @('Detail')
    }
}

Describe 'Build-ScriptHubRunPlan' {
    BeforeAll {
        $script:RunRoot = Join-Path $TestDrive 'runs'
        $script:Target = Join-Path $TestDrive 'target.ps1'
        Set-Content -LiteralPath $script:Target -Value "'x'" -Encoding ASCII
        function Get-Plan {
            param([bool]$Elevate = $true, $Environment = (New-FakeEnvironment), [string]$Shell = 'pwsh', [bool]$NoExit = $true)
            InModuleScope ScriptHub -Parameters @{ Target = $script:Target; Root = $script:RunRoot; Elevate = $Elevate; Environment = $Environment; Shell = $Shell; NoExit = $NoExit; Repo = $TestDrive } {
                param($Target, $Root, $Elevate, $Environment, $Shell, $NoExit, $Repo)
                Build-ScriptHubRunPlan -ScriptPath $Target -RelativePath 'target.ps1' -RepoRoot $Repo -Shell $Shell -Elevate $Elevate `
                    -Parameters @{ A = 1 } -Environment $Environment -RunRoot $Root -NoExit $NoExit
            }
        }
    }

    It 'builds one quoted argument string that runs the wrapper' {
        $plan = Get-Plan
        $plan.Arguments | Should -Be ('-NoLogo -NoProfile -ExecutionPolicy Bypass -NoExit -File "{0}"' -f $plan.WrapperPath)
        $plan.ShellPath | Should -Be 'C:\Program Files\PowerShell\7\pwsh.exe'
        Test-Path -LiteralPath $plan.WrapperPath | Should -BeTrue
        Test-Path -LiteralPath $plan.DataPath | Should -BeTrue
    }

    It 'uses Windows PowerShell from System32' {
        (Get-Plan -Shell 'powershell').ShellPath | Should -Match 'System32\\WindowsPowerShell\\v1\.0\\powershell\.exe$'
    }

    It 'asks for elevation only when needed' {
        (Get-Plan -Elevate $true).Verb | Should -Be 'runas'
        (Get-Plan -Elevate $false).Verb | Should -Be ''
        $elevated = Get-Plan -Elevate $true -Environment (New-FakeEnvironment -IsElevated $true -IsSystem $true)
        $elevated.Verb | Should -Be ''
        $elevated.Elevated | Should -BeTrue
    }

    It 'writes a constant, pure-ASCII wrapper (no values in it)' {
        $plan = Get-Plan
        $bytes = [System.IO.File]::ReadAllBytes($plan.WrapperPath)
        @($bytes | Select-Object -Skip 3 | Where-Object { $_ -gt 127 }).Count | Should -Be 0
        [System.IO.File]::ReadAllText($plan.WrapperPath) | Should -Not -Match 'target\.ps1'
    }

    It 'throws when PowerShell 7 is chosen but missing' {
        { Get-Plan -Environment (New-FakeEnvironment -PwshPath '') } | Should -Throw '*pwsh*'
    }

    It 'runs an edited copy from the run folder, starting in the script''s own folder' {
        $text = "'edited'`r`n# caf" + [char]0xE9 + "`r`n"
        $plan = InModuleScope ScriptHub -Parameters @{ Target = $script:Target; Root = $script:RunRoot; Environment = (New-FakeEnvironment); Text = $text } {
            param($Target, $Root, $Environment, $Text)
            Build-ScriptHubRunPlan -ScriptPath $Target -RelativePath 'target.ps1' -RepoRoot (Split-Path $Target) -Shell 'pwsh' -Elevate $false `
                -Environment $Environment -RunRoot $Root -ScriptText $Text
        }
        $plan.ScriptPath | Should -Be (Join-Path $plan.RunDirectory 'target.ps1')
        $data = [System.Management.Automation.PSSerializer]::Deserialize([System.IO.File]::ReadAllText($plan.DataPath))
        $data.ScriptPath | Should -Be $plan.ScriptPath
        $data.WorkingDirectory | Should -Be (Split-Path $script:Target)
        [System.IO.File]::ReadAllText($plan.ScriptPath) | Should -BeExactly $text
        [System.IO.File]::ReadAllText($script:Target).Trim() | Should -BeExactly "'x'"   # the original is untouched
        $hash = InModuleScope ScriptHub -Parameters @{ Text = $text } { param($Text) Get-ScriptHubTextHash -Text $Text }
        $hash | Should -Be (Get-FileHash -LiteralPath $plan.ScriptPath -Algorithm SHA256).Hash
    }

    It 'runs the file itself without -ScriptText' {
        (Get-Plan).ScriptPath | Should -Be $script:Target
    }

    It 'runs the file itself when -ScriptText is $null (what the Run button passes for an unedited script)' {
        $plan = InModuleScope ScriptHub -Parameters @{ Target = $script:Target; Root = $script:RunRoot; Environment = (New-FakeEnvironment) } {
            param($Target, $Root, $Environment)
            Build-ScriptHubRunPlan -ScriptPath $Target -RelativePath 'target.ps1' -RepoRoot (Split-Path $Target) -Shell 'pwsh' -Elevate $false `
                -Environment $Environment -RunRoot $Root -ScriptText $null
        }
        $plan.ScriptPath | Should -Be $script:Target
        Join-Path $plan.RunDirectory 'target.ps1' | Should -Not -Exist
    }

    It 'cleans up old run folders only (GUID names, older than a day)' {
        $old = Join-Path $script:RunRoot ([guid]::NewGuid().ToString())
        $keep = Join-Path $script:RunRoot 'not-a-guid'
        $null = New-Item -ItemType Directory -Path $old, $keep -Force
        [System.IO.Directory]::SetCreationTimeUtc($old, [datetime]::UtcNow.AddDays(-3))
        [System.IO.Directory]::SetCreationTimeUtc($keep, [datetime]::UtcNow.AddDays(-3))
        $null = Get-Plan
        Test-Path -LiteralPath $old | Should -BeFalse
        Test-Path -LiteralPath $keep | Should -BeTrue
    }
}

Describe 'Wrapper end to end in <Shell>' -ForEach @(
    @{ Shell = 'powershell' }
    @{ Shell = 'pwsh' }
) {
    BeforeAll {
        $script:Environment = InModuleScope ScriptHub { Get-ScriptHubEnvironment }
        $script:Skip = ($Shell -eq 'pwsh' -and -not $script:Environment.PwshPath)
        $folder = Join-Path $TestDrive ('Repo ' + [char]0xE9 + ' ' + $Shell)
        $null = New-Item -ItemType Directory -Path $folder -Force
        $script:Folder = $folder
        $script:Target = Join-Path $folder ('Caf' + [char]0xE9 + ' $(x) script.ps1')
        $scriptText = @'
param([string]$Name, [int]$Count, [switch]$Loud, [bool]$Confirm = $true, [string[]]$Items, [datetime]$When)
$out = [ordered]@{ Bound = $PSBoundParameters; Repo = $env:SCRIPTHUB_REPO_ROOT; Cwd = (Get-Location).Path; NameType = $Name.GetType().FullName }
[System.IO.File]::WriteAllText((Join-Path $PSScriptRoot 'received.clixml'), [System.Management.Automation.PSSerializer]::Serialize($out, 5))
# Comment with non-ASCII: CAFE_MARK
'@
        $scriptText = $scriptText.Replace('CAFE_MARK', ('caf' + [char]0xE9 + ' ' + [char]0x65E5 + [char]0x672C))
        [System.IO.File]::WriteAllText($script:Target, $scriptText, (New-Object System.Text.UTF8Encoding -ArgumentList $true))
        $script:Evil = "O'Brien `"quoted`" `$env:USERNAME `$(Get-Date) & | ; `` spaces  " + [char]0xE9 + [char]0x2713
    }

    It 'delivers every value exactly, with the right types, working folder and repo root' {
        if ($script:Skip) { Set-ItResult -Skipped -Because 'pwsh is not installed'; return }
        $values = [ordered]@{
            Name = $script:Evil; Count = 42; Loud = $true; Confirm = $false
            Items = [string[]]@('a b', '$x', '2026-12-24'); When = [datetime]'2026-12-24T14:30:00'
        }
        $plan = InModuleScope ScriptHub -Parameters @{ Target = $script:Target; Folder = $script:Folder; Shell = $Shell; Values = $values; Environment = $script:Environment; Root = (Join-Path $TestDrive "runs-$Shell") } {
            param($Target, $Folder, $Shell, $Values, $Environment, $Root)
            Build-ScriptHubRunPlan -ScriptPath $Target -RelativePath 'x.ps1' -RepoRoot $Folder -Shell $Shell -Elevate $false `
                -Parameters $Values -Environment $Environment -RunRoot $Root -NoExit $false
        }

        $startInfo = New-Object System.Diagnostics.ProcessStartInfo -ArgumentList $plan.ShellPath, $plan.Arguments
        $startInfo.UseShellExecute = $false
        $startInfo.CreateNoWindow = $true
        $startInfo.RedirectStandardError = $true
        $startInfo.RedirectStandardOutput = $true
        $process = [System.Diagnostics.Process]::Start($startInfo)
        $stderr = $process.StandardError.ReadToEnd()
        $null = $process.StandardOutput.ReadToEnd()
        $process.WaitForExit(60000) | Should -BeTrue
        $stderr.Trim() | Should -Be ''

        $received = [System.Management.Automation.PSSerializer]::Deserialize([System.IO.File]::ReadAllText((Join-Path $script:Folder 'received.clixml')))
        $received.Bound.Name | Should -BeExactly $script:Evil
        $received.NameType | Should -Be 'System.String'
        $received.Bound.Count | Should -Be 42
        $received.Bound.Loud | Should -BeTrue
        $received.Bound.Confirm | Should -BeFalse
        @($received.Bound.Items) | Should -Be @('a b', '$x', '2026-12-24')
        $received.Bound.When | Should -Be ([datetime]'2026-12-24T14:30:00')
        $received.Repo | Should -Be $script:Folder
        $received.Cwd | Should -Be $script:Folder
    }
}

Describe 'Invoke-ScriptHubRun' {
    It 'reports a failure to start without throwing' {
        $plan = [pscustomobject]@{ ShellPath = (Join-Path $TestDrive 'missing.exe'); Arguments = ''; Verb = ''; RunDirectory = $TestDrive }
        $outcome = InModuleScope ScriptHub -Parameters @{ Plan = $plan } { param($Plan) Invoke-ScriptHubRun -Plan $Plan }
        $outcome.Started | Should -BeFalse
        $outcome.Cancelled | Should -BeFalse
        $outcome.Error | Should -Not -BeNullOrEmpty
    }
}

Describe 'Run history' {
    It 'appends JSON lines with parameter names only, newest first on read' {
        $directory = Join-Path $TestDrive 'history'
        $null = New-Item -ItemType Directory -Path $directory -Force
        $result = InModuleScope ScriptHub -Parameters @{ Directory = $directory } {
            param($Directory)
            foreach ($n in 1, 2) {
                $entry = New-ScriptHubRunHistoryEntry -Source 'C:\repo' -RelativePath "Install/$n.ps1" -Ref $null -Sha256 'ABC' `
                    -ParameterNames @('Name', 'Secret') -Elevated $true -Shell 'pwsh' -User 'TEST\user'
                $null = Write-ScriptHubRunHistory -Entry $entry -Directory $Directory
            }
            @(Read-ScriptHubRunHistory -Directory $Directory)
        }
        $result.Count | Should -Be 2
        $result[0].script | Should -Be 'Install/2.ps1'
        $result[0].parameters | Should -Be @('Name', 'Secret')
        $result[0].elevated | Should -BeTrue
        $lines = [System.IO.File]::ReadAllLines((Join-Path $directory 'history.jsonl'))
        $lines.Count | Should -Be 2
        $lines[0] | Should -Match '^\{"timestamp":'
    }

    It 'keeps only the last 500 runs once the file grows' {
        $directory = Join-Path $TestDrive 'history-trim'
        $null = New-Item -ItemType Directory -Path $directory -Force
        $padding = 'x' * 600
        $lines = foreach ($n in 1..600) { '{"n":' + $n + ',"pad":"' + $padding + '"}' }
        [System.IO.File]::WriteAllText((Join-Path $directory 'history.jsonl'), (($lines -join "`n") + "`n"))
        InModuleScope ScriptHub -Parameters @{ Directory = $directory } {
            param($Directory)
            $null = Write-ScriptHubRunHistory -Entry ([ordered]@{ n = 601 }) -Directory $Directory
        }
        $kept = @([System.IO.File]::ReadAllLines((Join-Path $directory 'history.jsonl')) | Where-Object { $_ })
        $kept.Count | Should -Be 500
        $kept[-1] | Should -Be '{"n":601}'
    }
}

Describe 'Help text and the scripthub header' {
    It 'keeps a header line right after the help block out of the synopsis' {
        $info = Get-Info -Text "<#`n.SYNOPSIS`n    Shows things.`n#>`n# scripthub: tags=readonly`nGet-Date"
        $info.Synopsis | Should -Be 'Shows things.'
        $info.Tags | Should -Contain 'readonly'
    }
}
