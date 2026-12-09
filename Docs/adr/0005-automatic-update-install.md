# ADR 0005: Automatic update install and hourly checks

Status: accepted (supersedes the "Check" schedule and the install trigger of ADR 0004; everything else in 0004 stays)

## Context
ADR 0004 only notified the user and waited for a press on Install. In practice installed copies stayed on old
versions: the notification is shown once per version and nothing in the popover points to a pending update.

## Decision
- **Check schedule:** one check shortly after every launch (no time gate), then at most once an hour: a repeating timer
  (one hour, ten minutes of tolerance so macOS can coalesce it) and opening the popover. After a failed background check
  the next one waits an hour. Each check is still two small HTTPS requests for the signed release assets, without an API
  token. Turning off "Check for updates automatically" stops all of them.
- **Install trigger:** with "Install updates automatically" on (the default, shown only while automatic checks are on),
  a release found by a background check is downloaded, verified and installed without a click. The checks, the swap
  script and the rollback are exactly those of ADR 0004; the install still runs at user level, never as root and never
  through the privileged helper.
- **When it restarts:** never while the popover is open. A release found while the popover is open waits until it closes;
  a download that finishes while it is open waits in a "ready to restart" state (with a "Restart now" button) until it closes.
- **What the user sees:** after the restart, one notification names the new version. If the new copy did not start (the
  swap rolled back), the log records it and nothing is announced.
- **Fallback to ADR 0004 behaviour (notify, install from Settings):** automatic install switched off, an install blocker
  (not writable, translocated, a build from source), or an automatic install of this version that already failed once.
  A failed version is not retried automatically; the Install button still works.
- "Check now" never installs by itself; the user presses Install. A skipped version is never installed automatically.

## Consequences
- The app quits by itself while the user is not looking at it. As with a manual install, the charge limit is briefly
  released and the keyboard shortcuts stop until the new copy starts (a few seconds).
- Copies on versions before this ADR still follow ADR 0004: they must install the first release with this change by hand.
- More requests to GitHub (up to 24 a day per running copy instead of one). They carry no identifiers.
