<!-- SPDX-License-Identifier: GPL-3.0-only -->
# LeanMac report Worker

Cloudflare Worker that receives crash, error and user reports from LeanMac and gives the maintainer a private
dashboard to triage them. TypeScript, wrangler v4, D1, R2 and a daily cron. No paid Cloudflare features.

> The macOS client that sends reports is not part of this service. ADR 0004 allows the app to use the network only for
> the update check, so the client needs its own ADR before it ships.

## Architecture

```
LeanMac app ──HTTPS──> leanmac-report.johnnychung.vip ─┐
                                                       ├─> one Worker (src/index.ts, routes by Host)
Maintainer ──Access──> leanmac-admin.johnnychung.vip ──┘        │
                                                               ├─ D1  leanmac-reports: reports, signatures, counters
                                                               └─ R2  leanmac-reports (private): details, logs, images
Cron "17 3 * * *" ──> retention (src/retention.ts)
```

| File | Role |
| --- | --- |
| `src/index.ts` | Host and path routing, `createWorker(deps)` factory (tests inject `fetch` and the clock) |
| `src/ingest.ts`, `src/validate.ts` | `POST /v1/reports`: size and type checks, strict schema, storage |
| `src/ratelimit.ts` | Daily D1 counters per install, per IP hash, global |
| `src/admin/access.ts` | Cloudflare Access JWT verification (RS256, JWKS cache) and email allowlist |
| `src/admin/api.ts`, `src/admin/dashboard.ts` | Admin JSON API and the self-contained dashboard page |
| `src/github.ts` | Issue draft (safe fields only) and creation |
| `src/retention.ts` | Daily deletion of old reports, R2 objects, signatures and counters |
| `migrations/` | D1 schema |

Routing: the ingest host serves only `/v1/reports` and `/v1/health`; the admin host serves only `/` and `/api/...`.
Every other host or path returns 404 (admin paths on the ingest host and ingest paths on the admin host included).
`workers_dev` and `preview_urls` are off, so the custom domains are the only way in.

## API contract

The Swift client is written against this contract. Do not change it without documenting why here.

### `POST /v1/reports` (ingest host)

`multipart/form-data` with these parts (any other part name, or a repeated part, is rejected with 400):

| Part | Type | Limit | Notes |
| --- | --- | --- | --- |
| `report` | `application/json` (text field or file part) | 64 KiB | Required |
| `details` | `text/plain; charset=utf-8` file part | 1 MiB | Optional; crash report text (`.ips` content, redacted) or stack info. Must be valid UTF-8 |
| `log` | `application/gzip` file | 4 MiB compressed | Optional; must start with the gzip magic bytes |
| `image0`..`image4` | `image/png` or `image/jpeg` file | 4 MiB each | Optional; magic bytes must match the declared type. The client downsizes to at most 2560 px |

`details`, `log` and images must be sent as file parts (with a filename); a plain text field is rejected with 400.
`details` without a charset parameter is read as UTF-8; any other charset is rejected with 415, invalid UTF-8 with 400.

The whole request may be at most 24 MiB. A larger `Content-Length` is rejected before the body is read; a body without
`Content-Length` (chunked) is counted while reading and rejected as soon as it passes the limit.

`report` JSON:

```jsonc
{ "schema": 1,
  "clientReportId": "<uuid v4>",          // idempotency: same id twice → 200 with existing id, no duplicate
  "installId": "<uuid v4>",               // random per install, rate-limit key only
  "kind": "crash" | "error" | "user",
  "occurredAt": "<ISO-8601>",
  "app": { "version": "1.6.6", "build": 28 },
  "system": { "os": "15.2.0", "model": "Mac15,6", "arch": "arm64", "locale": "en_US" },
  "context": { "helperInstalled": true, "devBuild": false, "uptimeSeconds": 1234 },   // free-form object of scalars, ≤ 40 keys
  "signature": "<string ≤ 200>",         // dedup key for crash/error, optional for user
  "title": "<string ≤ 200>",
  "message": "<string ≤ 20000>"          // user description, or error text
}
```

Contract change (schema 1, before any client shipped): `details` moved from the JSON into its own multipart part, so a
crash report is no longer bounded by the 64 KiB `report` cap. A `details` key in the JSON is rejected as an unknown key.

