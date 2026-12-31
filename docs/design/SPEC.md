# Spec: ScriptHub, a modern WPF script browser for GitHub repos (inspired by OSDCloudScriptsGUI)

> **This is the original design, kept for background.** It still describes the date-based versions and the Alpha and Beta
> phases. Where it differs from the app, the [README](../../README.md), [CONTRIBUTING.md](../../CONTRIBUTING.md) and
> [CHANGELOG.md](../../CHANGELOG.md) are right.

Name: **ScriptHub** (decided). Module `ScriptHub`, command `Start-ScriptHub`. It is a personal community project in its own GitHub repo (the new root for the project), with its own entry point `iex (irm scripts.learningittogether.com)`. Anyone can use it by pointing it at their own scripts repo, either with a one-line launcher or by installing the module. Versions are date-based (`YY.M.D.N`, e.g. `26.12.24.1`, see 17.1). It is built as an alpha/beta and published to the PowerShell Gallery once declared stable (see 17).

## 1. Goal

A WPF app that runs on **both Windows PowerShell 5.1 and PowerShell 7 with identical features** (5.1 is a hard requirement because OOBE only has 5.1; PowerShell 7 is recommended elsewhere). It lets a tech browse a GitHub repo's script folder, read the code with VS Code-style syntax highlighting, and run the selected script elevated with one click. Anyone can point it at their own repo. It is a modern, clean-room replacement for the idea behind [OSDeploy/OSDCloudScriptsGUI](https://github.com/OSDeploy/OSDCloudScriptsGUI) (by David Segura), which is the project that inspired it.

Must work as a one-liner: `iex (irm scripts.learningittogether.com)`. Any organization can host its own equivalent short URL pointing at its own launcher file (see 4 and 12).

## 2. Non-goals

- Official WinPE support (it worked in one manual test with Windows PowerShell 5.1 on 2026-12-28; WinPE images differ in the components they include).
- Full code editor (no IntelliSense, no save-back to GitHub).
- Cross-platform (WPF = Windows only).
- External runtime dependencies (no AvalonEdit, no WebView2, no NuGet). Zero DLLs downloaded.

## 3. Target environments

| Environment | Support |
|---|---|
| Windows 10/11 desktop, PowerShell 7.x | Full support, recommended |
| Windows 10/11 desktop, Windows PowerShell 5.1 | **Full support, same features, no degraded mode.** All ScriptHub code (launcher, module, UI) must run on 5.1 |
| OOBE (`defaultuser0`, or SYSTEM from a Shift+F10 console) | **Full support on Windows PowerShell 5.1** (the only PowerShell there): no `pwsh`, default execution policy Restricted, maybe no internet until Wi-Fi is set up, no PSGallery/NuGet provider |
| WinPE | Works in one manual test (5.1), not officially supported |

Requirements:
- WPF needs an STA thread. `pwsh` 7 and `powershell.exe` consoles are STA by default. If `[Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA'`, relaunch self with `-STA`.
- Load `PresentationFramework`, `PresentationCore`, `WindowsBase`, `System.Xaml`. On PS7 this works on Windows only.
- GUI process does **not** need to be admin. Elevation happens per-run (see 7). If the GUI already runs elevated or as SYSTEM (typical in OOBE), don't use `-Verb RunAs` (no UAC prompt exists there); detect with `WindowsPrincipal` and the SYSTEM SID `S-1-5-18`.
- Module manifest: `PowerShellVersion = '5.1'`, `CompatiblePSEditions = @('Desktop','Core')`.

### 3.1 Windows PowerShell 5.1 compatibility rules (hard requirement)

5.1 is the lowest common denominator: **write for 5.1 first, then verify on 7**. Do not rely on "works on my pwsh 7".

