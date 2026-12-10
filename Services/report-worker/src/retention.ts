// SPDX-License-Identifier: GPL-3.0-only
//
// Daily cron: deletes reports older than RETENTION_DAYS with their R2 objects, signatures not
// seen within that window, and rate-limit counters from previous days.

import type { Env } from "./env";
import { utcDay } from "./http";

const DAY_MS = 24 * 60 * 60 * 1000;
/** D1 allows at most 100 bound parameters per statement. */
const BATCH = 100;
/** Bounds one run; 50 x 100 comfortably exceeds the 3000/day global intake limit. */
const MAX_BATCHES = 50;
/** R2 delete() accepts at most 1000 keys. */
const R2_DELETE_MAX = 1000;

export function retentionDays(env: Env): number {
  const days = Number.parseInt(env.RETENTION_DAYS ?? "", 10);
  return Number.isFinite(days) && days >= 1 ? days : 90;
}

export interface RetentionResult {
  reports: number;
}

export async function runRetention(env: Env, now: number): Promise<RetentionResult> {
  const cutoff = now - retentionDays(env) * DAY_MS;
  let deleted = 0;

  for (let i = 0; i < MAX_BATCHES; i++) {
    const { results } = await env.DB.prepare(
      `SELECT id, details_r2_key, log_r2_key, image_keys_json FROM reports
       WHERE created_at < ?1 ORDER BY created_at LIMIT ${BATCH}`,
    )
      .bind(cutoff)
      .all<{ id: string; details_r2_key: string | null; log_r2_key: string | null; image_keys_json: string }>();
    if (results.length === 0) break;

    const keys: string[] = [];
    for (const row of results) {
      if (row.details_r2_key) keys.push(row.details_r2_key);
      if (row.log_r2_key) keys.push(row.log_r2_key);
      keys.push(...(JSON.parse(row.image_keys_json) as string[]));
    }
    for (let k = 0; k < keys.length; k += R2_DELETE_MAX) {
      await env.BUCKET.delete(keys.slice(k, k + R2_DELETE_MAX));
    }

    const ids = results.map((r) => r.id);
    const placeholders = ids.map((_, n) => `?${n + 1}`).join(", ");
    await env.DB.prepare(`DELETE FROM reports WHERE id IN (${placeholders})`)
      .bind(...ids)
      .run();
    deleted += ids.length;
    if (results.length < BATCH) break;
  }

  // Counters are only read for the current UTC day; keep yesterday for debugging.
  await env.DB.batch([
    env.DB.prepare("DELETE FROM counters WHERE day < ?1").bind(utcDay(now - DAY_MS)),
    env.DB.prepare("DELETE FROM signatures WHERE last_seen < ?1").bind(cutoff),
  ]);

  return { reports: deleted };
}