Validation rules, as implemented:

- Unknown keys are rejected at the top level and inside `app` and `system`. `schema` must be the number `1`.
- `clientReportId`, `installId`: UUID version 4 (version nibble `4`, variant `8`-`b`), case-insensitive, stored lower case.
- `occurredAt`: `YYYY-MM-DDTHH:MM:SS[.fraction](Z|±HH:MM)`, and must parse as a date.
- `app.version`: semantic version (`MAJOR.MINOR.PATCH`, optional pre-release and build), at most 64 characters.
  `app.build`: non-negative integer.
- `system.os`: dotted numeric version; `model`: letters, digits, `,._ -` (≤ 64); `arch`: `[A-Za-z0-9_]` (≤ 16);
  `locale`: `[A-Za-z0-9_@.=-]` (≤ 64).
- `context`: optional object, at most 40 keys matching `[A-Za-z0-9_.-]{1,64}`; values are strings (≤ 200), finite
  numbers, booleans or `null`.
- `signature`: required for `crash` and `error`, optional for `user`.
- `title` is required and not blank; `message` is required and may be empty.
- Control characters are removed from all text fields and from the `details` part, except `\n` and `\t` (`\r` is
  removed too). JSON length limits count Unicode code points after removal; part limits count bytes as sent.
  A `details` part that is empty after removal is not stored.

Responses (all JSON; error messages name the field and the rule, never echo input):

| Status | Body | When |
| --- | --- | --- |
| 202 | `{"id": "<report id>"}` | Stored |
| 200 | `{"id": "<existing id>"}` | Same `clientReportId` seen before (not counted against rate limits) |
| 400 | `{"error": "..."}` | Validation failure, malformed multipart, unknown or duplicate part, invalid UTF-8 in `details` |
| 405 | `{"error": "method_not_allowed"}` | Anything but `POST` on `/v1/reports` (`Allow: POST`) |
| 413 | `{"error": "..."}` | Request, `report`, `details`, `log` or image over its limit |
| 415 | `{"error": "..."}` | Not multipart, wrong part type, or magic bytes do not match |
| 429 | `{"error": "rate_limited", "retryAfter": <seconds>}` | Rate limit; also sent as `Retry-After` |
| 503 | `{"error": "service_unavailable"}` | `IP_SALT` secret not configured |

Report ids are ULIDs (26 characters, Crockford base32, time-sortable).

### `GET /v1/health` (ingest host)

`200 {"ok":true}`.

### Known limits of the contract

- The `report` JSON is capped at 64 KiB as a whole, so a report that uses every field near its own maximum can
  still be rejected with 413 (for example a 20 000 character message in 3-byte characters plus a full `context`).
- A crash report larger than 1 MiB must be trimmed by the client before it is sent as `details`.
- The limits are sized for the Workers Free plan (10 ms CPU per request, 128 MB memory): the Worker buffers the whole
  request (≤ 24 MiB) and parses it. Large uploads may still exceed the CPU limit; see the runbook.

## Abuse controls

- Daily counters in D1 (`counters(scope, key, day)`, UTC day): 30 reports per `installId`, 60 per client IP, and a
  global circuit breaker at 3000. The IP is taken from `CF-Connecting-IP` and only its salted SHA-256
  (`IP_SALT` secret) is stored; the raw IP is never written anywhere. A request blocked per install or per IP does
  not consume the global budget.
- Order of checks: size and type, schema, idempotency, rate limits, storage.
- Crash and error dedup: `signatures(signature, kind, app_version, ...)` counts every report (lifetime total for the
  dashboard). While 20 reports with attachments are still stored for the same signature, kind and app version, new
  reports keep only their D1 metadata (including `title` and `message`); `details`, `log` and images are not stored,
  and the row is marked `attachments_dropped = 1`. The cap counts stored rows, so it reopens once retention removes
  older full reports.

## Storage and retention

- D1 `reports`: one row per report (see `migrations/0001_init.sql`), indexed for listing by time, kind, status,
  signature and app version. `ip_hash` is never returned by the admin API.
