# Headless summary (SPEC 16.6): tree, parse + metadata for every .ps1, highlighters; no WPF. Used by CI and -Headless.

function Get-ScriptHubSummary {
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)][pscustomobject]$Tree
    )

    $files = @(Get-ScriptTreeNode -Tree $Tree -FilesOnly)
    $folders = @(Get-ScriptTreeNode -Tree $Tree -FoldersOnly)
    $parseErrors = New-Object System.Collections.Generic.List[object]
    $binaryFiles = New-Object System.Collections.Generic.List[string]
    $scriptCount = 0
    $highlightErrors = New-Object System.Collections.Generic.List[object]
    $highlightedCount = 0
    $spanCount = 0
    $badgeSummary = @{}
    $scriptsWithParameters = 0
    $metadataErrors = New-Object System.Collections.Generic.List[object]

    foreach ($file in $files) {
        $content = Get-ScriptHubFileText -Path $file.FullPath
        if ($content.IsBinary) {
            $binaryFiles.Add($file.RelativePath)
            continue
        }

        # Exercise the same highlighter (and Markdown parser) the viewer uses.
        if ($content.Size -le $script:HighlightLimitBytes) {
            $language = Get-ScriptHubLanguage -Name $file.Extension
            try {
                $spanCount += @(Get-ScriptHubSyntaxSpan -Text $content.Text -Language $language).Count
                if ($language -eq 'markdown') { $null = @(ConvertFrom-ScriptHubMarkdown -Text $content.Text) }
                $highlightedCount++
            }
            catch {
                $highlightErrors.Add([pscustomobject]@{ Path = $file.RelativePath; Message = $_.Exception.Message })
            }
        }

        if ($file.Extension -ne '.ps1') { continue }

        $scriptCount++
        $tokens = $null
        $errors = $null
        $null = [System.Management.Automation.Language.Parser]::ParseInput($content.Text, $file.FullPath, [ref]$tokens, [ref]$errors)
        foreach ($err in @($errors)) {
            if ($null -eq $err) { continue }
            $parseErrors.Add([pscustomobject]@{
                    Path    = $file.RelativePath
                    Line    = $err.Extent.StartLineNumber
                    Column  = $err.Extent.StartColumnNumber
                    Message = $err.Message
                })
        }

        # Metadata + badges (SPEC 16.1), the same parse the Run bar uses.
        try {
            $meta = Get-ScriptHubScriptInfo -Text $content.Text -Path $file.FullPath
            if (@($meta.Parameters).Count -gt 0) { $scriptsWithParameters++ }
            foreach ($badge in @($meta.Badges)) {
                if ($badgeSummary.ContainsKey($badge.Name)) { $badgeSummary[$badge.Name]++ } else { $badgeSummary[$badge.Name] = 1 }
            }
        }
        catch {
            $metadataErrors.Add([pscustomobject]@{ Path = $file.RelativePath; Message = $_.Exception.Message })
        }
    }

    $byExtension = @{}
    foreach ($file in $files) {
        $key = if ($file.Extension) { $file.Extension } else { '(none)' }
        if ($byExtension.ContainsKey($key)) { $byExtension[$key]++ } else { $byExtension[$key] = 1 }
    }

    $environment = Get-ScriptHubEnvironment
    return [pscustomobject]@{
        Root            = $Tree.FullPath
        FileCount       = $files.Count
        FolderCount     = $folders.Count
        ScriptCount     = $scriptCount
        FilesByType     = $byExtension
        BinaryFiles     = $binaryFiles.ToArray()
        ParseErrorCount = $parseErrors.Count
        ParseErrors     = $parseErrors.ToArray()
        HighlightedFiles     = $highlightedCount
        SyntaxSpanCount      = $spanCount
        HighlightErrorCount  = $highlightErrors.Count
        HighlightErrors      = $highlightErrors.ToArray()
        ScriptsWithParameters = $scriptsWithParameters
        BadgeSummary         = $badgeSummary
        MetadataErrorCount   = $metadataErrors.Count
        MetadataErrors       = $metadataErrors.ToArray()
        Files           = [string[]]@($files | ForEach-Object { $_.RelativePath })
        ModuleVersion   = $script:ModuleVersion
        Maturity        = $script:ModuleMaturity
        Shell           = $environment.ShellLabel
    }
}
