# Changelog

All notable changes to ScriptHub are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/). Versions follow [Semantic Versioning](https://semver.org)
from 1.0.0-beta1 on. The first alphas had date-based versions (`26.12.26.N`) and are older than 1.0.0.

## [Unreleased]

## [1.0.0] - 2026-12-31

The first stable release. The app is the same as 1.0.0-beta4. From here on, existing launchers, `scripthub.json` files
and parameters keep working until 2.0.0.

### Changed

- README and docs: written for the stable release, with `Install-Module ScriptHub` as the way to install it.

## [1.0.0-beta4] - 2026-12-31

### Added

- About: a **Check for updates** button. It asks GitHub right away instead of once per 24 hours, also shows a version you
  skipped, and says so when GitHub can't be reached.

### Fixed

- An installed copy is only offered a version once the PowerShell Gallery has it. A release is on GitHub a little
  earlier, and the update commands failed until then.

## [1.0.0-beta3] - 2026-12-31

### Added

- The update notice has an **Update...** button. It opens a small window that copies the commands to update ScriptHub,
  optionally remove older versions, and open the same scripts again. ScriptHub still installs nothing itself.

### Changed

- The README and the update commands only use `Install-Module` and `Update-Module`, in PowerShell 7 too. A copy from
  `Install-PSResource` is updated with `Install-Module`.

### Fixed

- The update notice showed `Update-PSResource ScriptHub -Prerelease`, which does not update one Beta to the next:
  it says 1.0.0 is already up to date. The commands now name the exact version.

## [1.0.0-beta2] - 2026-12-31

### Fixed

- After running the bootstrap or a launcher, `Start-ScriptHub` in the same PowerShell window failed with "Could not
  find a part of the path ... Loading.xaml", or used the launcher's copy instead of the installed module. Both now
  unload ScriptHub when it closes. Copy the new template to get this in your own launcher.
- About: the version line was cut off for a copy downloaded from a branch; it now wraps. A long title in the run
  confirmation and the loading window now ends in "..." instead of being cut off.

## [1.0.0-beta1] - 2026-12-29

### Added

- Find in file (`Ctrl+F`): every match highlighted, `Enter` / `F3` to step through, match case, whole word and
  regex options. A file opened from a content search starts with the term filled in.
- Edit / Revert (`Ctrl+E`): change a copy of a script before running it. Nothing is written to the repo or the
  cache. Run, Copy and VS Code use the edited text; the run confirmation always shows and says it is an edited
  copy; the run log records it. ScriptHub asks before discarding edits. Repos with `requireHashes` don't allow
  running edited copies.
- Open in VS Code and Open on GitHub buttons in the viewer header.
- Toolbar **...** menu: Clear downloaded copies (keeps the one on screen) and Open ScriptHub data folder.
- `scripthub.json` `folders`: an icon and a description per folder.
- `Start-ScriptHub -ClearCacheOnExit` (launcher: `$ClearCacheOnExit = $true`): removes the downloaded copies of the
  repo and the temporary run files when the window closes. They are kept, with a warning, while a script window
  started by Run is still open.
- Publishing to the PowerShell Gallery: `build/Publish-ScriptHub.ps1`, run by `publish.yml` for a GitHub Release.
- Dark title bar in the dark theme, and a ScriptHub window and taskbar icon.
- Windows High Contrast: ScriptHub switches to the system's contrast colors.
- Launchers: `$HubVer = 'main'` follows the latest code on the main branch, for testing without a release.
  The launcher template now defaults to `''` (newest release) instead of a pinned tag.
- `docs/testing.md`: the manual test pass for real machines and the OOBE VM.
- README: screenshot, a no-install quick start, how to write scripts for ScriptHub, and troubleshooting.
- Code of conduct, issue and pull request templates, and Dependabot for GitHub Actions.
- A copy downloaded from a branch (launcher `$HubVer = 'main'`) says so: `main cff254a` in the toolbar, `ScriptHub main cff254a
  (after 26.12.26.3 Alpha)` in the status bar, and in About, instead of showing the last release number.

### Changed

- Versions are now `X.Y.Z`, with `-beta1` and so on for pre-releases, instead of dates. Anyone on an alpha is
  offered the new versions, although `26.12.26.3` looks like a higher number.
- The update notice shows `Update-PSResource` for a copy installed with `Install-PSResource`, and `Update-Module` for
  one installed with `Install-Module`.
- Launchers and the bootstrap with a blank `$HubVer` / `-HubVer` use the newest **stable** release. They only use a
  pre-release until there is a stable one. Copy the new template to get this in your own launcher.
- **Run elevated** is off by default. It is preselected only for scripts that ask for admin
  (`#Requires -RunAsAdministrator`, `# scripthub: elevate=true` or `tags=admin`), or when `scripthub.json` has
  `"elevate": true`.
- The tree skips every dot-named file and folder (`.vscode`, `.github`, ...), not just `.git*`. A downloaded
  repo doesn't keep the Windows Hidden attribute, so these used to show up.
- CI uses `actions/upload-artifact@v7` (Node 24).
- Code cleanup with no change in behavior: duplicate helpers merged (file sizes, version labels, project links),
  unused theme brushes and UI lookups removed, comments trimmed.

### Fixed

- Running an unedited script opened a window that did nothing: an empty copy ran instead of the script. Only on
  the main branch since Edit / Revert was added, never in a release.

## [26.12.26.3] - 2026-12-26

### Added

- About window (toolbar info button or `F1`): version, author, links to the project, release notes, issues and
  license, and Copy details for bug reports. The version also shows next to the name in the toolbar.
- Launcher template: lean console output in the style of OSDCloud: a cyan heading and one line per step with a
  green check mark, including the ScriptHub version it downloads and the one it starts. Same in 5.1 and 7; the
  classic console (also OOBE) shows the check as a square-root sign, which its fonts have.

### Fixed

- Releases showed "ScriptHub dev" and skipped the update check: the version was read before PowerShell had
  applied the manifest. It is now read from ScriptHub.psd1 directly.

## [26.12.26.2] - 2026-12-26

### Added

- Launcher template: a blank `$HubVer` means "the newest ScriptHub release".
- Tree search (`Ctrl+Shift+F`): filters on name, path and synopsis; `tag:` filters by badge; optional search inside
  files, run in the background. Matching folders open and show how many files match.
- Favorites (`Ctrl+D`, star button, context menu) and Recent (last 10 runs) folders at the top of the tree, kept per
  repo in settings.json. Recent entries can be removed, or the list cleared, without touching the run log.
- Tree context menu: add/remove favorite, copy path, copy raw URL, open on GitHub, open containing folder.
- Reopens the last selected file; open folders stay open when the tree is rebuilt.

### Fixed

- The `# scripthub:` header (tags, shell, elevate) was ignored in files with Windows (CRLF) line endings.

## [26.12.26.1] - 2026-12-26

### Added

- PowerShell 7 indicator: the Run bar shows the installed version or "PowerShell 7 (not installed)" (tooltip
  with the winget command), and the status bar shows it when ScriptHub runs in 5.1. pwsh is also found in the
  default install folders and the Store alias, not only on PATH. Scripts that `#Requires` PowerShell 7 (or a
  newer version than installed) can't be run in 5.1 by mistake; Desktop-only scripts can't be run in 7.
- `-Repo repo/folder` shortcut and `-Folder` alias for `-Path`. Network shares work with `-LocalPath`, and mapped
  network drives are converted to UNC paths so elevated runs can reach them.
- Phase 4 GitHub source (Alpha):
  - `Start-ScriptHub -Owner <o> -Repo <r> [-Ref <branch|tag|SHA>] [-Path <folder>] [-Token <t>]` downloads the
    repo as one zip in a background runspace, with a progress window (Cancel works). The default branch comes from
    the GitHub API, with `main` then `master` as fallbacks. Private repos use `-Token` / `GITHUB_TOKEN` via the API
    zipball. Downloads only follow redirects that stay on GitHub hosts, over HTTPS with TLS 1.2.
  - Safe extraction: every zip entry is checked to stay inside the target (zip-slip), and paths too long for
    Windows are skipped and reported. The commit SHA (from the archive) is shown in the toolbar and status bar.
  - Offline cache in `%LOCALAPPDATA%\ScriptHub\cache` (falls back to `%TEMP%`), with `cache.json`, 3 refs per
    repo. When GitHub can't be reached the last copy opens with a banner and Retry; with no copy, the loading
    window shows the reason and Retry. The run confirmation shows the commit and "cached copy from <date>".
    New `Clear-ScriptHubCache`. `F5` / Refresh downloads again.
  - Clear errors for an invalid repo name, a missing repo or private repo without a token (404), a rejected token,
    rate limiting, no network, TLS failures, and a `-Path` folder that isn't in the repo.
  - Optional `scripthub.json`: `title`, `path`, `include`, `exclude`, `defaultShell`, `elevate`,
    `confirmBeforeRun` and `integrity` (`requirePinnedRef`, `requireHashes`). Invalid values show in a banner.
  - Optional `scripthub.hashes.json` and the new `Update-ScriptHubHashes`: Verified / Hash mismatch / Not listed
    in the header and status bar; a mismatch needs an explicit "Run anyway" that is recorded in the history
    (`commit`, `integrity`, `override` and `cached` fields were added to history entries).
  - Update notice: a background check of ScriptHub's GitHub releases (3 s timeout, at most once a day, pre-releases
    only for Alpha/Beta builds) shows a banner with Release notes and Skip this version. Off with `-NoUpdateCheck`
    or `SCRIPTHUB_NO_UPDATE_CHECK=1`; never downloads anything. Development builds (0.0.0) don't check.
  - `launcher/launcher.ps1` template and `bootstrap.ps1` (ASCII, 5.1-safe): download a pinned ScriptHub
    release, keep a copy in `%LOCALAPPDATA%\ScriptHub\module` for offline use, then open the repo.
    New docs: `docs/launchers.md`, `docs/scripthub-json.md`.
  - `-Headless` works for GitHub repos too and adds `Source`, `Ref`, `Commit`, `FromCache`, `ContentRoot`,
    `HashFile` and `IntegrityMismatches` (each mismatch is also written as a `ScriptHub.IntegrityMismatch` error).
  - `$env:SCRIPTHUB_REPO_ROOT` and Markdown link resolution now use the repo root, also when `-Path` points at a
    subfolder.
  - A `# scripthub:` line directly after the comment-based help no longer shows up in the synopsis.
