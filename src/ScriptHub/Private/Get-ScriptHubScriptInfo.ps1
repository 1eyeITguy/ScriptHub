# Script metadata: help, #Requires, the scripthub: header, param() block and badges. WPF-free.
# Sources, later overriding earlier: #Requires, comment-based help, a "# scripthub:" header line.
# (scripthub.json per-file overrides arrive with the GitHub source in phase 4.)

$script:HeaderRegex = New-Object System.Text.RegularExpressions.Regex -ArgumentList '(?im)^[ \t]*#[ \t]*scripthub:[ \t]*(?<body>[^\r\n]*)(?=\r?$)'   # \r?: in .NET, $ never matches before \r (CRLF files)
$script:AllParameterSets = '__AllParameterSets'

function Get-ScriptHubScriptInfo {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text,
        [string]$Path = ''
    )

    $tokens = $null
    $errors = $null
    $ast = $null
    try {
        $ast = [System.Management.Automation.Language.Parser]::ParseInput($Text, $Path, [ref]$tokens, [ref]$errors)
    }
    catch {
        Write-Verbose "Could not parse ${Path}: $($_.Exception.Message)"
    }

    $meta = [pscustomobject]@{
        Synopsis            = ''
        Description         = ''
        Notes               = ''
        RequiresAdmin       = $false
        RequiredVersion     = $null
        RequiredEditions    = [string[]]@()
        Tags                = [string[]]@()
        HeaderElevate       = $null      # $true / $false from "# scripthub: elevate=..."
        PreferredShell      = $null      # 'pwsh' / 'powershell' / $null
        Elevate             = $false     # default for the "Run elevated" checkbox
        Parameters          = [object[]]@()
        ParameterSets       = [string[]]@()
        DefaultParameterSet = $null
        Badges              = [object[]]@()
        ParseErrorCount     = @($errors | Where-Object { $null -ne $_ }).Count
    }
    if ($null -eq $ast) { return $meta }

    # #Requires
    $requirements = $ast.ScriptRequirements
    if ($requirements) {
        $meta.RequiresAdmin = [bool]$requirements.IsElevationRequired
        $meta.RequiredVersion = $requirements.RequiredPSVersion
        $meta.RequiredEditions = [string[]]@($requirements.RequiredPSEditions)
    }

    # Comment-based help
    $help = $null
    try { $help = $ast.GetHelpContent() } catch { Write-Verbose 'No comment-based help.' }
    $parameterHelp = @{}
    if ($help) {
        # The help parser merges a "# scripthub:" line that directly follows the help block into the last section.
        $headerLine = '(?im)^[ \t]*scripthub:[^\r\n]*(\r?\n)?'
        if ($help.Synopsis) { $meta.Synopsis = ($help.Synopsis -replace $headerLine, '').Trim() }
        if ($help.Description) { $meta.Description = ($help.Description -replace $headerLine, '').Trim() }
        if ($help.Notes) { $meta.Notes = ($help.Notes -replace $headerLine, '').Trim() }
        if ($help.Parameters) {
            foreach ($key in $help.Parameters.Keys) { $parameterHelp[[string]$key] = ([string]$help.Parameters[$key]).Trim() }
        }
    }

    # "# scripthub: tags=reboot,admin; shell=pwsh; elevate=false" (unknown keys/values are ignored)
    $tags = New-Object System.Collections.Generic.List[string]
    foreach ($match in $script:HeaderRegex.Matches($Text)) {
        foreach ($pair in $match.Groups['body'].Value.Split(';')) {
            $parts = $pair.Split('=', 2)
            if ($parts.Length -ne 2) { continue }
            $key = $parts[0].Trim().ToLowerInvariant()
            $value = $parts[1].Trim()
            switch ($key) {
                'tags' {
                    foreach ($tag in $value.Split(',')) {
                        $t = $tag.Trim().ToLowerInvariant()
                        if ($t -and -not $tags.Contains($t)) { $tags.Add($t) }
                    }
                }
                'elevate' {
                    if ($value -match '^(?i)(true|yes|1)$') { $meta.HeaderElevate = $true }
                    elseif ($value -match '^(?i)(false|no|0)$') { $meta.HeaderElevate = $false }
                }
                { $_ -eq 'shell' -or $_ -eq 'requires' } {
                    if ($value -match '^(?i)(pwsh|pwsh7|ps7|7)$') { $meta.PreferredShell = 'pwsh' }
                    elseif ($value -match '^(?i)(powershell|windowspowershell|ps5|5\.1)$') { $meta.PreferredShell = 'powershell' }
                }
            }
        }
    }
    $meta.Tags = $tags.ToArray()

    # Shell preference from #Requires (the header, read above, wins).
    if (-not $meta.PreferredShell) {
        if ($meta.RequiredEditions -contains 'Desktop' -and $meta.RequiredEditions -notcontains 'Core') { $meta.PreferredShell = 'powershell' }
        elseif ($meta.RequiredVersion -and $meta.RequiredVersion.Major -ge 6) { $meta.PreferredShell = 'pwsh' }
        elseif ($meta.RequiredEditions -contains 'Core' -and $meta.RequiredEditions -notcontains 'Desktop') { $meta.PreferredShell = 'pwsh' }
    }

    # Elevation default: off, unless the script asks for it. #Requires always wins; elevate=false beats tags=admin.
    $meta.Elevate = ($meta.RequiresAdmin -or $meta.HeaderElevate -eq $true -or
        ($null -eq $meta.HeaderElevate -and $tags.Contains('admin')))

    # Parameters
    if ($ast.ParamBlock) {
        $sets = New-Object System.Collections.Generic.List[string]
        $parameters = New-Object System.Collections.Generic.List[object]
        foreach ($parameterAst in $ast.ParamBlock.Parameters) {
            $parameter = ConvertTo-ScriptHubParameterInfo -ParameterAst $parameterAst -HelpTable $parameterHelp
            foreach ($entry in $parameter.SetInfo) {
                if ($entry.Set -ne $script:AllParameterSets -and -not $sets.Contains($entry.Set)) { $sets.Add($entry.Set) }
            }
            $parameters.Add($parameter)
        }
        $meta.Parameters = $parameters.ToArray()
        $meta.ParameterSets = $sets.ToArray()

        foreach ($attribute in $ast.ParamBlock.Attributes) {
            if ($attribute.TypeName.Name -notmatch '^(System\.Management\.Automation\.)?CmdletBinding(Attribute)?$') { continue }
            foreach ($named in $attribute.NamedArguments) {
                if ($named.ArgumentName -eq 'DefaultParameterSetName') { $meta.DefaultParameterSet = Get-ScriptHubAstConstant -Ast $named.Argument }
            }
        }
        # A declared default set is a real set even when no parameter names it (all-sets parameters only).
        if ($meta.DefaultParameterSet -and $meta.ParameterSets.Count -gt 0 -and $meta.ParameterSets -notcontains $meta.DefaultParameterSet) {
            $meta.ParameterSets = [string[]](@($meta.DefaultParameterSet) + $meta.ParameterSets)
        }
        if ($meta.ParameterSets.Count -gt 0 -and -not $meta.DefaultParameterSet) {
            $meta.DefaultParameterSet = $meta.ParameterSets[0]
        }
    }

    $meta.Badges = @(Get-ScriptHubBadge -Metadata $meta)
    return $meta
}

