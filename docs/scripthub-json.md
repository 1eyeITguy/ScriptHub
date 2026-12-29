# Repo configuration: `scripthub.json` and `scripthub.hashes.json`

Both files are optional. Put them at the root of your scripts repo.

## `scripthub.json`

```json
{
  "title": "Contoso IT scripts",
  "path": "scripts",
  "include": ["*.ps1", "*.md"],
  "exclude": ["**/draft/**", "old-*"],
  "defaultShell": "pwsh",
  "elevate": false,
  "confirmBeforeRun": true,
  "integrity": {
    "requirePinnedRef": false,
    "requireHashes": false
  },
  "folders": {
    "Install": { "icon": "E896", "description": "Installs common apps" },
    "Network/Cleanup": { "icon": "E74D", "description": "Resets network settings" }
  }
}
```

| Key | Type | Default | Meaning |
|---|---|---|---|
| `title` | string | `owner/repo` | Shown in the toolbar and the window title |
| `path` | string | repo root | Folder to show as the tree root. `Start-ScriptHub -Path` overrides it. Must stay inside the repo |
| `include` | string[] | `*.ps1, *.md, *.sh, *.xml, *.json` | File name globs to show. `-Include` overrides it |
| `exclude` | string[] | none | Globs matched against the path relative to the tree root, with `/` separators. `**/draft/**` hides every `draft` folder; `old-*` hides top-level items starting with `old-`; `Tools/*.ps1` hides the scripts in `Tools` and below (`*` also matches `/`) |
| `defaultShell` | `pwsh` / `powershell` | PowerShell 7 when installed | Preselected shell for scripts that don't ask for one (a script's `#Requires` or `# scripthub: shell=` wins) |
| `elevate` | bool | `false` | `true` preselects "Run elevated" for scripts that don't say. A script's own `#Requires -RunAsAdministrator`, `# scripthub: elevate=` or `tags=admin` wins |
| `confirmBeforeRun` | bool | `true` | `false` skips the run confirmation. It still appears for a hash mismatch |
| `integrity.requirePinnedRef` | bool | `false` | Run only when ScriptHub was started with `-Ref` set to a tag or full commit SHA. On a branch the tree is browsable but Run is disabled |
| `integrity.requireHashes` | bool | `false` | Run only files listed in `scripthub.hashes.json`. Edited copies can't be run |
| `folders` | object | none | Icon and description per folder. Keys are folder paths relative to the tree root (`/` or `\`, any case). `icon` is a [Segoe Fluent / MDL2 icon](https://learn.microsoft.com/windows/apps/design/style/segoe-fluent-icons-font) code (`E896`, `U+E896`, `\uE896`) or the character itself. The description shows when you hover the folder or select it |

Invalid values are ignored and listed in a banner; a broken file is ignored as a whole. Unknown keys are ignored.

## Integrity

### `scripthub.hashes.json`

Generate it with ScriptHub:

```powershell
Import-Module .\src\ScriptHub\ScriptHub.psd1            # from a clone of ScriptHub
Update-ScriptHubHashes -Path C:\src\it-scripts            # the repo root
Update-ScriptHubHashes -Path C:\src\it-scripts\scripts    # or the folder you pass to -Path
```

```json
{
  "generated": "2026-12-24T17:00:00Z",
  "algorithm": "SHA256",
  "lineEndings": "LF",
  "files": {
    "Install/7zip.ps1": "3F2A...",
    "README.md": "9C1B..."
  }
}
```

- Paths are relative to the folder the file is in. ScriptHub looks for it in the `-Path` folder first, then at
  the repo root.
- Text files are hashed with CRLF turned into LF, so the hash is the same for a Windows checkout
  (`core.autocrlf=true`), a Linux checkout and the zip GitHub serves. Binary files are hashed as they are.
- The file is only rewritten when a hash changed, so it doesn't churn in git.

When you select a file, ScriptHub shows **Verified**, **Hash mismatch** or **Not listed** in the header and the
status bar. A mismatch doesn't block browsing; running it needs an explicit **Run anyway** in the confirmation
(Enter is Cancel there), and the run history records `"integrity": "Mismatch", "override": true`. With
`requireHashes`, unlisted files can't be run.

### Keep it current in CI

This GitHub Actions job fails a pull request when someone changed a script without updating the hashes:

```yaml
name: hashes
on: [pull_request]
jobs:
  hashes:
    runs-on: windows-latest
    steps:
      - uses: actions/checkout@v7
      - name: Check scripthub.hashes.json
        shell: pwsh
        run: |
          $tag = 'v1.0.0-beta1'   # a ScriptHub release
          Invoke-WebRequest "https://github.com/1eyeITguy/ScriptHub/archive/refs/tags/$tag.zip" -OutFile "$env:RUNNER_TEMP/scripthub.zip"
          Expand-Archive "$env:RUNNER_TEMP/scripthub.zip" "$env:RUNNER_TEMP/scripthub"
          Import-Module (Get-ChildItem "$env:RUNNER_TEMP/scripthub" -Recurse -Filter ScriptHub.psd1).FullName
          Update-ScriptHubHashes -Path .
          git diff --exit-code -- scripthub.hashes.json
          if ($LASTEXITCODE) { throw 'scripthub.hashes.json is out of date: run Update-ScriptHubHashes -Path . and commit it.' }
```

If your `scripthub.hashes.json` is in a subfolder, use that folder for `-Path` and in the `git diff` line.

### What hashes do and don't protect

Hashes catch a file that changed in transit, in the offline cache, or in the repo without the hash file being
updated. They do **not** stop someone who can push to the repo and update the hash file in the same commit. For
that: protect the branch (required reviews), start ScriptHub with `-Ref` set to a tag or commit SHA, and set
`"requirePinnedRef": true`.
