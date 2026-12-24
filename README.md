# ScriptHub

![Status: Alpha](https://img.shields.io/badge/status-alpha-orange)
[![CI](https://github.com/1eyeITguy/ScriptHub/actions/workflows/ci.yml/badge.svg)](https://github.com/1eyeITguy/ScriptHub/actions/workflows/ci.yml)
![PowerShell 5.1 | 7](https://img.shields.io/badge/PowerShell-5.1%20%7C%207-blue)

ScriptHub is a modern WPF script browser for GitHub repos. You browse a repo's scripts folder, read the
code with VS Code-style highlighting, and run the selected script elevated with one click. Anyone can
point it at their own scripts repo.

It runs on **Windows PowerShell 5.1 and PowerShell 7 with the same features**. Supporting 5.1 is required
because OOBE (Shift+F10 during Windows setup) only has 5.1.

> **Alpha.** This build browses a **local folder**, shows files with syntax highlighting and a Markdown
> preview, and runs scripts (with a parameter form). The GitHub source comes in the next phase
> (see [the spec](docs/design/SPEC.md)).

## Requirements

- Windows 10 or 11
- PowerShell 7 (recommended) or Windows PowerShell 5.1
- No admin rights needed to open the window

## Quick start (development build)

```powershell
git clone https://github.com/1eyeITguy/ScriptHub.git
cd ScriptHub
Import-Module .\src\ScriptHub\ScriptHub.psd1 -Force
Start-ScriptHub -LocalPath .\tests\fixtures\sample-scripts
```

If the execution policy blocks the import (Restricted is the default on clean installs), run
`Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force` first. It only affects that session.

The `iex (irm scripts.learningittogether.com)` one-liner and the PowerShell Gallery install come later
(phase 4 and the stable release).

## Parameters

| Parameter | Default | Notes |
|---|---|---|
| `-LocalPath` | | Browse a local folder |
| `-Path` | root | Subfolder to treat as the root of the tree, e.g. `scripts` |
| `-Include` | `*.ps1,*.md,*.sh,*.xml,*.json` | File globs to show |
| `-Theme` | last used, else `Dark` | `Dark`, `Light` or `System` |
| `-Headless` | off | Build the tree and parse the scripts without a window; returns a summary object |
| `-PassThru` | off | Return the summary object (also after the window closes) |
| `-Owner`, `-Repo`, `-Ref`, `-Token` | | GitHub source: **not available yet** (phase 4) |
| `-NoUpdateCheck` | off | Update notice: not available yet |

Headless example (used by CI):

```powershell
Start-ScriptHub -LocalPath .\tests\fixtures\sample-scripts -Headless | Format-List
```

## Features so far

- Folder tree: folders first, alphabetical, empty folders hidden, `.git*` and hidden files skipped, resizable pane
- Code viewer: read-only, VS Code-style syntax highlighting with line numbers
  - PowerShell (`.ps1`, `.psm1`, `.psd1`) via the real PowerShell parser
  - JSON, XML/`.config`, shell scripts (`.sh`) and Markdown source
  - UTF-8 with BOMs handled; binary files reported instead of shown; files over 300 KB shown as plain text
- Markdown: **Source | Preview** toggle. Preview renders headings, lists (nested, numbered, tasks), tables, quotes,
  code blocks (highlighted, with their own Copy button), links and relative images
- Copy the whole file with the **Copy** button, or `Ctrl+C` when nothing is selected
- VS Code Dark+ / Light+ themes, toggled live from the toolbar
- Remembers theme, Markdown mode, Run shell, window size/position and tree width (`%LOCALAPPDATA%\ScriptHub\settings.json`)
- Runs `.ps1` scripts in a new PowerShell window (see below), with badges and a parameter form

## Running scripts

Select a `.ps1` and press **Run** (or `Ctrl+Enter`). The script runs in a **new, visible PowerShell window** that
stays open, so you can read the output.

- **Run in**: PowerShell 7 or Windows PowerShell 5.1. PowerShell 7 is preselected when installed, unless the
  script asks for 5.1. Your last choice is remembered. The PowerShell 7 option is disabled when `pwsh.exe` isn't
  installed.
- **Run elevated** (on by default) starts it with a UAC prompt. Cancelling the prompt just shows "Run cancelled".
  When ScriptHub itself is elevated or running as SYSTEM, scripts inherit that and no UAC prompt appears.
- A **confirmation dialog** shows the script, source, shell, elevation, SHA256 and the parameter values before
  every run. Tick "Don't ask again for this session" to skip it until you close ScriptHub.
- The script runs from its own folder, so sibling files keep working. `$env:SCRIPTHUB_REPO_ROOT` points at
  the root of the scripts folder.
- Each run is logged to `%LOCALAPPDATA%\ScriptHub\history.jsonl`: time, script, SHA256, shell, elevation and
  the parameter **names**. Values are never logged.

### Parameter form

Scripts with a `param()` block get a form above the Run bar:

| Parameter type | Control |
|---|---|
| `[string]`, untyped | text box |
| `[int]`, `[long]`, `[double]`, ... | text box, checked as a number |
| `[switch]`, `[bool]` | check box |
| `[ValidateSet(...)]`, enums | drop-down |
| `[string[]]` | multi-line text box, one item per line |
| `[datetime]` | text box, e.g. `2026-12-24 14:30` |
| `[SecureString]`, `[PSCredential]`, other types | no control; mandatory ones are prompted for in the run window |

Mandatory parameters are marked `*`, and **Run** stays disabled until they are filled. Defaults show as
placeholder text, and empty optional fields are not passed. `.PARAMETER` help becomes the tooltip. Scripts with
parameter sets get a set chooser. Values are remembered per script until you close ScriptHub.

Values reach the script exactly as typed, including quotes, spaces and `$`. They are never put on a
command line: ScriptHub serializes them next to a small generated wrapper that splats them into the script.

### Badges and the `# scripthub:` header

Badges show on tree rows and in the header next to the script's `.SYNOPSIS`. They also preselect the Run bar:

| Badge | Comes from |
|---|---|
| Admin | `#Requires -RunAsAdministrator`, `# scripthub: elevate=true` or `tags=admin` |
| PS 5.1 only | `#Requires -PSEdition Desktop` or `# scripthub: shell=powershell` |
| PS 7+ | `#Requires -Version 7` (or later), `#Requires -PSEdition Core` or `# scripthub: shell=pwsh` |
| Reboot | `# scripthub: tags=reboot`, or `.NOTES` containing "reboot required" |
| Read-only | `# scripthub: tags=readonly` (the script only reports) |
| any other tag | shown as a pill in the header |

```powershell
# scripthub: tags=reboot,apps; shell=pwsh; elevate=false
```

`elevate=false` turns the "Run elevated" default off, unless the script has `#Requires -RunAsAdministrator`.
Unknown keys and values are ignored. `#Requires -Version 5.1` is treated as a minimum (PowerShell 7 satisfies
it), so it doesn't mark a script as 5.1-only.

## Keyboard shortcuts

| Key | Action |
|---|---|
| Up / Down, Left / Right | Move in the tree, collapse / expand folders |
| `F5` | Refresh the tree |
| `Ctrl+C` | Copy the selection, or the whole file when nothing is selected |
| `Ctrl+Enter` | Run the selected script (with confirmation) |

## Development

See [CONTRIBUTING.md](CONTRIBUTING.md). In short:

```powershell
# Tests: run under BOTH shells
powershell.exe -NoProfile -File .\build\Invoke-Tests.ps1
pwsh -NoProfile -File .\build\Invoke-Tests.ps1

# Static analysis (includes the Windows PowerShell 5.1 compatibility rules)
pwsh -NoProfile -File .\build\Invoke-Analyzer.ps1
```

## Security

ScriptHub runs scripts from a repo you choose, with admin rights, by design. Only point it at repos you
trust. See [SECURITY.md](SECURITY.md).

## Credits

Inspired by [OSDeploy/OSDCloudScriptsGUI](https://github.com/OSDeploy/OSDCloudScriptsGUI) by David Segura.
ScriptHub is a clean-room rewrite and contains none of its code.

## License

[MIT](LICENSE)
