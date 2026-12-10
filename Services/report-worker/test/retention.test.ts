// SPDX-License-Identifier: GPL-3.0-only
import { createScheduledController } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { beforeEach, describe, expect, it } from "vitest";
import { NOW, PNG, ctx, detailsPart, form, gzip, makeWorker, post, r2Keys, reportPart, resetState, validReport } from "./helpers";

const DAY = 24 * 60 * 60 * 1000;

beforeEach(resetState);

async function ingestAt(at: number): Promise<string> {
  const { worker } = makeWorker(undefined, () => at);
  const res = await post(
    worker,
    form([
      reportPart(validReport()),
      detailsPart(),
      ["log", new Blob([await gzip("log")], { type: "application/gzip" })],
      ["image0", new Blob([PNG], { type: "image/png" })],
    ]),
  );
  expect(res.status).toBe(202);
  return ((await res.json()) as { id: string }).id;
}

describe("retention cron", () => {
  it("deletes reports older than RETENTION_DAYS with their R2 objects, plus old counters and signatures", async () => {
    const old = await ingestAt(NOW - 91 * DAY);
    const recent = await ingestAt(NOW - 89 * DAY);
    await env.DB.prepare("INSERT INTO counters (scope, key, day, count) VALUES ('ip', 'h', '2026-12-01', 5)").run();
    await env.DB.prepare(
      `INSERT INTO signatures (signature, kind, app_version, first_seen, last_seen, count, last_report_id)
       VALUES ('stale', 'error', '1.0.0', ?1, ?1, 3, 'x')`,
    )
      .bind(NOW - 100 * DAY)
      .run();
    expect((await r2Keys(`reports/${old}/`)).length).toBe(3);

    const { worker } = makeWorker();
    await worker.scheduled(createScheduledController({ scheduledTime: NOW, cron: "17 3 * * *" }), env, ctx());

    const ids = (await env.DB.prepare("SELECT id FROM reports").all<{ id: string }>()).results.map((r) => r.id);
    expect(ids).toEqual([recent]);
    expect(await r2Keys(`reports/${old}/`)).toEqual([]);
    expect((await r2Keys(`reports/${recent}/`)).length).toBe(3);

    const days = (await env.DB.prepare("SELECT DISTINCT day FROM counters ORDER BY day").all<{ day: string }>()).results.map((r) => r.day);
    expect(days).not.toContain("2026-12-01");
    const sigs = (await env.DB.prepare("SELECT signature FROM signatures").all<{ signature: string }>()).results.map((r) => r.signature);
    expect(sigs).toEqual(["EXC_BAD_ACCESS BatteryManager.refresh"]);
  });

  it("honours a configured RETENTION_DAYS", async () => {
    const id = await ingestAt(NOW - 10 * DAY);
    const { worker } = makeWorker();
    await worker.scheduled(createScheduledController({ scheduledTime: NOW }), { ...env, RETENTION_DAYS: "7" }, ctx());
    expect((await env.DB.prepare("SELECT COUNT(*) AS n FROM reports").first<{ n: number }>())!.n).toBe(0);
    expect(await r2Keys(`reports/${id}/`)).toEqual([]);
  });

  it("deletes more than one batch in a run", async () => {
    const stmt = env.DB.prepare(
      `INSERT INTO reports (id, client_report_id, install_id, kind, created_at, occurred_at, app_version, app_build,
         os, model, arch, locale, title, message, ip_hash)
       VALUES (?1, ?2, 'i', 'user', ?3, '2026-01-01T00:00:00Z', '1.0.0', 1, '15.0', 'Mac', 'arm64', 'en', 't', '', 'h')`,
    );
    const rows = Array.from({ length: 250 }, (_, i) =>
      stmt.bind(`01J${String(i).padStart(23, "0")}`, crypto.randomUUID(), NOW - 200 * DAY + i),
    );
    await env.DB.batch(rows);
    const { worker } = makeWorker();
    await worker.scheduled(createScheduledController({ scheduledTime: NOW }), env, ctx());
    expect((await env.DB.prepare("SELECT COUNT(*) AS n FROM reports").first<{ n: number }>())!.n).toBe(0);
  });
});
