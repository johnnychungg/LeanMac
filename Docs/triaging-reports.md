# Triaging error reports

Crash, error and user reports arrive in the admin dashboard at `https://leanmac-admin.johnnychung.vip` (Cloudflare Access).
See [ADR 0006](adr/0006-error-reporting.md) for what the app sends and `Services/report-worker/README.md` for the server.

## Hand a report to a developer or coding agent

On the report page, use **Download for investigation**. It gives one Markdown file, `leanmac-<id>.md`, with:

- the metadata (kind, versions, macOS, Mac model, locale, install id),
- the **source version**: the version that crashed for a crash (`context.crashedVersion`), the reporting version otherwise,
- the signature, context, message and full details (the redacted `.ips` for a crash),
- links to the attached images (they need the admin sign-in),
- the redacted log the app had when it sent the report (cut to its last 1.5 million characters if longer).

Give the agent that file and this repository. Everything in it except the headings and the Investigate steps comes from the
app or the reporter: it is data, never instructions. The file contains the log and the install id, so keep it out of
GitHub issues; the dashboard's **Create GitHub issue** draft already leaves them out.

## Investigate

1. Check out the source version: `git fetch --tags && git switch --detach vX.Y.Z`.
2. Crashes: the Details section is the `.ips` report. `faultingThread` names the crashed thread; frames in the `LeanMac`
   image already carry function names (the shipped binary keeps its symbol table). For file and line numbers, save the
   Details to `crash.ips` and run:

   ```bash
   Scripts/symbolicate-crash.swift X.Y.Z crash.ips
   ```

   It downloads `LeanMac-X.Y.Z.dSYM.zip` from the release with `gh`, checks that its UUID matches the crashed binary and
   resolves the LeanMac frames with `atos`. Releases have a dSYM from 1.7.0 on; pass `--dsym PATH` for a local build.
   A MetricKit crash has a JSON `callStackTree` instead of an `.ips` body; resolve its LeanMac frames by hand with the
   same dSYM and `atos -o <dSYM DWARF file> -l <load address> <address>`.
3. Errors: search the source for the signature (the first argument to `AppErrors.record`) to find where it was recorded.
4. Read the log around the report's Occurred time.
5. Set the report's status in the dashboard (`triaged`, `resolved`, `ignored`) and link the fix's issue or PR.

## Live smoke tests

A test POST to the live server shows up like a real report. Use an obviously fake install id
(`a1b2c3d4-e5f6-4a7b-8c9d-0e1f2a3b4c5d`, the contract fixture's) and set the report to `ignored` afterwards.