Language and cmdlets that must NOT be used (they are PS 6/7-only):
- Syntax: ternary `? :`, null-coalescing `??` / `??=`, null-conditional `?.` / `?[]`, pipeline chain operators `&&` / `||`, `ForEach-Object -Parallel`, `clean {}` blocks.
- Cmdlets/parameters: `ConvertFrom-Json -AsHashtable`, `Test-Json`, `Get-Error`, `Join-String`, `Get-Content -AsByteStream`, `-Encoding utf8NoBOM` / `utf8` meaning (differs, see below), `Invoke-WebRequest/Invoke-RestMethod -SkipHttpErrorCheck -Authentication`, `Join-Path` with more than two segments (`-AdditionalChildPath`), `Split-Path -LeafBase`, `Remove-Item -Recurse` on locked trees relied on without retry, `$PSStyle`, `$IsWindows`/`$IsLinux` (undefined in 5.1; use `$env:OS` or `[Environment]::OSVersion`), `[Environment]::ProcessPath`, `ConvertTo-Json -EscapeHandling`.
- No PowerShell `class`/`enum` definitions in the module (they can't be unloaded/reloaded cleanly with `Import-Module -Force` and behave differently across versions); use `[PSCustomObject]` and hashtables.
- Inline C# via `Add-Type` must be **C# 5** (the 5.1 compiler); no string interpolation, `nameof`, `?.`, expression-bodied members, `out var`. Keep it to the small DWM P/Invoke and guard with a "type already loaded" check. Needs a writable TEMP (compiles on first use).

Behavior differences to code around:
- **Encoding**: 5.1 `Get-Content`/`Set-Content`/`Out-File` default to ANSI/UTF-16 and `Set-Content -Encoding UTF8` writes a BOM (7 does not). Never use them for ScriptHub's own I/O: use `[System.IO.File]::ReadAllText($p, [Text.Encoding]::UTF8)` and `WriteAllText($p, $text, (New-Object Text.UTF8Encoding $true))`. Display scripts as UTF-8 (strip a BOM if present). Temp copies of scripts to run are written UTF-8 **with BOM** so 5.1 reads non-ASCII correctly.
- **JSON**: `ConvertFrom-Json` returns `PSCustomObject` (no hashtables), `ConvertTo-Json` defaults to `-Depth 2` and unwraps single-element arrays when piped. Always use `-InputObject` and an explicit `-Depth 10`; normalize arrays with `@()`; tolerate missing properties (no `?.`).
- **Web requests**: always `-UseBasicParsing` (without it 5.1 depends on the IE engine, which fails in OOBE/fresh profiles with the "Internet Explorer first-launch" error); force TLS 1.2 (`[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocol]::Tls12`, plus `-bor Tls13` only if the enum member exists); set a `User-Agent` header (GitHub API requires one); `Invoke-RestMethod` in 5.1 may decode text without a charset as ISO-8859-1, so download files with `-OutFile` or `System.Net.WebClient.DownloadFile`/`HttpClient` and read them as UTF-8 yourself. Set `$ProgressPreference = 'SilentlyContinue'` (progress rendering makes 5.1 downloads and `Expand-Archive` dramatically slower).
- **Zip extraction**: 5.1 `Expand-Archive` is slow and breaks on very long paths; prefer `[System.IO.Compression.ZipFile]::ExtractToDirectory` after loading `System.IO.Compression.FileSystem`, extracting to a short root (e.g. `%TEMP%\ScriptHub\<8-char-hash>`) because 5.1/.NET Framework is subject to the 260-char MAX_PATH limit. Verify every entry path stays under the destination (zip-slip) since the .NET Framework extractor doesn't guarantee it.
- **Process arguments**: `Start-Process -ArgumentList` with an array does not quote elements in 5.1 (or 7). Build a single argument string with explicit quoting (`'-NoProfile -ExecutionPolicy Bypass -NoExit -File "C:\path with spaces\run.ps1"'`) or use the wrapper approach in 16.1a so no user-controlled text is on the command line.
- **Execution policy**: OOBE and clean client installs default to Restricted, which blocks `Import-Module` of local `.psm1/.psd1` and `.ps1` files. The launcher must run `Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force` before importing, and every child shell is started with `-ExecutionPolicy Bypass`. If a Group Policy (MachinePolicy/UserPolicy) overrides it, detect via `Get-ExecutionPolicy -List` and show a clear message rather than a stack trace.
- **Launcher file format**: the file served by `irm` must be pure ASCII with no BOM and LF or CRLF (a BOM or smart quotes can break `iex` in 5.1). No non-ASCII characters (no em dashes, ellipses, curly quotes) anywhere in launchers and bootstrap scripts.
- **No `pwsh`**: the Run bar's PowerShell 7 option is disabled when `pwsh.exe` isn't found; never assume it exists.
- **WPF rendering**: in OOBE/VMs there may be no GPU and only software rendering; avoid expensive effects (blur, large `DropShadowEffect`, animations on big areas), keep animations short, and make sure the UI is usable at 100% DPI on 1024x768.
- **Strict mode**: the module may use `Set-StrictMode -Version 2.0` (works on both); referencing undefined automatic variables like `$IsWindows` will throw there.

How it's enforced (see 17.4 and 18): PSScriptAnalyzer with `PSUseCompatibleSyntax`, `PSUseCompatibleCmdlets` and `PSUseCompatibleCommands`/`PSUseCompatibleTypes` configured with a Windows PowerShell 5.1 target profile (in a checked-in `PSScriptAnalyzerSettings.psd1`), Pester run under both `powershell.exe` and `pwsh`, and a mandatory OOBE VM test before every Beta/Stable release.

## 4. Distribution (open question, recommendation)

Want: community can use it by supplying only their own repo location.

**Recommendation: a PowerShell module published to PSGallery plus a tiny bootstrap script.** They are not mutually exclusive.

1. **Module** (e.g. `ScriptHub`) published to PSGallery. Exports:
   - `Start-ScriptHub` (no alias; `ssh` collides with OpenSSH)
   - Optionally `Get-ScriptHubConfig`, `Clear-ScriptHubCache`, `Update-ScriptHubHashes` (see 16.4).
2. **Launcher script** (a short file per user/organization; a short domain such as `scripts.learningittogether.com` redirects to its raw GitHub URL), for machines that shouldn't permanently install anything. See "How it runs" below.
3. **Generic bootstrap** (`bootstrap.ps1` in the ScriptHub repo) for the community, so someone can host their own launcher or run it ad hoc.
4. Community usage, any of:
   - `Install-Module ScriptHub -Scope CurrentUser; Start-ScriptHub -Owner contoso -Repo it-scripts`
   - `& ([scriptblock]::Create((irm https://raw.githubusercontent.com/<you>/ScriptHub/<tag>/bootstrap.ps1))) -Owner contoso -Repo it-scripts` (plain `iex (irm ...)` can't pass parameters; a scriptblock can).
   - Their own tiny launcher (copy of the one below with their values), hosted on their own domain/short link.
   - A repo can ship an optional `scripthub.json` at its root so users only need `-Owner/-Repo` (see 9).

### How it runs

**Launcher** (the file a short URL like `iex (irm scripts.learningittogether.com)` fetches). The ScriptHub repo ships it as a template at `launcher/launcher.ps1`; anyone copies it into their own repo, fills in the values at the top, and points their own short URL at the raw file. Example:

```powershell
# Pure ASCII, no BOM; runs on Windows PowerShell 5.1 and PowerShell 7 (see 3.1)
$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocol]::Tls12
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force   # OOBE default is Restricted

$Owner  = 'your-github-user'           # owner of the scripts repo
$Repo   = 'my-scripts'                 # the scripts repo
$Path   = 'scripts'                    # folder inside the repo to browse ('' = repo root)
$HubVer = 'v26.12.24.1'                # pinned ScriptHub release tag (YY.M.D.N); bump to roll out a new GUI

# 1. Get ScriptHub from GitHub (no PSGallery, NuGet provider or admin needed; works in OOBE)
$zip  = Join-Path $env:TEMP 'ScriptHub.zip'
$dest = Join-Path $env:TEMP 'ScriptHub'
Remove-Item $zip, $dest -Recurse -Force -ErrorAction SilentlyContinue
Invoke-WebRequest -UseBasicParsing -Uri "https://github.com/<you>/ScriptHub/archive/refs/tags/$HubVer.zip" -OutFile $zip
Add-Type -AssemblyName System.IO.Compression.FileSystem
[System.IO.Compression.ZipFile]::ExtractToDirectory($zip, $dest)
Get-ChildItem $dest -Recurse -File | Unblock-File

# 2. Import and launch
Import-Module (Get-ChildItem $dest -Filter ScriptHub.psd1 -Recurse | Select-Object -First 1).FullName -Force
Start-ScriptHub -Owner $Owner -Repo $Repo -Path $Path
```

Notes: the launcher must follow all rules in 3.1 (5.1-compatible syntax, `-UseBasicParsing`, TLS 1.2, ASCII-only, no BOM). It keeps a version banner (its own version also uses `YY.M.D.N`) and sets ExecutionPolicy at process scope only, never machine-wide. It is not subject to execution policy because `iex` evaluates text, but importing the module afterwards is, hence the process-scope Bypass. If the download fails it should say so clearly and, if a previous copy exists in `%LOCALAPPDATA%\ScriptHub\module`, import that instead. A launcher may optionally try `Install-Module ScriptHub -Scope CurrentUser` first; the zip route is the default (and only) path for OOBE.

**Community / PowerShell Gallery** (once declared stable; see 17.1):

```powershell
Install-Module ScriptHub -Scope CurrentUser
Start-ScriptHub -Owner contoso -Repo it-scripts -Path scripts
```
Variants: omit `-Path` if scripts are at the repo root; add `-Ref v2.1` to pin to a tag/SHA; add `-Token` for private repos; `Start-ScriptHub -LocalPath C:\MyScripts` to browse a local folder; with a `scripthub.json` in the repo, `-Owner/-Repo` alone is enough. One-off without a permanent install: `Save-Module ScriptHub -Path $env:TEMP; Import-Module $env:TEMP\ScriptHub; Start-ScriptHub ...` (needs the NuGet provider, so not for OOBE).

Parameters of `Start-ScriptHub`:

| Param | Default | Notes |
|---|---|---|
| `-Owner` | required | GitHub user/org |
| `-Repo` | required | |
| `-Ref` | default branch | Branch, tag, or commit SHA. Pin to a SHA for safety |
| `-Path` | repo root | Subfolder to treat as the root of the tree (e.g. `scripts`) |
| `-Token` | `$env:GITHUB_TOKEN` | Optional, for private repos |
| `-LocalPath` | none | Browse a local folder instead of GitHub (also great for development/testing) |
| `-Theme` | `Dark` | `Dark` / `Light` / `System` |
| `-Include` | `*.ps1,*.md,*.sh,*.xml,*.json` | File globs to show |
| `-NoUpdateCheck` | off | Disables the update notice (see 16.5). Also env `SCRIPTHUB_NO_UPDATE_CHECK=1` |
| `-Headless` | off | Build tree and parse files without opening a window; returns a summary object (see 16.6) |

Releasing: see 17 (date-based versioning, changelog, README, and the PSGallery publish workflow that is added when the project is declared stable). Include `LICENSE` (MIT), credit to David Segura/OSDeploy for the original concept (only if any of his code is reused; a clean-room rewrite needs no copy of his code, but credit is good form).

## 5. Content acquisition

- Download repo zip: `https://github.com/{owner}/{repo}/archive/{ref}.zip` (or `codeload.github.com`). No API rate limit; one request; works for the whole tree. Extract to `$env:TEMP\ScriptHub\{owner}-{repo}-{ref}`; wipe previous extraction first.
- Resolve default branch via `GET /repos/{owner}/{repo}` (60 req/hr unauthenticated); on failure fall back to trying `main` then `master`.
- Private repos: `Authorization: Bearer <token>` on the zip request via `api.github.com/repos/{o}/{r}/zipball/{ref}`.
- Show a splash/progress state in the window while downloading (do it on a background runspace; never block the UI thread).
- Offline/failed download: see the offline cache in 16.3 (banner, Retry, open last good copy).
- Build the tree from the extracted folder under `-Path`. Skip `.git*` and hidden files. Hide empty folders.
- Record the commit SHA when known and show it in the status bar.

## 6. UI

### Layout

```
+--------------------------------------------------------------------------+
| ScriptHub   owner/repo @ main   [Refresh]                     [Theme] [GH]|  <- title/toolbar bar (custom, 40px)
+----------------------+---------------------------------------------------+
| [Search scripts....] |  Install\7zip.ps1  [Copy][Edit][VS Code][GitHub]
| v Install            |  [Find in file....] 2/5 [^][v]   (Ctrl+F)         |
|     7zip.ps1         |  ---------------------------------------------------
|     Notepad++.ps1    |   1  <# .SYNOPSIS ... #>
| v Network            |   2  winget install ...
|   > Cleanup          |   3  ...
|                      |
|                      |   (read-only RichTextBox, line-number gutter)
|                      |
|                      |  ---------------------------------------------------
|                      |  [ ] Run in PowerShell 7   Elevated [x]      [ > Run ]
+----------------------+---------------------------------------------------+
| 59 scripts | commit abc1234 | pwsh 7.5 | Elevated: No          |
+--------------------------------------------------------------------------+
```

- **Left pane**: `TreeView` of folders/files; folders first, alphabetical; resizable `GridSplitter` (default 300 px, min 200); persisted width. Icons: simple vector glyphs via `Segoe Fluent Icons` / `Segoe MDL2 Assets` (fallback to plain text if font missing). File-type glyph or color per extension.
- **Two searches, both in v1**:
  - **Tree search** (box above the tree, `Ctrl+Shift+F` focuses it): filters the tree live on file name, path and `.SYNOPSIS` (case-insensitive substring; matching folders auto-expand; non-matching nodes hidden; clear button; `Esc` clears). Optional toggle "Search file contents" turns it into a repo-wide grep over the extracted tree (results are the files containing the text, with match count; debounce 250 ms; run on a background runspace).
  - **Find in file** (bar at the top of the code pane, `Ctrl+F` opens it, `Esc` closes): highlights every match in the current document with a background color (Dark+ find-match `#515C6A`, current match `#A8AC94` outline), shows "n of m", `Enter`/`F3` = next, `Shift+Enter`/`Shift+F3` = previous, options: match case, whole word, regex. Works on the rendered code view and (in read-only mode) the Markdown source view. Match highlighting is layered over syntax colors (use a `TextRange` background brush, don't rebuild runs). When the tree content search is active and the user opens a result, pre-fill Find in file with the same term and jump to the first match.
- **Right pane**: header with relative path, file size, and the script's `.SYNOPSIS` if present (parsed from comment-based help). Below it the code viewer.
- **Run button** bottom-right, accent colored, disabled unless a runnable file (`.ps1`) is selected. Other file types (`.md`, `.sh`, `.xml`, `.json`) are viewable only.
- **Markdown files** open in **Source** view by default (syntax-highlighted code, same viewer as scripts) with a **[Source | Preview]** segmented toggle in the viewer toolbar. Preview renders a `FlowDocument` built natively (no dependencies): headings H1-H6, paragraphs, bold/italic/inline code, fenced code blocks (highlighted with the same tokenizer by fence language, e.g. ```powershell), bullet/numbered/nested lists, task lists, block quotes, tables, horizontal rules, links (open in default browser after confirming the URL), images shown as alt text/link unless a relative image exists in the extracted tree. Use a small purpose-built parser (line-based block pass + regex inline pass) rather than a full CommonMark implementation; unsupported syntax falls back to plain text. Remember the last chosen mode per session (a setting "Open Markdown in: Source / Preview"). Edit mode and Find in file apply to Source view only (the toggle switches to Source when Edit is pressed). Fenced code blocks in Preview get their own small [Copy] button.
- **Favorites and Recent**: virtual folders pinned at the top of the tree (see 16.2). Star toggle on each file.
- **Badges**: small icons on tree rows and pills in the right-pane header (see 16.1).
- **Parameter form**: appears above the Run bar when the selected script has a `param()` block (see 16.1a).
- **Banners** (thin strip under the toolbar, dismissible): offline/cached copy, integrity mismatch, update available.
- **Status bar**: script count, ref/SHA, ScriptHub version, PowerShell edition/version, whether GUI is elevated, integrity status of the selected file.
- Remembers window size/position, splitter width, theme, and last selected file in `$env:LOCALAPPDATA\ScriptHub\settings.json` (in OOBE, `defaultuser0` has a profile path; fall back to `$env:TEMP` if not writable).

### Look and feel

- Reference theme: **VS Code Dark+**.
  - Background `#1E1E1E`, sidebar `#252526`, title/toolbar `#323233`/`#3C3C3C`, border `#3E3E42`, text `#D4D4D4`, muted text `#858585`, selection `#094771`, hover `#2A2D2E`, accent `#0E639C` (hover `#1177BB`), focus ring `#007FD4`.
- Light theme: VS Code Light+ equivalents (`#FFFFFF`, `#F3F3F3`, accent `#007ACC`).
- Implement with a `ResourceDictionary` per theme using `DynamicResource` brushes so the toggle swaps live without rebuilding the window.
- WPF's default control templates ignore theme colors, so **custom `ControlTemplate`s are required** for: `Window` chrome, `TreeView`/`TreeViewItem` (with expander arrow), `Button`, `TextBox`, `ScrollBar` (thin, dark, rounded thumb), `ToggleButton`/`CheckBox`, `ToolTip`, `ContextMenu`, `ComboBox` if used.
- Window chrome: use `WindowChrome` for a custom dark title bar with rounded corners, or keep the native frame and call `DwmSetWindowAttribute` (`DWMWA_USE_IMMERSIVE_DARK_MODE` = 20; Win11 optional `DWMWA_SYSTEMBACKDROP_TYPE` = 38 for Mica, `DWMWA_WINDOW_CORNER_PREFERENCE` = 33). Simplest robust choice: native frame + DWM dark mode attribute (falls back gracefully on Win10).
- Fonts: code in `Cascadia Code`/`Cascadia Mono` -> `Consolas` fallback, 13 px; UI in `Segoe UI Variable`/`Segoe UI`.
- Respect DPI (per-monitor aware; `UseLayoutRounding="True"`, `TextOptions.TextFormattingMode="Display"` for crisp text).
- Keyboard: Up/Down in tree, `Enter` = open, `F5` = refresh, `Ctrl+C` copy selection (or whole file if none), `Ctrl+E` toggle edit, `Ctrl+Enter` run (with confirmation), `Esc` clears search.
- Accessibility: AutomationProperties.Name on all controls; contrast-compliant colors; focus visible.

## 7. Run behavior

- Run launches the script in a **new, visible, interactive PowerShell window**, elevated when the script asks for admin or the user ticks the box.
  - Start the child with a single, explicitly quoted argument string (see 3.1 on `-ArgumentList`): `Start-Process -FilePath <pwsh.exe|powershell.exe> -Verb RunAs -ArgumentList '-NoProfile -ExecutionPolicy Bypass -NoExit -File "<tempfile>"'` (omit `-Verb RunAs` when already elevated/SYSTEM).
  - Prefer `pwsh.exe` if found (`Get-Command pwsh`), else `powershell.exe`. Toggle in the Run bar: "Run in: PowerShell 7 / Windows PowerShell 5.1" (disable unavailable options; remember last choice). Some scripts need 5.1 (e.g., `#Requires -Version 5.1`, Windows-only modules); if the script has `#Requires -PSEdition Desktop`, preselect 5.1.
  - `-NoExit` so the tech can read the output; window title set to the script name.
  - If the GUI is already elevated, skip `-Verb RunAs` (and avoid a second UAC prompt). Checkbox "Run elevated" (default off, on for scripts that ask for admin); if the user cancels UAC (`Win32Exception` 1223), show a non-fatal toast "Run cancelled".
- Run always executes **what the user sees**: write the current buffer (original or edited) to `$env:TEMP\ScriptHub\run\<guid>\<original filename>` (UTF-8 with BOM for 5.1 compatibility) and run that file. Working directory = that temp folder; also set `$env:SCRIPTHUB_REPO_ROOT` so scripts can find sibling files if they need them.
- Scripts that dot-source or reference sibling files (e.g., `supportFiles/`) should keep working: do **not** copy a lone file; run from the extracted tree for unmodified scripts, and only use the temp copy when edited.
- **Confirmation dialog** before every run (themed, shows script name, ref/SHA, "Edited: Yes/No", elevated Y/N, with "Don't ask again for this session" checkbox).
- Mark-of-the-web: files extracted from a downloaded zip may carry Zone.Identifier; `-ExecutionPolicy Bypass` on the child handles it, and also run `Unblock-File` on the extracted tree.
- No output capture in the GUI (decision: separate interactive window). Leave a hook for an embedded output pane later.
- Parameters from the form (16.1a) are passed via a generated wrapper script, never by string-concatenating a command line.
- Log each run as a JSON line (timestamp, script path, ref/SHA, SHA256 of what ran, edited flag, parameter names (not values), elevated, shell, user) to `%LOCALAPPDATA%\ScriptHub\history.jsonl`. This feeds the Recent list (16.2).

## 8. Code viewer and syntax highlighting

### Control
- WPF `RichTextBox` containing a `FlowDocument` with a single `Paragraph` per line (or a single paragraph with `Run`s and `LineBreak`s); `IsReadOnly = $true` by default; `IsDocumentEnabled=$false`, no wrap (`PageWidth` large) with horizontal scroll; `AcceptsTab=$true` in edit mode.
- **Line-number gutter**: separate `TextBlock`/`ItemsControl` synced to the scroll offset, or per-line `InlineUIContainer`. A synced gutter is cheaper and avoids selecting line numbers on copy.
- Current-line highlight optional.

### Read-only by default, explicit Edit mode
- Toolbar button **[Edit]** toggles `IsReadOnly`. When on: banner/accent border "Editing - changes are not saved to the repo", button text becomes **[Revert]** (restores original text) and the status shows "Modified". Selecting another file while modified prompts to discard. Run uses the edited text (see 7).
- Tab/Shift+Tab indent; no autocomplete.

### Tokenizing (native, zero dependencies)
- **PowerShell**: use `[System.Management.Automation.Language.Parser]::ParseInput($text, [ref]$tokens, [ref]$errors)` (preferred; works in 5.1 and 7, gives `TokenFlags` such as `CommandName`, `Keyword`, `TypeName`, `MemberName`, `StatementDoesntSupportAttributes`, `Operator`). `[System.Management.Automation.PSParser]::Tokenize` is the legacy alternative but is less precise. Fallback to plain text if parse throws.
- **Token -> Dark+ color map** (extent offsets from the tokens; apply as `Run`s):

| Kind | Color |
|---|---|
| Comment / block comment / help keywords inside `<# #>` | `#6A9955` |
| Keyword (`if`, `foreach`, `function`, `param`, `try`...) | `#C586C0` |
| Variable (`$x`, `$env:`, `@splat`) | `#9CDCFE` |
| String (single, double, here-string) | `#CE9178` |
| Number | `#B5CEA8` |
| Command / cmdlet name (`TokenFlags.CommandName`) | `#DCDCAA` |
| Parameter (`-Force`) | `#9CDCFE` or `#569CD6` |
| Type literal `[string]` | `#4EC9B0` |
| Member name | `#DCDCAA` |
| Operator, punctuation | `#D4D4D4` |
- **Other file types** via small regex-based highlighters (single ordered regex of alternations, one pass):
  - `.xml`/`.config`: tags `#569CD6`, attributes `#9CDCFE`, values `#CE9178`, comments `#6A9955`.
  - `.json`: keys `#9CDCFE`, strings `#CE9178`, numbers `#B5CEA8`, literals `#569CD6`.
  - `.sh`: comments, strings, keywords, variables.
  - `.md`: headings, code fences, bold/italics (just colors; no rendering).
  - Unknown: plain text.
- Light theme uses the VS Code Light+ palette (`#008000` comments, `#AF00DB` keywords, `#001080` vars, `#A31515` strings, `#098658` numbers, `#795E26` commands, `#267F99` types).
- **Performance**: build `Run`s by token extents (don't call per-character APIs); batch by creating the `FlowDocument` off the live tree and assigning once; cap highlighting at about 300 KB (above that show plain text with a notice); tokenize on a background runspace/`Dispatcher.BeginInvoke` so tree selection stays responsive; cache highlighted documents per file.
- Pitfall: `RichTextBox` editing re-flows; in edit mode re-highlight on idle after a 300 ms debounce, preserving caret position (`TextPointer` offsets), or simply stop highlighting while editing (acceptable v1).

### Toolbar actions above the viewer
- **Copy**: copies the full text (original or edited) to the clipboard, toast "Copied".
- **Open in VS Code**: `code <tempfile>` if `code` on PATH (try `code-insiders`); otherwise hide/disable.
- **Open on GitHub**: `https://github.com/{owner}/{repo}/blob/{ref}/{path}`; browser via `Start-Process`.
- Context menu on tree: Copy path, Copy raw URL, Open containing folder (extracted copy).

## 9. Optional repo manifest: `scripthub.json`

Lets a repo owner configure how the tool presents their repo without the end user passing parameters.

```json
{
  "title": "My Scripts",
  "path": "scripts",
  "include": ["*.ps1", "*.md"],
  "exclude": ["**/draft/**"],
  "defaultShell": "pwsh",
  "elevate": true,
  "confirmBeforeRun": true,
  "folders": {
    "Install": { "icon": "\uE896", "description": "Install apps with WinGet" }
  }
}
```
Also support per-script metadata from comment-based help (`.SYNOPSIS`, `.DESCRIPTION`, `.NOTES`) with no extra files needed, and optionally a custom header keyword like `# scripthub: requires=pwsh7; elevate=false`.

## 10. Security considerations

- The tool executes arbitrary remote code with admin rights by design, so be explicit:
  - Always show the code before running; confirmation dialog on run; show the ref/SHA and "Edited" flag.
  - Support `-Ref <commit SHA>` pinning and display a warning banner when running from a moving branch (`main`) if `-RequireTag`/pinning is enabled.
  - Never auto-run on launch. No telemetry. HTTPS only; validate that downloaded zip is from `github.com`/`codeload.github.com`.
  - Token handling: never log; keep in memory only; use `SecureString` or `[pscredential]` where practical.
  - Prevent zip-slip: verify every extracted entry path stays under the target root (see 3.1; don't rely on `Expand-Archive`/`ExtractToDirectory` alone on 5.1).
  - Sanitize file names when writing temp copies.
  - Integrity verification, update check and offline cache behaviors are in 16.
- Document that the community user is responsible for trusting the repo they point it at, and that anyone who can push to the repo can run code on every machine that uses the launcher (recommend branch protection, required reviews, and pinning to tags/SHAs).

## 11. Architecture / project layout

```
ScriptHub/                     # repo root
  README.md                    # see 17.3
  CHANGELOG.md                 # see 17.2
  LICENSE
  SECURITY.md
  CONTRIBUTING.md
  docs/                        # scripthub.json reference, authoring scripts (metadata, params), launchers.md, manual-test-checklist.md
  launcher/launcher.ps1        # launcher template (section 4/12)
  build/New-ScriptHubVersion.ps1   # computes YY.M.D.N, updates manifest + CHANGELOG (17.1)
  src/ScriptHub/               # the module (what gets published)
    ScriptHub.psd1
    ScriptHub.psm1
    Public/Start-ScriptHub.ps1
    Private/
      Get-RepoArchive.ps1        # download + extract + cache (offline cache, 16.3)
      Get-ScriptTree.ps1         # folder -> tree model (nodes: Name, Path, IsFolder, Children, Badges)
      ConvertTo-HighlightedDocument.ps1   # text + extension -> FlowDocument
      Get-ScriptMetadata.ps1     # AST: #Requires, param() block, .SYNOPSIS, scripthub header
      New-ParameterForm.ps1      # param metadata -> WPF controls + values
      Invoke-ScriptRun.ps1       # temp copy/wrapper, shell selection, elevation, history
      Test-ScriptIntegrity.ps1   # SHA256 vs scripthub.hashes.json
      Get-UpdateInfo.ps1         # update check
      Settings.ps1               # load/save settings.json (favorites, recents, theme...)
      Theme.ps1                  # theme switching, DWM dark title bar P/Invoke
    UI/
      MainWindow.xaml
      Themes/Dark.xaml
      Themes/Light.xaml
      Styles/Controls.xaml       # ControlTemplates
  tests/                       # Pester: tree building, tokenizer mapping, metadata/param parsing, run-arg building, integrity, version compare (no UI); tests/fixtures/sample-scripts
  bootstrap.ps1                # generic bootstrap
  .github/workflows/ci.yml     # PSScriptAnalyzer + Pester on PR/push (from day one)
  .github/workflows/publish.yml   # added when declared stable only (see 17.4)
```

- UI in XAML files loaded with `[Windows.Markup.XamlReader]::Load`; handlers wired by name (`FindName`). Avoid giant here-strings of XAML inside PS code.
- Long work (download, tokenizing large files) on a runspace pool with `Dispatcher.Invoke` for UI updates; or `async` with `[System.Threading.Tasks.Task]`. Keep UI thread free.
- Use a view-model-lite approach: tree nodes as `[PSCustomObject]` bound to `TreeView.ItemsSource` with `HierarchicalDataTemplate`.
- Avoid `Add-Type` with C# beyond the small DWM P/Invoke (C# 5 only, see 3.1); Add-Type compile cost is slow on first launch (compile once, guard with a type check).
- **Windows PowerShell 5.1 compatibility is mandatory and governed by 3.1** (forbidden syntax/cmdlets, encoding, JSON, web, zip, argument quoting, execution policy, ASCII launchers). Every change must pass on both `powershell.exe` 5.1 and `pwsh` 7.

## 12. Launcher template and adopting ScriptHub

ScriptHub itself contains nothing specific to any one organization or scripts repo. The project provides:
- `launcher/launcher.ps1`: the template from section 4. Anyone copies it into their own repo, sets `$Owner`, `$Repo`, `$Path` and the pinned `$HubVer`, and points a short URL (e.g. their own `scripts.<domain>`) at the raw file so `iex (irm <short-url>)` works for them.
- `scripts.learningittogether.com`: the project's own short URL, pointing at the project's own launcher (default scripts repo still to be decided, see 15).
- Docs (`docs/launchers.md`) on hosting a launcher, redirecting a domain to a raw GitHub URL, pinning a version, and rolling out an update by bumping `$HubVer`.
Anyone moving from the original OSDCloudScriptsGUI replaces its module download/copy-to-System32 step and the `#Requires -RunAsAdministrator` with this launcher (the GUI doesn't need admin; each script run elevates on demand).

## 13. Acceptance criteria

1. `iex (irm scripts.learningittogether.com)` opens the window within ~10 s on a normal connection on **each** of: Win11 + PowerShell 7, Win11 + Windows PowerShell 5.1, Win10 + Windows PowerShell 5.1, and an OOBE device/VM (Windows PowerShell 5.1, no `pwsh`, default Restricted policy, via Shift+F10). A launcher copied from the template with another owner/repo/path works the same. Every feature in this list works identically on 5.1 and 7 (no degraded mode).
2. The tree shows every folder and file of a test scripts repo (include a `tests/fixtures/sample-scripts` fixture with nested folders, names with spaces, `.ps1/.md/.sh/.xml/.json` files, an empty folder and a large file), folders first, expandable with keyboard.
3. Selecting a `.ps1` shows highlighted code, line numbers, read-only; highlight colors match Dark+ for comments, strings, keywords, variables, commands, parameters.
4. Tree search filters live (names/paths/synopsis, optional contents); Find in file highlights matches with n of m; clearing restores state.
5. Edit toggle enables typing; Revert restores; Run executes the edited text.
6. Run opens a separate elevated interactive window (UAC prompt), runs the script, stays open; cancelling UAC does not crash the GUI.
7. Dark/Light toggle swaps live, persists across launches.
8. Copy, Open in VS Code (if installed), Open on GitHub work.
9. Opens and runs under `defaultuser0` in OOBE without admin GUI session or PSGallery access.
10. No unhandled exceptions on: offline start, bad repo name, private repo without token, empty folder, 1 MB file, binary file (shown as "Binary file, not displayed").
11. Pester tests pass; PSScriptAnalyzer clean.
12. A script with a `param()` block shows a generated form (text, switch, ValidateSet dropdown); mandatory parameters block Run until filled; values reach the script correctly, including values containing quotes, spaces and `$`.
13. Badges (Admin, PS 5.1 only, PS 7+, Reboot, Read-only) appear from `#Requires`, help/`scripthub:` metadata; Run bar defaults (shell, elevation) follow them.
14. Favorites and Recent appear at the top of the tree, persist across launches, and Recent updates after a run.
15. With a `scripthub.hashes.json`, a matching file shows Verified; a mismatching file shows a blocking warning for Run (and is called out in the confirmation dialog); a file not listed shows Not listed.
16. Disconnect the network and launch: the last good copy opens with an "Offline, cached <date>" banner; with no cache, a clear error with Retry.
17. When a newer release exists, a dismissible update banner appears (checked at most once per 24 h, never blocks startup, silent on failure); `-NoUpdateCheck` suppresses it; nothing is ever auto-installed.
18. `Start-ScriptHub -LocalPath <dir> -Headless -PassThru` returns a summary object and exits without a window (used by CI).
19. README.md and CHANGELOG.md exist, are current for the version being released, and the module manifest `ModuleVersion` matches the top CHANGELOG entry and the release tag (`v` + version).
20. From the stable release on only: publishing a non-pre-release GitHub Release publishes the module to PowerShell Gallery via GitHub Action after tests pass.
21. Windows PowerShell 5.1 gates: PSScriptAnalyzer `PSUseCompatible*` (5.1 profile) reports nothing; Pester passes in both `powershell.exe` and `pwsh`; non-ASCII content (UTF-8 scripts with accents/emoji in comments, file names with spaces and unicode) displays correctly and a script containing it runs correctly from the temp copy on 5.1; values with quotes/spaces/`$` pass through the wrapper on 5.1; no UAC attempt is made when running as SYSTEM or already elevated; with `pwsh` absent the PowerShell 7 option is disabled and nothing errors.

## 14. Implementation phases

Every phase ends with: it launches against `-LocalPath` (or GitHub once phase 4 is done) **on both Windows PowerShell 5.1 and PowerShell 7**, tests pass under both, `CHANGELOG.md` has an entry under `[Unreleased]`, and README is updated for anything user-visible. Versions are `YY.M.D.N` (see 17.1); phases 1-4 releases are labeled Alpha, phases 5-6 Beta, then Stable. Develop and debug primarily in `powershell.exe` 5.1, since anything that works there almost always works in 7 (the reverse is not true).

1. **Skeleton** (Alpha): repo scaffold (README, CHANGELOG, LICENSE, ci.yml), module + `Start-ScriptHub -LocalPath`, `-Headless`, XAML window, themes, tree from a local folder.
2. **Viewer** (Alpha): RichTextBox, line numbers, PowerShell tokenizer highlighting, other file-type highlighters, Markdown source/preview, Copy.
3. **Run** (Alpha): temp copy/wrapper, shell/elevation selection, confirmation dialog, history log, script metadata parsing + badges, parameter form.
4. **GitHub source** (Alpha): zip download, ref pinning, private token, error states, offline cache, integrity verification, update notice, launcher template + generic bootstrap, `scripts.learningittogether.com` redirect.
5. **Polish** (Beta): tree search + Find in file, Favorites/Recent, edit/revert, light theme + toggle, settings persistence, DWM dark title bar, keyboard shortcuts, VS Code/GitHub links.
6. **Hardening** (Beta): full manual test pass on Win10, Win11, PowerShell 5.1 and 7, and an OOBE VM (Shift+F10 console, no network then Wi-Fi, Restricted policy, SYSTEM and defaultuser0); fix issues; docs complete; try the launcher template against a second, unrelated scripts repo.
7. **Stable**: add `publish.yml`, publish to PSGallery, announce.
8. **Update from the window**: the Update window (copies the commands) is in 1.0.0. Running them from ScriptHub itself is still open; design in 16.7.

## 15. Open questions to settle early

- Decided: name is ScriptHub (unused on PSGallery as of 2026-12-24; re-check the GitHub repo name; optionally claim the PSGallery name early with an Alpha release, noting that releases published to the Gallery can't be removed, only unlisted).
- Decided: OOBE uses the GitHub zip route; PSGallery is an alternative for everyone else.
- Decided: tree search (names, optional contents) plus Find in file; Markdown opens in Source with a Preview toggle.
- Decided: v1 includes parameter forms, metadata badges, favorites/recent, integrity verification, offline cache, headless mode, update notice.
- Decided: date-based versions `YY.M.D.N`; Alpha/Beta/Stable is a maturity label, not part of the version.
- Still open: GitHub owner/org for the ScriptHub repo; which scripts `scripts.learningittogether.com` opens by default (your personal scripts repo, or a demo repo); whether Alpha/Beta builds are also pushed to PSGallery (default: no, GitHub pre-releases only).
- Whether to add an embedded output pane later (would change Run to capture streams).

## 16. Feature details (all in the first stable release)

### 16.1 Script metadata and badges
Parse each `.ps1` with `Parser.ParseFile` (cache results per file; do it lazily for the selected file, and in the background for the whole tree to draw badges). Sources, in order of precedence (later overrides earlier): `#Requires` statements, comment-based help, a `# scripthub:` header line, then `scripthub.json` per-file overrides.

| Badge | Derived from |
|---|---|
| Admin | `#Requires -RunAsAdministrator`, or `scripthub: elevate=true` |
| PS 5.1 only | `#Requires -PSEdition Desktop` / `-Version 5.1`, or `scripthub: shell=powershell` |
| PS 7+ | `#Requires -Version 7`, or `scripthub: shell=pwsh` |
| Reboot | `scripthub: tags=reboot` or `.NOTES` containing "reboot required" |
| Read-only | `scripthub: tags=readonly` (script only reports, changes nothing) |
| Custom tags | any other `tags=` value shown as a pill |

Example header: `# scripthub: tags=reboot,admin; shell=pwsh`. Badges show as small icons on tree rows (tooltip text) and as pills in the right-pane header, next to the `.SYNOPSIS`. They also preselect the Run bar defaults (shell, elevation). The tree search can filter by badge (e.g. type `tag:readonly`). Unknown/invalid header values are ignored, never fatal.

#### 16.1a Parameter form
If the script has a top-level `param()` block, show a compact form above the Run bar (collapsible, remembers last values per script for the session):
- `[switch]` -> toggle; `[bool]` -> toggle; `[string]` -> TextBox; `[int]`/`[double]` -> TextBox with numeric validation; `[ValidateSet(...)]` or enum type -> ComboBox; `[string[]]` -> multi-line TextBox (one item per line); `[datetime]` -> DatePicker.
- `[SecureString]` / `[pscredential]` / unsupported types: no control; show "Will prompt in the run window".
- `[Parameter(Mandatory)]`: marked with `*`; Run is disabled until filled. Default values shown as placeholder text; empty optional fields are not passed.
- `.PARAMETER` help or `HelpMessage` becomes the tooltip. Parameter sets: show a ComboBox to choose the set and only the relevant controls.
- Pass values through a generated wrapper, not string-concatenated arguments: write `params.json` (typed values) and a small `run.ps1` that loads it, builds a hashtable, and calls `& '<script>' @params`. This avoids quoting/injection bugs for values containing quotes, spaces, `$`, etc. The confirmation dialog lists the parameter names and values being passed (values of SecureString are never shown or stored).
- Scripts with no `param()` block show no form.

### 16.2 Favorites and Recent
- Star toggle on each file (and `Ctrl+D`). Favorites and "Recent (last 10 runs)" are virtual folders at the top of the tree; Recent comes from `history.jsonl`; both are keyed by `owner/repo` + relative path so they survive ref changes (entries for files that no longer exist are hidden, not deleted).
- Stored in `settings.json` (favorites) and `history.jsonl` (runs). Context menu: Remove from Recent, Clear history.

### 16.3 Offline cache
- Keep the last good extraction at `%LOCALAPPDATA%\ScriptHub\cache\<owner>-<repo>\<ref>\` with `cache.json` (downloadedAt, resolved commit SHA, ScriptHub version). Fall back to `$env:TEMP` if the profile path isn't writable (OOBE). Keep at most the 3 most recent refs per repo.
- Startup flow: try download -> on success replace the cache; on failure (no network, DNS, rate limit, 5xx) and a cache exists -> open it with a banner "Offline: showing cached copy from <date> (<sha>). [Retry]"; with no cache -> error panel with the reason and Retry (and a note to connect to Wi-Fi in OOBE).
- Running a script from the cache is allowed; the confirmation dialog states "Cached copy from <date>".
- `Clear-ScriptHubCache` and a "Clear cache" menu item remove it.

### 16.4 Integrity verification
- Optional `scripthub.hashes.json` at the repo root (or at `-Path`): `{ "generated": "...", "algorithm": "SHA256", "files": { "Install/7zip.ps1": "<hex>" } }`.
- On selection, compute SHA256 of the original file and compare: **Verified** (green check), **Mismatch** (red; Run is blocked with an explicit "Run anyway" override that is recorded in history), **Not listed** (gray). Edited text is reported as **Modified** and is not compared. Status shows in the header and status bar; SHA256 is shown in the confirmation dialog.
- `Update-ScriptHubHashes -Path <dir>` regenerates the file; include a ready-made GitHub Action snippet in docs that fails CI if the file is stale.
- Also supports `scripthub.json`: `"integrity": { "requirePinnedRef": true, "requireHashes": true }` which blocks Run on a moving branch ref or unlisted files. Note in docs: hashes protect against tampering in transit/cache, and against a file changing without the hash file changing; they don't protect against a malicious committer who also updates the hash file, so pin the ref (tag/SHA) and protect the branch.

### 16.5 Update notice
- On launch, in the background (3 s timeout, never delays or blocks startup), call `GET https://api.github.com/repos/<you>/ScriptHub/releases` and compare the newest release tag (`v26.12.24.2`) with the running module version using `[version]` comparison (date-based versions sort naturally). Releases flagged as GitHub pre-releases (Alpha/Beta) are only offered to users who are themselves running an Alpha/Beta build (the module knows its maturity from the manifest); stable users only see stable releases.
- An installed copy also asks the PowerShell Gallery for that version (one request, only when GitHub has a newer one), and is only offered versions that are there and not unlisted. If one is missing, it looks again after an hour.
- Check at most once per 24 hours (store `lastUpdateCheck` and `lastSeenVersion` in `settings.json`); any failure is silent.
- Show a dismissible banner: "ScriptHub 26.12.24.2 is available (you have 26.12.24.1). [Release notes] [Skip this version]". Release notes opens the GitHub release page. Text adapts to how it was launched: launcher-pinned -> "Update `$HubVer` in your launcher"; Gallery install -> an **Update...** button. It opens a small window with the commands (`Update-Module`, or `Install-Module` for a copy that did not come from `Install-Module`; optionally `Uninstall-Module` for older versions; then the same `Start-ScriptHub`) and copies them.
- Never downloads or installs anything. No telemetry. Disabled by `-NoUpdateCheck` or `SCRIPTHUB_NO_UPDATE_CHECK=1`.

### 16.6 Headless mode
- `Start-ScriptHub -LocalPath <dir> -Headless [-PassThru]` loads the module logic without WPF: builds the tree, parses scripts (tokens, metadata, param blocks), verifies hashes, and returns an object (file count, folder count, parse errors, badge summary, integrity results). Exit code/`$?` reflects errors. Used by CI and by Claude Code to verify changes without a display. Core logic (Private functions) must not reference WPF types so it can be unit-tested.

### 16.7 Update from the window (phase 8, not in the first stable release)
> **Changed 2026-12-30:** the Update window of 16.5 shows and copies the commands instead, using only `Install-Module`,
> `Update-Module` and `Uninstall-Module`. The rest of this section is only needed if ScriptHub is to run them itself.

Extends 16.5, which until then only informs. Nothing is installed or removed without a click.
- **Offer**: an Update button on the existing banner, next to Release notes and Skip this version. No prompt at startup. Gallery installs only: launchers with a blank `$HubVer` already get the newest release, and a pinned one is a deliberate choice.
- **Check the Gallery, not only GitHub**: a GitHub Release exists before `publish.yml` is approved, so show the button only once the Gallery has that version. The rules of 16.5 stay: once per 24 h, in the background, silent on failure, pre-releases only for pre-release users, off with `-NoUpdateCheck`.
- **Install**: after a confirmation showing both versions, install the exact version from PSGallery, side by side, in a separate process. Use the tool that is available (PSResourceGet, else PowerShellGet) and the same scope as the current copy. No elevation: for an AllUsers install, show the command to run as admin. Don't change the user's repository trust or execution policy. On failure, keep the current version and show the error with the command to copy.
- **Restart**: the open window keeps running the old version. Offer "Restart ScriptHub" with the same arguments; ask first when there are unsaved edits.
- **Remove older versions**: only after the new version has started successfully, so a bad release can be rolled back. Then ask once: "Remove ScriptHub 1.0.0?" with a "Don't ask, always remove" option (off by default). Remove only ScriptHub, only versions older than the running one, only from the same modules folder, and only copies installed from the Gallery (never a git checkout). Skip a version another process is using, and retry at the next start. PowerShell 7 and 5.1 have separate per-user module folders: handle the current one only.
- **Tests**: a local folder repository, as in `build/Publish-ScriptHub.ps1`; both shells; both scopes; offline; a file in use; a modules folder in OneDrive.

## 17. Versioning, releases, and documentation

> **Changed 2026-12-28:** versions are now SemVer (`1.0.0-beta1`, then `1.0.0`), Betas are published to the PowerShell
> Gallery as pre-releases, and `publish.yml` runs for every published GitHub Release. This replaces the date-based
> scheme in 17.1, the "Stable only" rules in 13 (item 20), 14, 15 and 17.4, and the version examples elsewhere in this
> document. Reasons: a Gallery pre-release label needs a three-part version, and a Gallery package can't sensibly go
> from `26.x` down to `1.x` later. See CONTRIBUTING.md for the current release steps.

### 17.1 Versioning (date-based, like OSDCloud)
- Version format `YY.M.D.N`: two-digit year, month, day (no zero padding), and N = the release number for that day starting at 1. Examples: `26.12.24.1`, then a second release the same day is `26.12.24.2`. This is a valid .NET/PowerShell `[version]` (four integer parts), so `ModuleVersion = '26.12.24.1'` in the manifest, and versions sort correctly with `[version]` comparison and in the PowerShell Gallery.
- Git tag and GitHub Release name: `v26.12.24.1`. Launcher `$HubVer` pins to the tag. Use the UTC date so CI and local runs agree; document this.
- Automate it: a `build/New-ScriptHubVersion.ps1` (also used by `release.yml` via `workflow_dispatch`) computes today's `YY.M.D` and the next N by looking at existing `v*` tags, updates `ModuleVersion` in the manifest, and moves the CHANGELOG `[Unreleased]` section to the new version heading. Nobody types a version by hand.
- **No SemVer pre-release suffix.** PowerShellGet only allows a `Prerelease` label (`-alpha1`) on three-part versions (`A.B.C`), which conflicts with four-part date versions. So Alpha/Beta/Stable is a *maturity label*, not part of the version: GitHub Releases for Alpha/Beta are flagged "pre-release", the README badge says Alpha/Beta/Stable, and the manifest `PrivateData.PSData.Tags` includes `Alpha` or `Beta` (removed when stable). The module exposes the maturity (e.g. in the status bar and update check).
- Alpha/Beta builds are **not** published to PowerShell Gallery (open question in 15). The first Stable release is the first one published there.
- Each release: run the version script, tag, create a GitHub Release with the module zip attached and the CHANGELOG section as release notes. Launchers (anyone's, including the project's own) pin to these tags.

### 17.2 CHANGELOG.md
- [Keep a Changelog](https://keepachangelog.com) format with date-based versions: `## [Unreleased]`, then `## [26.12.24.1] - 2026-12-24`, sections Added / Changed / Deprecated / Removed / Fixed / Security, link references at the bottom (`[Unreleased]: .../compare/v26.12.24.1...HEAD`).
- Updated in every PR/phase (a CI check or checklist item in the PR template). The version heading must match the manifest version. The update-notice banner and GitHub Release notes use these sections.

### 17.3 README.md (create in phase 1, keep current)
Sections: what it is + screenshot/GIF; status badge (alpha/beta/stable) and CI badge; requirements (Windows 10/11, PowerShell 7 recommended, 5.1 supported, no admin to launch); Quick start (Gallery install once stable; GitHub-zip launcher for OOBE/no-install, including the `scripts.learningittogether.com` entry point); How to point it at your own repo (parameters table, `scripthub.json`); Authoring scripts for ScriptHub (`#Requires`, comment-based help, `param()` forms, `# scripthub:` header, tags/badges); Features (viewer, search, Markdown preview, edit mode, run, favorites/recent, offline cache, integrity, update notice); Keyboard shortcuts; Security model and trust warning (link to SECURITY.md); Troubleshooting (execution policy, STA, offline, UAC cancelled, pwsh missing); Contributing; Credits (inspired by OSDeploy/OSDCloudScriptsGUI by David Segura); License. Long reference material (full `scripthub.json` schema, hashes file, launcher recipes, CI snippet for hash verification) goes under `docs/` and is linked from the README.

### 17.4 GitHub Actions
- `ci.yml` (from day one, `windows-latest`): PSScriptAnalyzer with the checked-in settings (including the `PSUseCompatible*` rules targeting Windows PowerShell 5.1, which fail the build on PS7-only syntax/cmdlets), Pester run in **both** `powershell.exe` (5.1) and `pwsh` as a required matrix (a failure on either blocks merge), the `-Headless` smoke test in both, a check that `launcher/*.ps1` and `bootstrap.ps1` are pure ASCII with no BOM, and CHANGELOG/manifest version consistency. Triggers: push and pull_request.
- `publish.yml` (**added only when the project is declared stable**; not present before): triggers on `release: types: [released]` (fires for published non-pre-release GitHub Releases only); runs the CI steps, builds the module folder from `src/ScriptHub`, runs `Publish-Module -Path ... -NuGetApiKey ${{ secrets.PSGALLERY_API_KEY }}` (key stored as a repo secret, scoped to this package only, with expiry reminders), then attaches the zip to the GitHub Release. Use the `release` environment with required reviewer approval for the publish job. Verify the tag matches the manifest `ModuleVersion` and that `Alpha`/`Beta` tags are gone before publishing.
- `release.yml` (optional from phase 1): `workflow_dispatch` that runs the version script (17.1), commits the manifest/CHANGELOG change, tags `vYY.M.D.N`, zips the module, and creates the GitHub Release (pre-release flag while maturity is Alpha/Beta) using the CHANGELOG section as the notes. This is what the launcher downloads.
- Repo hygiene: branch protection on `main`, required CI, issue/PR templates, Dependabot for Actions.

## 18. Project hygiene (community repo)

- **Licence and credits**: MIT `LICENSE`. README credits OSDeploy/OSDCloudScriptsGUI (David Segura) as inspiration; if any of his code is ever copied, preserve his licence/attribution (a clean-room rewrite needs none, but the credit stays).
- **Docs**: `README.md` with a screenshot or GIF (17.3), `CHANGELOG.md` (17.2), `CONTRIBUTING.md` (dev setup, how to run `-LocalPath` and `-Headless`, tests, code style, PR checklist including CHANGELOG entry), `SECURITY.md` (trust model: the tool runs remote code as admin on purpose; how to report vulnerabilities privately; supported versions = latest release), `CODE_OF_CONDUCT.md`, issue templates (bug with environment details: Windows build, PowerShell version, launch method, OOBE or not) and a PR template.
- **Branding**: a window/taskbar icon (`.ico`, multiple sizes; also used for the README and a social preview image) and a short product name in the title bar. Repo name `ScriptHub` (confirm it's free on GitHub), description and topics (`powershell`, `wpf`, `scripts`, `gui`, `windows`, `powershell-module`).
- **Versioning and releases**: date-based `YY.M.D.N` tags, GitHub Releases, CHANGELOG (17.1, 17.2). Launchers pin to tags.
- **Quality gates**: Pester tests for the tree builder, tokenizer-to-color mapping, metadata/param-block parsing, wrapper/run-argument building, integrity check, `[version]` comparison and update-check logic; PSScriptAnalyzer clean (settings file checked in); the `-Headless` smoke test; all run in CI on PRs and on both PowerShell 7 and 5.1 (17.4). A manual UI test checklist (`docs/manual-test-checklist.md`) covers what CI can't: themes, DPI scaling, UAC cancel, OOBE.
- **Signing (optional, later)**: Authenticode-sign the module/scripts (code-signing certificate, e.g. via Azure Trusted Signing or a purchased cert) so it passes AllSigned/stricter execution policies and shows a verified publisher; document that unsigned use relies on process-scope `-ExecutionPolicy Bypass`. Not required for Alpha/Beta.

## 19. Risks and mitigations

| Risk | Mitigation |
|---|---|
| WPF is Windows-only, and WPF has threading quirks in PowerShell (STA, dispatcher, runspaces), which differ slightly between .NET Framework (5.1) and .NET (7) | Phase 1 must deliver a working skeleton (window, theme, tree from `-LocalPath`) on both 5.1 and 7 before anything else; relaunch with `-STA` when needed; keep all non-UI logic WPF-free so it's testable headless; do background work in runspaces and marshal with the Dispatcher |
| RichTextBox is slow with large documents | Cap syntax highlighting at about 300 KB (plain text with a notice above that), cache highlighted documents, tokenize off the UI thread, build the `FlowDocument` off-tree and assign once (8) |
| OOBE is the least predictable environment (no profile, no `pwsh`, no network at first, no PSGallery/NuGet) | GitHub-zip launcher path only; settings/cache fall back to `$env:TEMP`; offline cache; test on a real device or VM at OOBE before announcing a stable release (Phase 6) |
| Running remote code as admin is dangerous by design | Show code before running, confirmation dialog, pinned refs, integrity hashes, update notice only informs, security docs (10, 16.4, 18) |
| Custom WPF control templates are large and easy to get subtly wrong (focus, keyboard, high contrast) | Build them once in `Styles/Controls.xaml`, test keyboard navigation and Light/Dark, respect system High Contrast (fall back to system colors) |
| GitHub API rate limits (60/hour unauthenticated) | Use the zip download (not the API) for content; the update check runs at most once per 24 h and fails silently; optional token |
| PowerShell Gallery name or API key problems | Re-check the name before the first publish; scope the API key to this package, store as a repo secret, add an expiry reminder |
| Windows PowerShell 5.1 vs 7 differences break the app (especially in OOBE, which only has 5.1) | 5.1 is a hard requirement (3.1): write for 5.1 first, PSScriptAnalyzer `PSUseCompatible*` rules in CI, Pester matrix on both, explicit UTF-8 I/O, `-UseBasicParsing`, TLS 1.2, quoted process arguments, ASCII launchers, and a mandatory OOBE VM test before every Beta/Stable release |
