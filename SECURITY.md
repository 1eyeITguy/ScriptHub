# Security

## Trust model

ScriptHub runs code from a scripts repo **with administrator rights, on purpose**. That is what it is for.
So:

- Only point ScriptHub at repos you trust.
- **Anyone who can push to that repo can run code on every machine that uses it.** Protect the branch,
  require reviews, and pin launchers to a tag or commit SHA rather than a moving branch.
- ScriptHub always shows the code before running it and asks for confirmation. It never runs anything
  automatically and sends no telemetry.

## Supported versions

Only the latest release gets security fixes.

## Reporting a vulnerability

Please don't open a public issue. Report it privately through
[GitHub private vulnerability reporting](https://github.com/1eyeITguy/ScriptHub/security/advisories/new).
Include steps to reproduce, the ScriptHub version, the Windows build and the PowerShell version.