function Get-ScriptHubAstConstant {
    # Value of a constant expression AST ($true, 'text', 5), or $null when it isn't constant.
    [CmdletBinding()]
    param($Ast)

    if ($null -eq $Ast) { return $null }
    try { return $Ast.SafeGetValue() } catch { return $null }
}

function ConvertTo-ScriptHubParameterInfo {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)][System.Management.Automation.Language.ParameterAst]$ParameterAst,
        [Parameter(Mandatory = $true)][hashtable]$HelpTable
    )

    $name = $ParameterAst.Name.VariablePath.UserPath
    $staticType = $ParameterAst.StaticType
    $typeName = ''
    $setInfo = New-Object System.Collections.Generic.List[object]
    $validateSet = $null
    $helpMessage = ''

    foreach ($attribute in $ParameterAst.Attributes) {
        if ($attribute -is [System.Management.Automation.Language.TypeConstraintAst]) {
            $typeName = $attribute.TypeName.FullName
            continue
        }
        $attributeName = $attribute.TypeName.Name
        if ($attributeName -match '^(System\.Management\.Automation\.)?Parameter(Attribute)?$') {
            $mandatory = $false
            $set = $script:AllParameterSets
            foreach ($named in $attribute.NamedArguments) {
                switch ($named.ArgumentName) {
                    'Mandatory' {
                        if ($named.ExpressionOmitted) { $mandatory = $true }
                        else { $mandatory = [bool](Get-ScriptHubAstConstant -Ast $named.Argument) }
                    }
                    'ParameterSetName' {
                        $value = Get-ScriptHubAstConstant -Ast $named.Argument
                        if ($value) { $set = [string]$value }
                    }
                    'HelpMessage' { $helpMessage = [string](Get-ScriptHubAstConstant -Ast $named.Argument) }
                }
            }
            $setInfo.Add([pscustomobject]@{ Set = $set; Mandatory = $mandatory })
        }
        elseif ($attributeName -match '^(System\.Management\.Automation\.)?ValidateSet(Attribute)?$') {
            $values = New-Object System.Collections.Generic.List[string]
            foreach ($argument in $attribute.PositionalArguments) {
                $value = Get-ScriptHubAstConstant -Ast $argument
                if ($null -ne $value) { foreach ($v in @($value)) { $values.Add([string]$v) } }
            }
            $validateSet = $values.ToArray()
        }
    }
    if ($setInfo.Count -eq 0) { $setInfo.Add([pscustomobject]@{ Set = $script:AllParameterSets; Mandatory = $false }) }

    # Which form control the parameter gets
    $kind = 'unsupported'
    $choices = [string[]]@()
    $type = $staticType
    if ($type -eq [System.Management.Automation.SwitchParameter]) { $kind = 'switch' }
    elseif ($type -eq [bool]) { $kind = 'bool' }
    elseif ($type -eq [string]) { $kind = 'string' }
    elseif (@([int], [long], [int16], [byte], [uint16], [uint32], [uint64], [sbyte]) -contains $type) { $kind = 'int' }
    elseif (@([double], [single], [decimal]) -contains $type) { $kind = 'double' }
    elseif ($type -eq [string[]]) { $kind = 'stringArray' }
    elseif ($type -eq [datetime]) { $kind = 'datetime' }
    elseif ($type -eq [System.Security.SecureString] -or $type -eq [System.Management.Automation.PSCredential]) { $kind = 'secure' }
    elseif ($type.IsEnum) { $kind = 'choice'; $choices = [string[]][Enum]::GetNames($type) }
    elseif ($type -eq [object] -and ($typeName -eq '' -or $typeName -match '^(?i)(object|System\.Object|psobject)$')) { $kind = 'string' }   # untyped

    if ($validateSet -and $validateSet.Length -gt 0 -and @('string', 'int', 'double') -contains $kind) {
        $kind = 'choice'
        $choices = $validateSet
    }

    $defaultText = ''
    $defaultValue = $null
    if ($ParameterAst.DefaultValue) {
        $defaultText = $ParameterAst.DefaultValue.Extent.Text
        $defaultValue = Get-ScriptHubAstConstant -Ast $ParameterAst.DefaultValue
    }

    $help = ''
    if ($HelpTable.ContainsKey($name.ToUpperInvariant())) { $help = $HelpTable[$name.ToUpperInvariant()] }
    elseif ($HelpTable.ContainsKey($name)) { $help = $HelpTable[$name] }
    if (-not $help) { $help = $helpMessage }

    return [pscustomobject]@{
        Name         = $name
        Kind         = $kind
        TypeName     = $(if ($typeName) { $typeName } else { $staticType.Name })
        Type         = $staticType
        Choices      = $choices
        SetInfo      = $setInfo.ToArray()
        DefaultText  = $defaultText
        DefaultValue = $defaultValue
        Help         = $help
    }
}

