# ADR 0005: Automatic update install and hourly checks

Status: accepted (supersedes the "Check" schedule and the install trigger of ADR 0004; everything else in 0004 stays)

## Context
ADR 0004 only notified the user and waited for a press on Install. In practice installed copies stayed on old
versions: the notification is shown once per version and nothing in the popover points to a pending update.

## Decision
- **Check schedule:** one check shortly after every launch (no time gate), then at most once an hour: a repeating timer
  (one hour, ten minutes of tolerance so macOS can coalesce it) and opening the popover. After a failed background check
  the next one waits an hour. Each check is still two small HTTPS requests for the signed release assets, without an API
  token. Checks cannot be switched off (the setting was removed in 1.6.5): every copy must learn about new releases.
  When a newer version is available and not installing by itself, an "Update" button appears next to the LeanMac name in
  the popover header and installs it with one click.
- **Install trigger:** with "Install updates automatically" on (the default),
  a release found by a background check is downloaded, verified and installed without a click. The checks, the swap
  script and the rollback are exactly those of ADR 0004; the install still runs at user level, never as root and never
  through the privileged helper.
- **When it restarts:** only when LeanMac is idle: the popover is closed, no other LeanMac window is visible (screenshot
  editor, shortcut settings, toasts) and no Cleaner or reduced-effects job runs. A release found while the popover is open
  waits until it closes; an update that is ready while LeanMac is busy waits in a "ready to restart" state (with a
  "Restart now" button) and is retried every minute and when the popover closes. Turning automatic install off while it
  waits cancels the automatic restart; "Restart now" still works.
- **What the user sees:** after the restart, one notification names the new version. If the new copy did not start (the
  swap rolled back), the log records it, nothing is announced, and that version is not installed automatically again
  (otherwise every launch would quit and roll back in a loop).
- **Fallback to ADR 0004 behaviour (notify, install from Settings):** automatic install switched off, an install blocker
  (not writable, translocated, a build from source), or an automatic install of this version that already failed once.
  A network error is retried by the next check; any other failure (checksum, bundle identity, swap) is not retried
  automatically for that version, and the Install button still works.
- "Check now" never installs by itself; the user presses Install. A skipped version is never installed automatically.

## Consequences
- The app quits by itself while the user is not looking at it. As with a manual install, the charge limit is briefly
  released and the keyboard shortcuts stop until the new copy starts (a few seconds).
- Copies on versions before this ADR still follow ADR 0004: they must install the first release with this change by hand.
- More requests to GitHub (up to 24 a day per running copy instead of one). They carry no identifiers.
