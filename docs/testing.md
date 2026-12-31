# Manual test pass

The automated tests (Pester in both shells, PSScriptAnalyzer, CI) cover the logic. This list covers what needs a
real machine: run it before a Beta or Stable release. To test the latest code without a release, use a launcher
with `$HubVer = 'main'`.

## Machines

Run the **Every machine** list on each of:

- [x] Windows 11, PowerShell 7
- [x] Windows 11, Windows PowerShell 5.1
- [x] Windows 10, Windows PowerShell 5.1
- [x] OOBE VM: at the region screen press Shift+F10, type `powershell`. Default Restricted policy, no `pwsh`

## Every machine

- [x] `iex (irm <your launcher URL>)` opens the window within about 10 s; the console shows the check-mark steps
- [x] Tree: expand and collapse with the keyboard; select scripts, Markdown, JSON, a large file and a binary file
- [x] Search names (`Ctrl+Shift+F`), then search inside files; open a result: Find is filled in
- [x] Find in file (`Ctrl+F`): `F3` / `Shift+F3`, match case, whole word, regex; `Esc` closes
- [x] Run a script with parameters (text with quotes, spaces and `$`, a switch, a dropdown): values arrive intact
- [x] Cancel the UAC prompt: the window shows "Run cancelled" and keeps working
- [x] Edit (`Ctrl+E`): change a value, Run: the edited copy runs and the confirmation says "Edited: Yes"
- [x] With edits, select another file: you are asked first; No keeps the edits
- [x] Revert restores the original; Copy copies the original again
- [x] Open in VS Code (if installed) and Open on GitHub
- [x] Theme toggle; close and reopen: theme, window size, last file, Favorites and Recent are kept
- [x] ... menu: Clear downloaded copies, then Refresh: the repo downloads again
- [x] Disconnect the network and launch again: the cached copy opens with the offline banner
- [x] Launcher with `$ClearCacheOnExit = $true`: closing ScriptHub removes the repo from the `cache` folder; with a
      script window still open it is kept and the console shows a warning

## PowerShell Gallery (each Beta and Stable release)

Do these after publishing, once in PowerShell 7 and once in Windows PowerShell 5.1:

- [ ] Install it as the README says: no errors, and `Start-ScriptHub` opens the window
- [ ] The toolbar and About show the right version, e.g. `1.0.0-beta1`
- [ ] 5.1 with the default Restricted policy: the README's `Set-ExecutionPolicy` line is enough to make it load
- [ ] Without the pre-release switch, a Beta isn't found or installed
- [ ] From the second release on: the older version shows the update notice (at most one check per 24 hours; About >
      Check for updates asks now). **Update...** copies the commands; closing ScriptHub and pasting them updates it and
      opens the same scripts again
- [ ] With an older X.Y.Z installed too: "Also remove older versions" removes it, and only after the update worked

## OOBE only

- [x] Launch with no network: a clear message, nothing crashes. Join Wi-Fi, run the line again: it works
- [x] Runs as `defaultuser0`; settings go to `%TEMP%\ScriptHub` if the profile isn't writable
- [x] The Windows PowerShell 5.1 option is preselected and the PowerShell 7 option is disabled

## Once

- [ ] As SYSTEM (`psexec -s -i powershell`): the window opens, "Elevated: SYSTEM", Run makes no UAC prompt
- [ ] Windows High Contrast on (Settings > Accessibility > Contrast themes): ScriptHub uses the contrast colors
- [ ] A launcher copied from the template for a different repo (`$Owner`, `$Repo`, `$Path`) works the same
