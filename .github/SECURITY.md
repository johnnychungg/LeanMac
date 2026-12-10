# Security policy

## Reporting
Please report vulnerabilities privately (GitHub private vulnerability reporting / Security Advisories on this repository) rather than in public issues. Expect an acknowledgement within a few days.

## Threat model
LeanMac runs as the logged-in user. Its network code is the update check and crash/error reporting (see below and `Docs/adr/0006-error-reporting.md`); reports are redacted on the Mac and automatic reports can be turned off in Settings → Diagnostics. The only elevated component is the privileged helper:

- `/Library/PrivilegedHelperTools/com.local.leanmac.power` and `.smc`, invoked through a sudoers rule (`/etc/sudoers.d/leanmac_power`) limited to a single user.
- The `smc` tool (`App/Bundle/Helper/smc.swift`) refuses every key and value outside a fixed allowlist of Apple Silicon
  charge keys, so the installed root tool cannot be used to change fans or other SMC settings.
- The helper writes SMC charge keys and, for the lid-closed awake mode, runs `pmset -a disablesleep 1|0`. That setting
  survives a crash and a reboot, so the helper records it in `/var/run/com.local.leanmac.lidawake` and undoes it from the
  watchdog (LeanMac gone, battery at or under 10%, or unplugged in adapter-only mode), at app launch and quit, and on uninstall.
  A reboot without LeanMac starting again leaves sleep disabled until LeanMac next launches.
- Arguments reach the helper only through the typed `HelperCommand` (charge limit is clamped to 20...100). `PrivilegedHelper.sudoCommand` is the single place a sudo line is built; `Scripts/check-architecture.sh` and the unit tests enforce this.
- Installation is explicit and user-initiated (`install-helper.sh`). The privileged payload (`smc`, `leanmac-power`, `install-helper.sh`) is read into memory by the app and passed inline (base64) inside the administrator-prompt command, then unpacked by root into a fresh `mktemp -d`; no user-writable staging folder exists, so it cannot be swapped between check and use. This closes the race against an unmodified app; a same-user attacker who rewrites the user-owned app bundle before install remains out of scope; a version check (`requiredVersion`) forces reinstall after helper changes.

Out of scope: an attacker who already has code execution as the same user, or root.

## Hardening checklist for contributors
- Never interpolate untrusted strings into a command; use argv arrays (`Shell.runner.execute`).
- Validate every new helper argument and add a test in `PrivilegedHelperTests`.

## Updates
- The app installs updates automatically while its window is closed, unless you turn that off in Settings → Updates
  (see `Docs/adr/0005-automatic-update-install.md`); the checks below apply either way. The release manifest (`update.json`) must carry a valid Ed25519
  signature (`update.json.sig`) made with the maintainer's key, whose public half is compiled into the app. A downloaded
  zip must match the SHA-256 in that manifest, and the unpacked app must satisfy the designated requirement of the running
  app (same signing identity), so a tampered or foreign build is refused. Older versions are never offered.
- The updater never runs as root and never touches the privileged helper. If the helper changes, the existing version check
  asks you to reinstall it.
- Out of scope: a compromise of the maintainer's Mac, signing key or GitHub account.
- Report a flaw in this chain privately, as described above.
