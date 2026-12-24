# Changelog

All notable changes to ScriptHub are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/). Versions are date-based (`YY.M.D.N`, UTC);
Alpha/Beta/Stable is a maturity label, not part of the version.

## [Unreleased]

### Added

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
