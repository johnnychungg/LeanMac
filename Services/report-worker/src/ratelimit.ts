// SPDX-License-Identifier: GPL-3.0-only
//
// Daily counters in D1. Each check is one atomic upsert per scope, so concurrent requests
// cannot both pass at the limit.

import { secondsUntilNextUtcDay, utcDay } from "./http";

export const RATE_LIMITS = {
  install: 30,
  ip: 60,
  global: 3000,
} as const;

export type Scope = keyof typeof RATE_LIMITS;

const UPSERT = `INSERT INTO counters (scope, key, day, count) VALUES (?1, ?2, ?3, 1)
  ON CONFLICT (scope, key, day) DO UPDATE SET count = count + 1
  RETURNING count`;

export interface RateDecision {
  allowed: boolean;
  retryAfter: number;
}

/**
 * Counts one report for the install and the IP; only if both are within their limits does it
 * also count it against the global circuit breaker, so a single abuser cannot exhaust the
 * global budget with rejected requests.
 */
export async function checkRateLimits(
  db: D1Database,
  installId: string,
  ipHash: string,
  now: number,
): Promise<RateDecision> {
  const day = utcDay(now);
  const retryAfter = secondsUntilNextUtcDay(now);
  const stmt = db.prepare(UPSERT);
  const [install, ip] = await db.batch<{ count: number }>([
    stmt.bind("install", installId, day),
    stmt.bind("ip", ipHash, day),
  ]);
  const installCount = install?.results[0]?.count ?? Infinity;
  const ipCount = ip?.results[0]?.count ?? Infinity;
  if (installCount > RATE_LIMITS.install || ipCount > RATE_LIMITS.ip) {
    return { allowed: false, retryAfter };
  }
  const global = await stmt.bind("global", "all", day).first<{ count: number }>();
  if ((global?.count ?? Infinity) > RATE_LIMITS.global) {
    return { allowed: false, retryAfter };
  }
  return { allowed: true, retryAfter };
}
