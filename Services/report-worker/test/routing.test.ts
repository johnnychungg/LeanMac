// SPDX-License-Identifier: GPL-3.0-only
import { env } from "cloudflare:workers";
import { describe, expect, it } from "vitest";
import worker from "../src/index";
import { ADMIN, INGEST, ctx, makeWorker } from "./helpers";

describe("host routing", () => {
  const { worker: w } = makeWorker();

  it("serves health on the ingest host through the default export", async () => {
    const res = await worker.fetch(new Request(`${INGEST}/v1/health`), env, ctx());
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ ok: true });
    expect(res.headers.get("X-Content-Type-Options")).toBe("nosniff");
  });

  it("returns 404 for admin paths on the ingest host", async () => {
    for (const path of ["/", "/api/reports", "/api/signatures"]) {
      const res = await w.fetch(new Request(`${INGEST}${path}`), env, ctx());
      expect(res.status, path).toBe(404);
    }
  });

  it("returns 404 for ingest paths on the admin host, without asking for auth", async () => {
    for (const path of ["/v1/health", "/v1/reports"]) {
      const res = await w.fetch(new Request(`${ADMIN}${path}`, { method: "GET" }), env, ctx());
      expect(res.status, path).toBe(404);
    }
    const post = await w.fetch(new Request(`${ADMIN}/v1/reports`, { method: "POST", body: "x" }), env, ctx());
    expect(post.status).toBe(404);
  });

  it("returns 404 for unknown hosts", async () => {
    for (const url of ["https://example.com/v1/health", "https://leanmac-report.example.workers.dev/v1/reports", "https://evil.test/"]) {
      const res = await w.fetch(new Request(url), env, ctx());
      expect(res.status, url).toBe(404);
    }
  });

  it("returns 404 for unknown paths on the ingest host", async () => {
    const res = await w.fetch(new Request(`${INGEST}/v2/reports`, { method: "POST", body: "x" }), env, ctx());
    expect(res.status).toBe(404);
  });

  it("allows only POST on /v1/reports", async () => {
    for (const method of ["GET", "PUT", "DELETE", "PATCH"]) {
      const res = await w.fetch(new Request(`${INGEST}/v1/reports`, { method }), env, ctx());
      expect(res.status, method).toBe(405);
      expect(res.headers.get("Allow")).toBe("POST");
    }
  });
});