- R2 (private, no public access): `reports/<id>/details.txt`, `reports/<id>/log.gz`, `reports/<id>/image<n>.<png|jpg>`.
- The daily cron deletes reports older than `RETENTION_DAYS` (default 90) together with their R2 objects, signatures
  not seen in that window, and counters older than yesterday.

## Admin

Every admin request must carry a valid `Cf-Access-Jwt-Assertion`. The Worker verifies it itself even though Access
already sits in front: RS256 signature against `https://<ACCESS_TEAM_DOMAIN>/cdn-cgi/access/certs` (cached for an
hour, refetched on an unknown key id), `aud` contains `ACCESS_AUD`, `iss` is `https://<ACCESS_TEAM_DOMAIN>`, `exp`
and `nbf` (60 s leeway), and the `email` claim is in `ADMIN_EMAILS` (comma list, case-insensitive). Otherwise 403.

- `GET /`: the dashboard. One HTML page, no external resources; CSP `default-src 'none'` with a per-request nonce for
  the inline script and style, `img-src 'self'`, `connect-src 'self'`, `frame-ancestors 'none'`. The script builds
  every node with `textContent`, so report content cannot inject markup.
- `GET /api/reports?kind=&status=&version=&signature=&q=&limit=&cursor=`: newest first, keyset pagination
  (`nextCursor`). `q` is a literal substring search on the title.
- `GET /api/reports/:id`: metadata, context, message and details text.
- `GET /api/reports/:id/log`: the log, gunzipped, as a `text/plain` attachment.
- `GET /api/reports/:id/ai-context`: one Markdown attachment for investigating the report: metadata, source version,
  details, log (last 1.5 million characters) and image links. See `Docs/triaging-reports.md`.
- `GET /api/reports/:id/images/:n`: the image with `Content-Disposition: inline`, `X-Content-Type-Options: nosniff`
  and a sandbox CSP.
- `PATCH /api/reports/:id` `{"status": "new"|"triaged"|"resolved"|"ignored"}`.
- `GET /api/signatures?kind=&version=`: signature groups with counts.
- `GET /api/reports/:id/github-issue`: issue draft built from kind, app version and build, macOS version, model,
  signature and message only. `POST /api/reports/:id/github-issue` `{"title", "body"}` creates the issue in
  `GITHUB_REPO` with exactly the edited text, stores the returned URL and refuses a second issue (409). Logs, images,
  details, the install id and the IP hash are never added by the Worker.
- Mutating calls (`PATCH`, `POST`) also need `X-Requested-With: LeanMacAdmin`, `Origin: https://<ADMIN_HOST>` and,
  when the browser sends it, `Sec-Fetch-Site: same-origin`; otherwise 403.

## Configuration

| Name | Kind | Purpose |
| --- | --- | --- |
| `DB` | D1 binding | Database `leanmac-reports` |
| `BUCKET` | R2 binding | Bucket `leanmac-reports` |
| `INGEST_HOST`, `ADMIN_HOST` | var | Hostnames used for routing |
| `RETENTION_DAYS` | var | Days to keep reports (default 90) |
| `ADMIN_EMAILS` | secret | Comma-separated admin emails (a secret so they stay out of the public repository) |
| `ACCESS_TEAM_DOMAIN` | var | For example `yourteam.cloudflareaccess.com` |
| `ACCESS_AUD` | var | Application Audience (AUD) tag of the Access application |
| `GITHUB_REPO` | var | `owner/repo` for issues |
| `IP_SALT` | secret | Salt for IP hashes; ingest answers 503 until it is set |
| `GITHUB_TOKEN` | secret | Fine-grained token, Issues: write on the repository only |

## Development

```bash
cd Services/report-worker
npm ci                # .npmrc pins the public registry and disables install scripts
npm run typecheck
npm test              # vitest + @cloudflare/vitest-pool-workers (Miniflare, local D1 and R2)
```

Tests never touch a Cloudflare account. `npx wrangler dev` runs the Worker locally; put local secrets in `.dev.vars`
(ignored by git).

## Operator runbook

Run these yourself from `Services/report-worker`. Replace every `<...>` placeholder. Nothing here changes mail DNS;
the custom domains only add records for the two hostnames.

1. Install and log in:

   ```bash
   cd Services/report-worker
   npm ci
   npx wrangler login
   npx wrangler whoami
   ```