function Get-ScriptHubParameterForSet {
    # Parameters that apply to a set, each with its Mandatory flag for that set.
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][object[]]$Parameters,
        [AllowNull()][AllowEmptyString()][string]$ParameterSet
    )

    foreach ($parameter in $Parameters) {
        $applies = $false
        $mandatory = $false
        foreach ($entry in $parameter.SetInfo) {
            if ($entry.Set -eq $script:AllParameterSets -or -not $ParameterSet -or $entry.Set -eq $ParameterSet) {
                $applies = $true
                if ($entry.Mandatory) { $mandatory = $true }
            }
        }
        if ($applies) {
            [pscustomobject]@{ Parameter = $parameter; Mandatory = $mandatory }
        }
    }
}

function Get-ScriptHubBadge {
    # Badges for the tree and the header.
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param([Parameter(Mandatory = $true)][pscustomobject]$Metadata)

    $badges = New-Object System.Collections.Generic.List[object]
    $tags = @($Metadata.Tags)

    if ($Metadata.RequiresAdmin -or $Metadata.HeaderElevate -eq $true -or $tags -contains 'admin') {
        $badges.Add([pscustomobject]@{ Name = 'Admin'; Kind = 'admin'; Glyph = [string][char]0xEA18; Tooltip = 'Needs administrator rights' })
    }
    if ($Metadata.PreferredShell -eq 'powershell') {
        $badges.Add([pscustomobject]@{ Name = 'PS 5.1 only'; Kind = 'shell'; Glyph = ''; Tooltip = 'Runs in Windows PowerShell 5.1' })
    }
    elseif ($Metadata.PreferredShell -eq 'pwsh') {
        $badges.Add([pscustomobject]@{ Name = 'PS 7+'; Kind = 'shell'; Glyph = ''; Tooltip = 'Needs PowerShell 7 or later' })
    }
    if ($tags -contains 'reboot' -or $Metadata.Notes -match '(?i)reboot\s+required') {
        $badges.Add([pscustomobject]@{ Name = 'Reboot'; Kind = 'reboot'; Glyph = [string][char]0xE777; Tooltip = 'May need a restart afterwards' })
    }
    if ($tags -contains 'readonly') {
        $badges.Add([pscustomobject]@{ Name = 'Read-only'; Kind = 'readonly'; Glyph = [string][char]0xE7B3; Tooltip = 'Only reports; changes nothing' })
    }
    foreach ($tag in $tags) {
        if (@('admin', 'reboot', 'readonly') -contains $tag) { continue }
        $badges.Add([pscustomobject]@{ Name = $tag; Kind = 'tag'; Glyph = ''; Tooltip = 'Tag: ' + $tag })
    }
    return $badges.ToArray()
}
