// SPDX-License-Identifier: GPL-3.0-only

/** Bindings, vars and secrets of the report Worker (see wrangler.jsonc). */
export interface Env {
  DB: D1Database;
  BUCKET: R2Bucket;

  INGEST_HOST: string;
  ADMIN_HOST: string;
  RETENTION_DAYS: string;
  ADMIN_EMAILS: string;
  ACCESS_TEAM_DOMAIN: string;
  ACCESS_AUD: string;
  GITHUB_REPO: string;

  /** Secret: salt for hashing client IPs. */
  IP_SALT?: string;
  /** Secret: fine-grained token with Issues: write on GITHUB_REPO only. */
  GITHUB_TOKEN?: string;
}

/** Dependencies injected so tests can control the network and the clock. */
export interface Deps {
  fetch: typeof fetch;
  now: () => number;
}
