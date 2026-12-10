# ADR 0006: Crash and error reporting

Status: accepted (adds a second network purpose next to ADR 0004/0005; the update check itself is unchanged)

## Context
Problems on users' Macs were invisible unless someone opened a GitHub issue, and issues rarely came with a log.
Example: a false "External display in use on battery" alert (1.6.6) was only found by the maintainer on his own Mac.
LeanMac needs crash reports, unexpected errors and user-written reports, with enough of the log to debug them,
without collecting personal data and without public exposure of what users send.

## Decision
LeanMac may contact `https://leanmac-report.johnnychung.vip` for one more purpose: to send error reports.
The server is a Cloudflare Worker in this repository (`Services/report-worker`).

- **What is reported automatically (on by default):**
  - Crashes of earlier runs: LeanMac reads its own `~/Library/Logs/DiagnosticReports/LeanMac-*.ips` files on the next
    launch and also stores MetricKit crash diagnostics when macOS delivers them.
  - Unexpected errors recorded through `AppErrors.record` (for example a failed helper or adapter command, a failed update
    install). Each error has a stable signature without personal data; one report per signature per day and at most
    20 automatic reports a day leave the Mac.
- **What the user can send:** Settings → **Report a problem…** opens a window with a summary, a description and up to five
  images (scaled to 2560 px, re-encoded so metadata such as location is dropped). The full app log is always attached;
  **View log** shows exactly the redacted text before sending.
- **Switch:** Settings → Diagnostics → **Send crash and error reports**. Off stops crash and error reports; user-written
  reports still work because the user sends them on purpose. Existing users learn about the feature through one
  notification after the update that adds it. Contributor builds (`LEANMAC_DEV=1`) never send anything.
- **Data sent:** app version and build, macOS version, Mac model, CPU architecture, locale, system uptime, whether
  automatic reports are on, a random install ID (only for rate limits and grouping; it is never attached to update
  checks), the report kind, title, message and signature, the crash text, the gzipped log (`leanmac.log` and
  `leanmac.log.1`, about 2 MB before compression) and the images the user attached.
- **Redaction happens on the Mac before anything is stored or sent** (`LogRedactor`): the home folder becomes `~`, other
  `/Users/<name>` paths, the user's short and full name, the computer and host names, the Mac serial number, e-mail
  addresses, IPv4 addresses other than 127.0.0.1 and MAC addresses are replaced. Text the user types is sent as written.
- **Transport:** HTTPS to the single allowlisted host, redirects refused, ephemeral session without cookies or cache,
  generic User-Agent. A report first goes into a private outbox (`~/Library/Application Support/LeanMac/Reports`,
  0700/0600) and is deleted once the server accepts it. Failures back off from five minutes up to twelve hours; reports
  older than seven days, after eight attempts, or rejected by the server are dropped; the outbox keeps at most 50.
- **Server:** validates a strict schema and size limits (JSON 64 KiB, details 1 MiB, log 4 MiB gzip, images 4 MiB each,
  24 MiB per request), checks image magic bytes, rate-limits per install ID, per IP (stored only as a salted hash) and
  globally, and stores reports in private D1 and R2 storage that are deleted after 90 days.
- **Who can read reports:** only the maintainer, in an admin dashboard on `leanmac-admin.johnnychung.vip` behind
  Cloudflare Access; the Worker verifies the Access JWT itself and refuses admin routes on the ingest host.
  Reports are never public. The maintainer may open a GitHub issue from a report; the issue body is written from the
  report's safe fields and edited by hand, and never includes the log, images, install ID or IP hash.
- **Symbols:** each release publishes `LeanMac-X.Y.Z.dSYM.zip` (the source is public under GPL-3.0) so crash frames can be
  symbolicated; `Scripts/release.sh` checks that its UUID matches the shipped binary.

## Consequences
- The README and SECURITY.md no longer say "no telemetry"; they describe exactly what is sent and how to turn it off.
- The app depends on the domain `johnnychung.vip` and a Cloudflare account. If the endpoint disappears, reports wait in
  the outbox and expire after seven days; the app keeps working.
- The Worker must be deployed before a release that changes the report contract (see `Docs/releasing.md`).
- Abuse cannot be prevented by a secret in a public binary; rate limits, size caps and a private triage step limit it.
- MetricKit delivery for a self-signed app outside the App Store is unverified; the DiagnosticReports scan is the primary
  crash source.
- New automatic error signatures must not contain personal data, and every new `AppErrors.record` call should be rare by
  nature (failures, not routine events).
