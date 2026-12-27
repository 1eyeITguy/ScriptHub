# Contributing to ScriptHub

Thanks for helping. ScriptHub is a small community project, so keep changes focused and easy to review.
Please follow the [code of conduct](CODE_OF_CONDUCT.md).

## The one hard rule: Windows PowerShell 5.1

Everything must run on **Windows PowerShell 5.1** (OOBE only has 5.1) as well as PowerShell 7.
Write for 5.1 first and develop in `powershell.exe`. See section 3.1 of [the spec](docs/design/SPEC.md). In short:

- No `? :`, `??`, `?.`, `&&`/`||`, `ForEach-Object -Parallel`, `-AsHashtable`, `Join-Path` with 3+ segments.
- No PowerShell `class`/`enum` in the module. Use `[pscustomobject]` and hashtables.
- Never use `Get-Content`/`Set-Content` for ScriptHub's own files. Use `[System.IO.File]` with explicit UTF-8.
- `ConvertTo-Json -InputObject $x -Depth 10`, always.
- `Invoke-WebRequest -UseBasicParsing`, TLS 1.2.
- PowerShell sources, XAML, launchers and `bootstrap.ps1` are **pure ASCII** (a test enforces it).
- Keep non-UI logic free of WPF types so it can run headless and be unit tested.

## Dev setup

```powershell
# Pester 5 (the inbox Pester 3.4 is too old). Install for both shells.
Install-Module Pester -RequiredVersion 5.7.1 -Scope CurrentUser -SkipPublisherCheck -Force
Install-Module PSScriptAnalyzer -Scope CurrentUser -Force
```

Run the app against the fixture repo, or any local folder:

```powershell
Import-Module .\src\ScriptHub\ScriptHub.psd1 -Force
Start-ScriptHub -LocalPath .\tests\fixtures\sample-scripts
Start-ScriptHub -LocalPath .\tests\fixtures\sample-scripts -Headless   # no window
```

## Before opening a PR

1. `powershell.exe -NoProfile -File .\build\Invoke-Tests.ps1` passes.
2. `pwsh -NoProfile -File .\build\Invoke-Tests.ps1` passes.
3. `pwsh -NoProfile -File .\build\Invoke-Analyzer.ps1` reports nothing.
4. `CHANGELOG.md` has an entry under `## [Unreleased]`.
5. `README.md` is updated for anything a user would notice.
6. For UI changes: you opened the window in both shells and checked both themes.

## Versions

Versions are date-based (`YY.M.D.N`, UTC) and set only by `build/New-ScriptHubVersion.ps1`. Don't edit
`ModuleVersion` by hand.
