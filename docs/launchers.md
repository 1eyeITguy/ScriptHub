# Launchers: start ScriptHub with one line

A launcher is a short PowerShell file that downloads ScriptHub from GitHub, imports it and
opens your scripts repo. Point a short URL at it and anyone can start ScriptHub with:

```powershell
iex (irm https://scripts.example.com)
```

This works on Windows PowerShell 5.1 and PowerShell 7, needs no admin rights, installs nothing permanently, and
works in Windows OOBE (press Shift+F10 during setup, type `powershell`, then the line above).

## 1. Copy the template

Copy [`launcher/launcher.ps1`](../launcher/launcher.ps1) into your own repo (for example as `launcher.ps1` at the
root of your scripts repo) and set the values at the top:

```powershell
$Owner  = 'contoso'        # owner of the scripts repo
$Repo   = 'it-scripts'     # the scripts repo
$Path   = 'scripts'        # folder to browse ('' = repo root, or what scripthub.json says)
$HubVer = ''               # ScriptHub release tag to pin, '' = newest stable release, 'main' = latest code
$Ref    = ''               # optional: a tag or commit SHA of YOUR repo to pin to
$ClearCacheOnExit = $false # $true = remove the downloaded scripts when ScriptHub closes
```

Rules for the file (the template already follows them):

- **Pure ASCII, no BOM.** `irm` hands the text to `iex` as-is; a BOM or non-ASCII character can break
  Windows PowerShell 5.1. Save it as "UTF-8" (without BOM) or "ASCII" in your editor.
- Windows PowerShell 5.1 syntax only (no `?:`, `??`, `&&`).
- The execution policy is changed for the current process only (`-Scope Process`), never machine-wide.

## 2. Host it

Anything that serves the raw text over HTTPS works. The simplest is GitHub's raw URL:

```
https://raw.githubusercontent.com/contoso/it-scripts/main/launcher.ps1
```

That already works with `iex (irm <url>)`. For a short, memorable address, redirect a domain or subdomain to it:

- **Cloudflare**: add a redirect rule (Rules > Redirect Rules) from `scripts.example.com/*` to the raw URL,
  status 302. The DNS record must be proxied (orange cloud).
- **Azure Static Web Apps / Netlify / GitHub Pages**: add a redirect from `/` to the raw URL.
- **URL shorteners** work too, as long as they redirect with HTTP 301/302 (`irm` follows redirects).

Test it from a clean Windows PowerShell 5.1 window:

```powershell
irm https://scripts.example.com    # should print the launcher text, starting with "# ScriptHub launcher"
iex (irm https://scripts.example.com)
```

## 3. Pin versions, roll out updates

- **`$HubVer`** picks the ScriptHub version:
  - `''` (the template's default): the newest stable release (the newest pre-release until there is a stable one).
    Every new release reaches every machine the next time it starts, untested. It also makes one extra GitHub API
    call per launch (60 per hour per public IP without a token); if that call fails, the copy saved on that
    machine is used.
  - A release tag such as `'v1.0.0'`: everyone gets exactly that version until you change it. To roll out a
    new ScriptHub, read its CHANGELOG, try it in a copy, then commit the new value. ScriptHub shows an "update
    available" notice when a newer release exists. Recommended once other people depend on your launcher.
  - `'main'`: the latest code on ScriptHub's main branch, not a release. For testing ScriptHub itself only.
- **`$Ref`** pins your scripts repo to a tag or commit. Without it, users get the default branch as it is at
  launch. Pinning means a bad push doesn't reach every machine at once; with `scripthub.json`
  `"integrity": { "requirePinnedRef": true }` ScriptHub refuses to run scripts from a branch at all.
- The launcher's own version is in its first line (`launcher version ...`); bump it when you change the file.

## 4. Offline and OOBE

- Every successful launch saves the ScriptHub module in `%LOCALAPPDATA%\ScriptHub\module` (or `%TEMP%` when the
  profile isn't writable). If GitHub can't be reached next time, the launcher uses that copy.
- ScriptHub itself keeps the last downloaded copy of your scripts repo and opens it, with an "offline" banner,
  when GitHub can't be reached.
- On shared or client machines, set `$ClearCacheOnExit = $true` to remove the downloaded scripts when ScriptHub
  closes. The repo then can't be opened offline. The copy is kept, with a warning, while a script window started
  by Run is still open; the next exit removes it. Temporary run files (edited copies, parameter values) are removed
  too. The ScriptHub module, settings, run log and copies opened in VS Code (`%TEMP%\ScriptHub\open`) stay.
- In OOBE the machine needs a network connection: join Wi-Fi on the network screen first.

## Without your own launcher

The generic bootstrap in this repo takes parameters, so you can run any repo ad hoc:

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/1eyeITguy/ScriptHub/main/bootstrap.ps1))) -Owner contoso -Repo it-scripts
```

Add `-HubVer v1.0.0` to pick a release (default: the newest stable one; `-HubVer main` for the latest code), and any `Start-ScriptHub` parameter
(`-Path`, `-Ref`, `-Theme`, ...). Plain `iex (irm ...)` can't pass parameters; the scriptblock form can.

## Private repos

Set a token before launching (a fine-grained token with read-only access to the repo's contents):

```powershell
$env:GITHUB_TOKEN = '<token>'
iex (irm https://scripts.example.com)
```

Don't put tokens in a launcher: the launcher is public text.

## Security checklist

Anyone who can push to the repo a launcher points at can run code, as admin, on every machine that uses it.

- Protect the default branch (required reviews) in the scripts repo and in the repo that hosts the launcher.
- Pin `$HubVer` and `$Ref` to tags or commit SHAs once other people use your launcher.
- Consider `scripthub.hashes.json` (see [scripthub-json.md](scripthub-json.md#integrity)) and a CI check that
  keeps it current.
- Serve the launcher over HTTPS only.
