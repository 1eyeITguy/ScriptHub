# Sample scripts

Fixture repo for ScriptHub tests. It mirrors a real scripts repo: nested folders, names with
spaces, several file types, and a script with non-ASCII content.

The tests add an empty folder, a large file, a binary file, a hidden file and a `.git` folder
at runtime (git can't track empty folders, and the others would bloat or confuse the repo).

## Markdown sampler

This section exercises the **Preview** renderer: *italic*, ***bold italic***, ~~strikethrough~~,
`inline code`, a [link to the project](https://github.com/1eyeITguy/ScriptHub) and an escaped \*star\*.
A line ending in two spaces  
forces a line break.

### Lists

- Install scripts live in `Install`
- Network scripts:
  - `Get-IPInfo.ps1` (read-only)
  - `Cleanup/Flush DNS.ps1`
- Linux examples in `Linux`

1. Pick a script
2. Read the code
3. Run it

- [x] Tree view
- [x] Syntax highlighting
- [ ] Run button

### Code

```powershell
# Fenced PowerShell is highlighted with the same tokenizer
Get-ChildItem -Path $env:TEMP -Filter '*.log' | Remove-Item -WhatIf
```

```json
{ "path": "scripts", "elevate": true }
```

### Table

| Folder | Scripts | Notes |
|:-------|:-------:|------:|
| Install | 2 | needs admin |
| Network | 2 | one is read-only |
| Unicode | 1 | `Café Script.ps1` |

> **Tip:** ScriptHub always shows the code before running it.
> Read it first.

---

![ScriptHub sample image](images/sample.png)

![Missing image](images/does-not-exist.png)