2. Create the database and the bucket:

   ```bash
   npx wrangler d1 create leanmac-reports
   npx wrangler r2 bucket create leanmac-reports
   ```

   Copy the printed `database_id` into `wrangler.jsonc` (`d1_databases[0].database_id`). Leave the bucket private: do
   not enable the `r2.dev` URL or connect a custom domain to it.

3. Create the Cloudflare Access application (Zero Trust dashboard):
   - Access > Applications > Add an application > Self-hosted.
   - Application domain: `leanmac-admin.johnnychung.vip` (no path, so the whole host is covered).
   - Policy: action Allow, Include > Emails > `<your-admin-email>`.
   - Save, then copy the Application Audience (AUD) tag from the application's overview.
   - Your team domain is under Settings > Custom Pages (or Settings > General): `<team>.cloudflareaccess.com`.

4. Set `ACCESS_TEAM_DOMAIN` and `ACCESS_AUD` in `wrangler.jsonc` (they are not secret; the deployed values are
   committed). The admin emails are a secret, so they stay out of the public repository; set them after the first
   deploy (step 6):

   ```bash
   printf '%s' "<admin-email>[,<second-email>]" | npx wrangler secret put ADMIN_EMAILS
   ```

   Without a token in the environment, `wrangler login` is enough. With an API token, export
   `CLOUDFLARE_API_TOKEN` (read from the Keychain, never typed into the shell history) and `CLOUDFLARE_ACCOUNT_ID`.

5. Apply the schema:

   ```bash
   npx wrangler d1 migrations apply leanmac-reports --remote
   ```

6. Deploy (creates the Worker and both custom domains; the zone `johnnychung.vip` must be on the same account):

   ```bash
   npx wrangler deploy
   ```

7. Set the secrets (each command creates a new Worker version). Until `IP_SALT` exists, ingest answers 503.

   ```bash
   openssl rand -hex 32 | npx wrangler secret put IP_SALT
   npx wrangler secret put GITHUB_TOKEN      # paste the fine-grained token at the prompt
   ```

   The GitHub token: Settings > Developer settings > Fine-grained tokens, repository access `johnnychungg/LeanMac`
   only, permission Issues: Read and write, nothing else.

8. Smoke test:

   ```bash
   # Health
   curl -sS https://leanmac-report.johnnychung.vip/v1/health
   # expected: {"ok":true}

   # A minimal user report
   cat > /tmp/leanmac-smoke.json <<EOF
   {"schema":1,"clientReportId":"$(uuidgen | tr 'A-Z' 'a-z')","installId":"$(uuidgen | tr 'A-Z' 'a-z')",
    "kind":"user","occurredAt":"$(date -u +%Y-%m-%dT%H:%M:%SZ)",
    "app":{"version":"0.0.0","build":0},
    "system":{"os":"15.2.0","model":"Mac15,6","arch":"arm64","locale":"en_US"},
    "title":"Smoke test","message":"Runbook smoke test"}
   EOF
   curl -sS -i https://leanmac-report.johnnychung.vip/v1/reports -F 'report=</tmp/leanmac-smoke.json;type=application/json'
   # expected: HTTP 202 and {"id":"..."}; sending the same file again returns 200 with the same id

   # The admin host must not answer without Access
   curl -sS -o /dev/null -w '%{http_code}\n' https://leanmac-admin.johnnychung.vip/api/reports
   # expected: 302 (redirect to the Access login) or 403, never 200
   ```

   Open `https://leanmac-admin.johnnychung.vip/` in a browser, sign in through Access, and check that "Smoke test"
   is listed and opens. Then remove it:

   ```bash
   npx wrangler d1 execute leanmac-reports --remote --command "DELETE FROM reports WHERE title = 'Smoke test'"
   ```

9. Logs: `npx wrangler tail`. The Worker logs error types only, never request content.

   CPU limit: on the Workers Free plan a request may use 10 ms of CPU. If large uploads fail (the client sees an
   error page instead of JSON, and `npx wrangler tail` shows `exceededCpu` as the outcome), the fix is the Workers
   Paid plan ($5 per month), which raises the limit. That is a spending decision for the maintainer; nothing in this
   repository changes it.
