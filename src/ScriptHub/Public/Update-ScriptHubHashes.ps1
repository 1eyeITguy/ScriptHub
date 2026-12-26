function Update-ScriptHubHashes {
    <#
    .SYNOPSIS
        Writes scripthub.hashes.json for a scripts folder.

    .DESCRIPTION
        Computes a SHA256 for every file under -Path (hidden files, .git* and the hash file itself excluded)
        and writes scripthub.hashes.json there. ScriptHub then shows Verified / Mismatch / Not listed for
        each file, and asks for an explicit "Run anyway" when a file does not match.

        Line endings of text files are normalized to LF before hashing, so the hashes are the same for a
        Windows checkout, a Linux checkout and the zip GitHub serves.

        The file is only rewritten when a hash changed, so a CI job can run this and fail on
        "git diff --exit-code scripthub.hashes.json" when someone forgot to update it.

        Hashes protect against changes in transit or in the offline cache, and against a file changing
        without the hash file changing. They do not protect against someone who can also update the hash
        file: pin the ref (tag or commit) and protect the branch.

    .PARAMETER Path
        The scripts folder (the repo root, or the folder you pass to Start-ScriptHub -Path).

    .PARAMETER Include
        File globs to hash. Default: every file.

    .EXAMPLE
        Update-ScriptHubHashes -Path .\scripts
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'Name defined by the spec (one file of many hashes).')]
    [CmdletBinding(SupportsShouldProcess = $true)]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [string[]]$Include = @('*')
    )

    $root = (Resolve-Path -LiteralPath $Path -ErrorAction Stop).ProviderPath
    if (-not [System.IO.Directory]::Exists($root)) { throw "Folder not found: $Path" }
    $tree = Get-ScriptTree -Root $root -Include $Include
    $files = @(Get-ScriptTreeNode -Tree $tree -FilesOnly | Sort-Object -Property RelativePath -CaseSensitive)
    # Ordinal order so the file is identical on every machine.
    [string[]]$keys = foreach ($file in $files) { $file.RelativePath }
    $nodes = [object[]]$files
    if ($keys.Length -gt 1) { [Array]::Sort($keys, $nodes, [StringComparer]::Ordinal) }

    $hashes = [ordered]@{}
    foreach ($node in $nodes) { $hashes[$node.RelativePath] = Get-ScriptHubContentHash -Path $node.FullPath }

    $target = Join-Path -Path $root -ChildPath 'scripthub.hashes.json'
    $generated = [datetime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [System.Globalization.CultureInfo]::InvariantCulture)

    # Unchanged hashes: leave the file (and its "generated" stamp) alone.
    $existing = Read-ScriptHubHashFile -Root $root
    if ($existing.Found -and -not $existing.Error -and $existing.Files.Count -eq $hashes.Count) {
        $same = $true
        foreach ($key in $hashes.Keys) {
            if (-not $existing.Files.ContainsKey($key) -or $existing.Files[$key] -ne $hashes[$key]) { $same = $false; break }
        }
        if ($same) {
            Write-Verbose 'scripthub.hashes.json is up to date.'
            return [pscustomobject]@{ Path = $target; FileCount = $hashes.Count; Changed = $false }
        }
    }

    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add('{')
    $lines.Add(('  "generated": "{0}",' -f $generated))
    $lines.Add('  "algorithm": "SHA256",')
    $lines.Add('  "lineEndings": "LF",')
    $lines.Add('  "files": {')
    $index = 0
    foreach ($key in $hashes.Keys) {
        $index++
        $comma = $(if ($index -lt $hashes.Count) { ',' } else { '' })
        $lines.Add(('    {0}: "{1}"{2}' -f (ConvertTo-Json -InputObject $key -Compress), $hashes[$key], $comma))
    }
    $lines.Add('  }')
    $lines.Add('}')

    if ($PSCmdlet.ShouldProcess($target, ('Write {0} hashes' -f $hashes.Count))) {
        [System.IO.File]::WriteAllText($target, (($lines -join "`n") + "`n"), (New-Object System.Text.UTF8Encoding -ArgumentList $false))
    }
    return [pscustomobject]@{ Path = $target; FileCount = $hashes.Count; Changed = $true }
}
