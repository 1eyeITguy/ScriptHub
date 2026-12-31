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

Versions follow [Semantic Versioning](https://semver.org): a new major version means existing launchers,
`scripthub.json` files or parameters need a change. Pre-releases are `1.1.0-beta1`, `1.1.0-beta2`, and so on (one
digit). Don't edit `ModuleVersion` or `Prerelease` by hand.

To release (maintainer), for example 1.0.1:

1. Finish the manual pass in [docs/testing.md](docs/testing.md).
2. On a branch, run `./build/New-ScriptHubVersion.ps1 -Version 1.0.1` and review the diff. Commit, push and open a pull
   request; merge it when CI passes. `main` is protected, so nothing is pushed to it directly.
3. Update your local `main`, tag the merged commit `v1.0.1` and push the tag. Create the GitHub Release from it; mark
   it as a pre-release only for a version such as `1.1.0-beta1`.
4. `publish.yml` runs CI again, then waits for approval in the `release` environment before it publishes to the
   PowerShell Gallery. A published version can't be deleted or replaced, only unlisted.
