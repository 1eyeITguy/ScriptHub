# ScriptHub

![Status: Beta](https://img.shields.io/badge/status-beta-blue)
[![PowerShell Gallery](https://img.shields.io/powershellgallery/v/ScriptHub?include_prereleases&label=PowerShell%20Gallery)](https://www.powershellgallery.com/packages/ScriptHub)
[![CI](https://github.com/1eyeITguy/ScriptHub/actions/workflows/ci.yml/badge.svg)](https://github.com/1eyeITguy/ScriptHub/actions/workflows/ci.yml)
![PowerShell 5.1 | 7](https://img.shields.io/badge/PowerShell-5.1%20%7C%207-blue)

ScriptHub is a modern WPF script browser for GitHub repos. You browse a repo's scripts folder, read the
code with VS Code-style highlighting, and run the selected script, elevated when it needs to be. Anyone can
point it at their own scripts repo.

It runs on **Windows PowerShell 5.1 and PowerShell 7 with the same features**. Supporting 5.1 is required
because OOBE (Shift+F10 during Windows setup) only has 5.1.

![ScriptHub: the script tree on the left, a script with syntax highlighting, its parameter form and the Run bar](docs/images/scripthub.png)

> **Beta.** Ready to try, but some things may still change before 1.0.0. The `main` branch can be ahead of the
> newest release: see [Unreleased](CHANGELOG.md#unreleased) for what isn't in a release yet.

## Requirements

- Windows 10 or 11. It has also worked in WinPE with Windows PowerShell 5.1, but WinPE isn't officially supported
- PowerShell 7 (recommended) or Windows PowerShell 5.1
- No admin rights needed to open the window

## Quick start

Nothing to install. In PowerShell 7 or Windows PowerShell 5.1, with your own `-Owner` and `-Repo`:

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/1eyeITguy/ScriptHub/main/bootstrap.ps1))) -Owner contoso -Repo it-scripts
```

This downloads the newest stable ScriptHub [release](https://github.com/1eyeITguy/ScriptHub/releases) (the newest
pre-release until there is a stable one) to a temporary folder and opens your repo. Add `-HubVer main` for the latest
code instead.

No scripts repo yet? Try the samples in this one: `-Owner 1eyeITguy -Repo ScriptHub -Path tests/fixtures/sample-scripts`.
`Tools/Show-Parameters.ps1` is safe to run; the scripts in `Install` really install software.

**For your team**, make a one-line launcher such as `iex (irm https://scripts.example.com)`. It also works in Windows
OOBE (Shift+F10), and offline after the first launch: see [docs/launchers.md](docs/launchers.md).

### From a clone

```powershell
git clone https://github.com/1eyeITguy/ScriptHub.git
cd ScriptHub
Import-Module .\src\ScriptHub\ScriptHub.psd1 -Force

# A GitHub repo (downloaded as a zip; no git needed)
Start-ScriptHub -Owner contoso -Repo it-scripts
Start-ScriptHub -Owner contoso -Repo it-scripts -Path scripts -Ref v2.1
Start-ScriptHub -Owner contoso -Repo it-scripts/scripts         # same as -Path scripts

# A local folder or network share
Start-ScriptHub -LocalPath .\tests\fixtures\sample-scripts
Start-ScriptHub -LocalPath \\fileserver\it\scripts
```

### From the PowerShell Gallery

Available from version 1.0.0-beta1 on:

```powershell
Install-Module ScriptHub -Scope CurrentUser -AllowPrerelease      # leave out -AllowPrerelease once 1.0.0 is out
Start-ScriptHub -Owner contoso -Repo it-scripts
```

This is the same in PowerShell 7 and Windows PowerShell 5.1, but each has its own modules: install it in the one you
use. In 5.1, `-AllowPrerelease` needs a newer PowerShellGet first: `Install-Module PowerShellGet -Scope CurrentUser
-Force`, then open a new window.

When a newer version is out, ScriptHub shows a notice. Its **Update...** button copies the commands that update
ScriptHub, optionally remove older versions, and open it again with the same scripts. Stable versions are only offered
stable updates; a Beta is offered newer Betas and the stable release. ScriptHub looks
for a new version once per 24 hours; **Check for updates** in About (`F1`) looks right away. It never installs
anything itself.

**Windows PowerShell 5.1 blocks all modules like this one by default** ("running scripts is disabled on this system").
Allow them for your account with `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned`, or for one session with
`Set-ExecutionPolicy -Scope Process Bypass`. PowerShell 7 and launchers don't need this.

## Parameters

| Parameter | Default | Notes |
|---|---|---|
| `-Owner`, `-Repo` | | GitHub user/organization and repo |
| `-Ref` | default branch | Branch, tag or commit SHA. Pin to a tag or SHA for safety |
| `-Token` | `$env:GITHUB_TOKEN` | For private repos. Sent only to GitHub, never stored |
| `-LocalPath` | | Browse a local folder or network share instead. Mapped drives (`Z:\`) become UNC paths so elevated runs can reach them |
| `-Path` | root (or `scripthub.json`) | Subfolder to treat as the root of the tree, e.g. `scripts`. Alias `-Folder`; `-Repo repo/scripts` is a shortcut |
| `-Include` | `*.ps1,*.md,*.sh,*.xml,*.json` | File globs to show |
| `-Theme` | last used, else `Dark` | `Dark`, `Light` or `System` |
| `-Headless` | off | Build the tree and parse the scripts without a window; returns a summary object |
| `-PassThru` | off | Return the summary object (also after the window closes) |
| `-ClearCacheOnExit` | off | Remove the downloaded copies of this repo and the temporary run files when the window closes (no offline use). Kept, with a warning, while a script window started by Run is still open |
| `-NoUpdateCheck` | off | No update notice. Also `$env:SCRIPTHUB_NO_UPDATE_CHECK = 1` |

Headless example (used by CI):

```powershell
Start-ScriptHub -LocalPath .\tests\fixtures\sample-scripts -Headless | Format-List
```

## Features

- Folder tree: folders first, alphabetical, empty folders hidden, hidden files and dot-folders (`.git`, `.github`,
  `.vscode`) skipped, resizable pane
- Code viewer: read-only, VS Code-style syntax highlighting with line numbers
  - PowerShell (`.ps1`, `.psm1`, `.psd1`) via the real PowerShell parser
  - JSON, XML/`.config`, shell scripts (`.sh`) and Markdown source
  - UTF-8 with BOMs handled; binary files reported instead of shown; files over 300 KB shown as plain text
- Markdown: **Source | Preview** toggle. Preview renders headings, lists (nested, numbered, tasks), tables, quotes,
  code blocks (highlighted, with their own Copy button), links and relative images
- Copy the whole file with the **Copy** button, or `Ctrl+C` when nothing is selected
- **Find in file** (`Ctrl+F`): highlights every match, `Enter` / `F3` and `Shift+Enter` / `Shift+F3` step through
  them, with options for match case, whole word and regular expressions. Opening a file from a content search
  fills in the search term
- **Edit** (`Ctrl+E`) a copy of the file before running it, e.g. to change a value at the top of a script. Edits
  are never saved to the repo or the download cache; **Revert** (`Ctrl+E` again) shows the original. Run, Copy and
  VS Code use the edited text, the run confirmation says it is an edited copy, and ScriptHub asks before
  discarding edits. The edited copy runs from a temporary folder but starts in the script's own folder, so
  relative paths work; `$PSScriptRoot` points to the temporary folder
- **Open in VS Code** (shown when VS Code is installed): local files open in place; GitHub files and edited copies
  open as a temporary copy. **Open on GitHub** for GitHub sources
- VS Code Dark+ / Light+ themes, toggled live from the toolbar
- Remembers theme, Markdown mode, Run shell, window size/position and tree width (`%LOCALAPPDATA%\ScriptHub\settings.json`)
- Runs `.ps1` scripts in a new PowerShell window (see below), with badges and a parameter form
- **Search** above the tree (`Ctrl+Shift+F`): filters on file name, folder path and synopsis as you type (every word
  must match). `tag:admin`, `tag:ps7`, `tag:readonly` or a `# scripthub: tags=` name filters by badge. The file icon
  next to the box switches to searching **inside** files (in the background; files over 1 MB are skipped)
- **Favorites** (star in the header, `Ctrl+D`, or right-click) and **Recent** (the last 10 scripts you ran) appear as
  folders at the top of the tree. Both are kept per repo, so they work across branches and `-Repo repo/folder`
  views. Right-click a recent script to remove it, or the Recent folder to clear it (the run log is kept)
- Right-click a file for Copy path, Copy raw URL / Open on GitHub (GitHub sources) and Open containing folder
- The **...** menu in the toolbar: **Clear downloaded copies** (keeps the one on screen) and **Open ScriptHub data
  folder**
- Dark title bar in the dark theme (Windows 10 1809 and later) and a ScriptHub icon in the taskbar
- Reopens the file you had selected last time
- The version shows next to the name in the toolbar; the **About** button (or `F1`) has the author, links to the
  project, release notes and issues, and **Copy details** (version, PowerShell, Windows, source) for bug reports

## GitHub repos

- The repo is downloaded as one zip (no git, no API rate limit for public repos) in the background, with a
  progress window. The default branch is asked from the GitHub API, falling back to `main`, then `master`.
- The status bar shows `owner/repo @ ref (commit)`; hover it for the full commit SHA and the download time.
- Private repos: pass `-Token` (or set `GITHUB_TOKEN`). A fine-grained token with read access to the repo's
  contents is enough.
- **Offline cache.** Each download is kept in `%LOCALAPPDATA%\ScriptHub\cache` (3 refs per repo). When GitHub
  can't be reached, ScriptHub opens the last copy with a banner and a **Retry** button; the run confirmation
  says it is a cached copy. With no cached copy you get the reason and Retry. `Clear-ScriptHubCache` removes it,
  and `-ClearCacheOnExit` removes this repo's copies each time the window closes.
- `F5` / **Refresh** downloads the repo again.

### `scripthub.json` (optional, at the repo root)

Lets a repo owner set how ScriptHub presents the repo, so users only pass `-Owner` and `-Repo`:

```json
{
  "title": "Contoso IT scripts",
  "path": "scripts",
  "include": ["*.ps1", "*.md"],
  "exclude": ["**/draft/**"],
  "defaultShell": "pwsh",
  "elevate": false,
  "confirmBeforeRun": true,
  "integrity": { "requirePinnedRef": false, "requireHashes": false }
}
```

Every key is optional; invalid values are ignored with a banner. `-Path` and `-Include` on the command line win.
See [docs/scripthub-json.md](docs/scripthub-json.md).

### Integrity: `scripthub.hashes.json` (optional)

Run `Update-ScriptHubHashes -Path <repo or scripts folder>` and commit the file it writes. ScriptHub then checks
each script when you select it:

| Status | Meaning |
|---|---|
| **Verified** | The file matches its SHA256 |
| **Hash mismatch** | It doesn't. Running needs an explicit **Run anyway**, which is recorded in the history |
| **Not listed** | The file is not in the hash file |

`"integrity": { "requireHashes": true }` blocks unlisted files, and `"requirePinnedRef": true` blocks running from
a branch (use `-Ref <tag or SHA>`). Hashes catch changes in transit or in the cache; they don't stop someone who
can push to the repo and update the hash file too, so protect the branch and pin a tag or commit.

## Running scripts

Select a `.ps1` and press **Run** (or `Ctrl+Enter`). The script runs in a **new, visible PowerShell window** that
stays open, so you can read the output.

- **Run in**: PowerShell 7 or Windows PowerShell 5.1. PowerShell 7 is preselected when installed, unless the
  script asks for 5.1. Your last choice is remembered. The option shows the installed version (e.g. "PowerShell
  7.6"), or "PowerShell 7 (not installed)" greyed out, with the install command in its tooltip. When ScriptHub
  itself runs in 5.1, the status bar also says whether PowerShell 7 is available. A shell the script can't run in
  (`#Requires -Version 7`, `#Requires -PSEdition Core` or `Desktop`) is disabled, and if PowerShell 7 is missing
  or older than the script requires, Run is disabled with the reason.
- **Run elevated** starts it with a UAC prompt. It is off by default, and preselected for scripts that ask for
  admin (see [Badges](#badges-and-the--scripthub-header)) or when `scripthub.json` has `"elevate": true`.
  Cancelling the prompt just shows "Run cancelled".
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

### Writing scripts for ScriptHub

Any `.ps1` works as it is. ScriptHub picks up these standard PowerShell features:

```powershell
<#
.SYNOPSIS
    Shown under the script's name, and searchable.
.PARAMETER Site
    Becomes the tooltip of the Site field.
#>
#Requires -RunAsAdministrator
# scripthub: tags=reboot,network
param(
    [Parameter(Mandatory)][ValidateSet('East', 'West')][string]$Site,   # a required drop-down
    [switch]$Force                                                      # a check box
)
```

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

`elevate=false` keeps "Run elevated" off even when `scripthub.json` turns it on, unless the script has
`#Requires -RunAsAdministrator`.
Unknown keys and values are ignored. `#Requires -Version 5.1` is treated as a minimum (PowerShell 7 satisfies
it), so it doesn't mark a script as 5.1-only.

## Keyboard shortcuts

| Key | Action |
|---|---|
| Up / Down, Left / Right | Move in the tree, collapse / expand folders |
| `F5` | Refresh the tree (GitHub: download again) |
| `Ctrl+C` | Copy the selection, or the whole file when nothing is selected |
| `Ctrl+Enter` | Run the selected script (with confirmation) |
| `Ctrl+Shift+F` | Search the tree (`Esc` clears; `Down` / `Enter` moves to the first result) |
| `Ctrl+D` | Add or remove the current file from Favorites |
| `Ctrl+F` | Find in the file (`Enter` / `F3` next, `Shift+Enter` / `Shift+F3` previous, `Esc` closes) |
| `Ctrl+E` | Edit a copy of the file / Revert to the original |
| `F1` | About ScriptHub (version, links, Copy details for bug reports) |

## Troubleshooting

| Problem | What to do |
|---|---|
| "Running scripts is disabled on this system" when importing a clone or a Gallery install | Run `Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force` first. It affects only that session; launchers and the bootstrap do it for you. A policy set by Group Policy can't be overridden this way |
| An "offline" banner | GitHub couldn't be reached, so you see the last downloaded copy. Press **Retry** when you are back online |
| The repo isn't found | Check `-Owner` and `-Repo`. A private repo needs `-Token` or `GITHUB_TOKEN` |
| "Run cancelled" | The UAC prompt was declined. Press **Run** again, or untick **Run elevated** if the script doesn't need admin |
| PowerShell 7 is greyed out | It isn't installed (`winget install --id Microsoft.PowerShell`), or the script asks for Windows PowerShell |
| **Run** is disabled | The reason shows in the Run bar, for example an empty required parameter or a missing shell |
| "Access is denied" in the run window | The script may need admin. Tick **Run elevated**; add `#Requires -RunAsAdministrator` to the script to have it preselected |
| An elevated script can't open a mapped drive | Elevated windows don't see your mapped drives. Use the UNC path (`\\server\share`) in the script |

ScriptHub's window needs an STA thread and arranges that itself, so no `-STA` switch is needed.

Still stuck? Press `F1`, then **Copy details**, and [open an issue](https://github.com/1eyeITguy/ScriptHub/issues/new/choose).

## Development

See [CONTRIBUTING.md](CONTRIBUTING.md), and [docs/testing.md](docs/testing.md) for the manual test pass. In short:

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