- Phase 3 run (Alpha):
  - **Run** button (and `Ctrl+Enter`) starts the selected `.ps1` in a new, visible PowerShell window that stays
    open. The Run bar has a choice of PowerShell 7 or Windows PowerShell 5.1, and "Run elevated" (on by default,
    UAC prompt). Cancelling UAC shows "Run cancelled". There is no UAC prompt when ScriptHub is already elevated
    or SYSTEM. The PowerShell 7 option is disabled when `pwsh.exe` is missing.
  - Confirmation dialog before every run: script, source, shell, elevated, edited, SHA256, parameter values.
    It has "Don't ask again for this session".
  - Parameter form generated from the script's `param()` block. It covers text, numbers (validated), switches and
    bools, ValidateSet/enum drop-downs, string arrays, dates, parameter sets, mandatory markers that block Run,
    defaults as placeholders and help as tooltips. SecureString and credentials are prompted for in the run window.
    Empty required fields are outlined, and hovering a disabled Run button says why.
  - Values are passed through a generated wrapper and a CliXML data file, never on a command line. Quotes,
    spaces, `$` and non-ASCII text arrive exactly, on 5.1 and 7 alike.
  - Script metadata from `#Requires`, comment-based help and a `# scripthub:` header line. Badges (Admin, PS 5.1
    only, PS 7+, Reboot, Read-only, custom tags) appear on tree rows and in the header next to the `.SYNOPSIS`,
    and preselect the shell and elevation.
  - Run history in `%LOCALAPPDATA%\ScriptHub\history.jsonl` (parameter names only, never values; last 500 runs).
  - Scripts run from their own folder, with `$env:SCRIPTHUB_REPO_ROOT` set. A file that changed on disk after
    it was displayed must be reselected before it can run.
  - `-Headless` summary also reports `ScriptsWithParameters`, `BadgeSummary` and `MetadataErrorCount`.
- Phase 2 viewer (Alpha):
  - Syntax highlighting with VS Code Dark+/Light+ colors. PowerShell uses the real PowerShell parser (comments,
    keywords, variables, strings with embedded variables, numbers, commands, parameters, types, members);
    JSON, XML/config, shell scripts and Markdown source use small regex highlighters. Colors follow the theme live.
  - Line-number gutter that stays aligned with the code at any display scaling.
  - Markdown files: a Source | Preview toggle (remembered in settings). Preview renders headings, paragraphs,
    bold/italic/strikethrough, inline code, fenced code blocks (highlighted by language, each with a Copy button),
    nested/numbered/task lists, block quotes, tables with alignment, horizontal rules, links (opened in the browser
    after confirmation) and relative images inside the repo.
  - Copy button and Ctrl+C with nothing selected copy the whole file, with a "Copied" toast.
  - Files over 300 KB are shown as plain text (highlighting and line numbers off) to keep the UI responsive.
  - Highlighted documents are cached, so reopening a file is instant.
  - `-Headless` summary now also runs the highlighters and Markdown parser (`HighlightedFiles`, `SyntaxSpanCount`,
    `HighlightErrorCount`).

- Phase 1 skeleton (Alpha):
  - `ScriptHub` module for Windows PowerShell 5.1 and PowerShell 7 with `Start-ScriptHub`.
  - `Start-ScriptHub -LocalPath <dir>` opens a WPF window with a folder tree (folders first, empty folders hidden,
    `.git*`/hidden files skipped) and a read-only file viewer (UTF-8, binary files detected).
  - `-Path` (subfolder) and `-Include` (file globs) parameters.
  - `-Headless` mode: builds the tree and parses every `.ps1` without a window, and returns a summary object.
  - VS Code Dark+ and Light+ themes with live toggle, custom control templates (tree, buttons, text boxes, thin scroll bars).
  - Settings persisted to `%LOCALAPPDATA%\ScriptHub\settings.json` (theme, window size/position, tree width),
    falling back to `%TEMP%` when the profile isn't writable.
  - Automatic STA runspace when the host thread isn't STA.
  - Pester tests (run under both 5.1 and 7), PSScriptAnalyzer settings with 5.1 compatibility rules, and CI workflow.
  - `build/New-ScriptHubVersion.ps1` for date-based versions.

[Unreleased]: https://github.com/1eyeITguy/ScriptHub/compare/v1.0.0...HEAD
[1.0.0]: https://github.com/1eyeITguy/ScriptHub/compare/v1.0.0-beta4...v1.0.0
[1.0.0-beta4]: https://github.com/1eyeITguy/ScriptHub/compare/v1.0.0-beta3...v1.0.0-beta4
[1.0.0-beta3]: https://github.com/1eyeITguy/ScriptHub/compare/v1.0.0-beta2...v1.0.0-beta3
[1.0.0-beta2]: https://github.com/1eyeITguy/ScriptHub/compare/v1.0.0-beta1...v1.0.0-beta2
[1.0.0-beta1]: https://github.com/1eyeITguy/ScriptHub/compare/v26.12.26.3...v1.0.0-beta1
[26.12.26.3]: https://github.com/1eyeITguy/ScriptHub/compare/v26.12.26.2...v26.12.26.3
[26.12.26.2]: https://github.com/1eyeITguy/ScriptHub/compare/v26.12.26.1...v26.12.26.2
[26.12.26.1]: https://github.com/1eyeITguy/ScriptHub/releases/tag/v26.12.26.1
