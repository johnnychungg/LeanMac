// SPDX-License-Identifier: GPL-3.0-only
import { env } from "cloudflare:workers";
import { beforeEach, describe, expect, it } from "vitest";
import { sha256Hex } from "../src/http";
import {
  DETAILS,
  JPEG,
  NOW,
  PNG,
  ctx,
  detailsPart,
  form,
  gzip,
  ingestRequest,
  makeWorker,
  post,
  r2Keys,
  reportPart,
  resetState,
  validReport,
} from "./helpers";

const MiB = 1024 * 1024;
const { worker } = makeWorker();

beforeEach(resetState);

async function reportRow(id: string): Promise<Record<string, unknown>> {
  const row = await env.DB.prepare("SELECT * FROM reports WHERE id = ?1").bind(id).first<Record<string, unknown>>();
  expect(row).not.toBeNull();
  return row!;
}

describe("ingest happy path", () => {
  it("stores a report with details, log and images", async () => {
    const report = validReport();
    const log = await gzip("line 1\nline 2\n");
    const res = await post(
      worker,
      form([
        reportPart(report),
        detailsPart(),
        ["log", new Blob([log], { type: "application/gzip" }), "leanmac.log.gz"],
        ["image0", new Blob([PNG], { type: "image/png" }), "a.png"],
        ["image2", new Blob([JPEG], { type: "image/jpeg" }), "b.jpg"],
      ]),
    );
    expect(res.status).toBe(202);
    const { id } = (await res.json()) as { id: string };
    expect(id).toMatch(/^[0-9A-HJKMNP-TV-Z]{26}$/);

    const row = await reportRow(id);
    expect(row).toMatchObject({
      client_report_id: report.clientReportId,
      install_id: report.installId,
      kind: "crash",
      status: "new",
      created_at: NOW,
      app_version: "1.6.6",
      app_build: 28,
      os: "15.2.0",
      model: "Mac15,6",
      arch: "arm64",
      locale: "en_US",
      signature: report.signature,
      title: report.title,
      attachments_dropped: 0,
      details_r2_key: `reports/${id}/details.txt`,
      log_r2_key: `reports/${id}/log.gz`,
    });
    expect(JSON.parse(row.context_json as string)).toEqual(report.context);
    expect(JSON.parse(row.image_keys_json as string)).toEqual([`reports/${id}/image0.png`, `reports/${id}/image2.jpg`]);

    // The raw IP is never stored, only the salted hash.
    expect(row.ip_hash).toBe(await sha256Hex("test-salt:203.0.113.7"));
    expect(JSON.stringify(row)).not.toContain("203.0.113.7");

    expect(await r2Keys(`reports/${id}/`)).toEqual([
      `reports/${id}/details.txt`,
      `reports/${id}/image0.png`,
      `reports/${id}/image2.jpg`,
      `reports/${id}/log.gz`,
    ]);
    const details = await env.BUCKET.get(`reports/${id}/details.txt`);
    expect(await details!.text()).toBe(DETAILS);
    const storedLog = await env.BUCKET.get(`reports/${id}/log.gz`);
    expect(new Uint8Array(await storedLog!.arrayBuffer())).toEqual(log);

    const sig = await env.DB.prepare("SELECT * FROM signatures").all();
    expect(sig.results).toEqual([
      {
        signature: report.signature,
        kind: "crash",
        app_version: "1.6.6",
        first_seen: NOW,
        last_seen: NOW,
        count: 1,
        last_report_id: id,
      },
    ]);
  });

  it("accepts a minimal user report without signature, details or files", async () => {
    const report = validReport({ kind: "user", signature: undefined, context: undefined, message: "" });
    const res = await post(worker, form([reportPart(report)]));
    expect(res.status).toBe(202);
    const { id } = (await res.json()) as { id: string };
    const row = await reportRow(id);
    expect(row.signature).toBeNull();
    expect(row.details_r2_key).toBeNull();
    expect(row.context_json).toBe("{}");
    expect(await r2Keys()).toEqual([]);
    expect((await env.DB.prepare("SELECT COUNT(*) AS n FROM signatures").first<{ n: number }>())!.n).toBe(0);
  });

  it("accepts the report part as an application/json file part", async () => {
    const report = validReport();
    const res = await post(
      worker,
      form([["report", new Blob([JSON.stringify(report)], { type: "application/json" }), "report.json"]]),
    );
    expect(res.status).toBe(202);
  });

  it("strips control characters except newline and tab", async () => {
    const report = validReport({ title: "Bad\u0007 title\r", message: "a\tb\nc\u0000d\u001b[31m\u0085" });
    const res = await post(worker, form([reportPart(report)]));
    expect(res.status).toBe(202);
    const { id } = (await res.json()) as { id: string };
    const row = await reportRow(id);
    expect(row.title).toBe("Bad title");
    expect(row.message).toBe("a\tb\ncd[31m");
  });
});

describe("idempotency", () => {
  it("returns 200 with the existing id and stores nothing new", async () => {
    const report = validReport();
    const first = await post(worker, form([reportPart(report)]));
    expect(first.status).toBe(202);
    const { id } = (await first.json()) as { id: string };

    const second = await post(worker, form([reportPart({ ...report, title: "changed" })]));
    expect(second.status).toBe(200);
    expect(await second.json()).toEqual({ id });

    const count = await env.DB.prepare("SELECT COUNT(*) AS n FROM reports").first<{ n: number }>();
    expect(count!.n).toBe(1);
    const sig = await env.DB.prepare("SELECT count FROM signatures").first<{ count: number }>();
    expect(sig!.count).toBe(1);
  });

  it("does not count idempotent repeats against the rate limit", async () => {
    const report = validReport();
    await post(worker, form([reportPart(report)]));
    await post(worker, form([reportPart(report)]));
    const row = await env.DB.prepare("SELECT count FROM counters WHERE scope = 'install'").first<{ count: number }>();
    expect(row!.count).toBe(1);
  });
});

describe("validation failures", () => {
  const MARKER = "zz-marker-7f3a";
  const cases: [string, Record<string, unknown>][] = [
    ["unknown top-level key", { extra: MARKER }],
    ["unsupported schema", { schema: 2 }],
    ["schema as string", { schema: "1" }],
    ["bad clientReportId", { clientReportId: MARKER }],
    ["clientReportId not v4", { clientReportId: "6f1c2d3e-4a5b-1c6d-8e7f-001122334455" }],
    ["clientReportId bad variant", { clientReportId: "6f1c2d3e-4a5b-4c6d-0e7f-001122334455" }],
    ["bad installId", { installId: 42 }],
    ["missing installId", { installId: undefined }],
    ["bad kind", { kind: "panic" }],
    ["bad occurredAt", { occurredAt: "yesterday" }],
    ["occurredAt without zone", { occurredAt: "2026-12-10T11:59:00" }],
    ["occurredAt impossible date", { occurredAt: "2026-13-45T11:59:00Z" }],
    ["app not an object", { app: "1.6.6" }],
    ["app.version not semver", { app: { version: "1.6", build: 28 } }],
    ["app.version leading zero", { app: { version: "01.6.6", build: 28 } }],
    ["app.build negative", { app: { version: "1.6.6", build: -1 } }],
    ["app.build fractional", { app: { version: "1.6.6", build: 1.5 } }],
    ["app unknown key", { app: { version: "1.6.6", build: 28, extra: 1 } }],
    ["system missing", { system: undefined }],
    ["system.os invalid", { system: { os: "<script>", model: "Mac15,6", arch: "arm64", locale: "en_US" } }],
    ["system unknown key", { system: { os: "15.2.0", model: "Mac15,6", arch: "arm64", locale: "en_US", host: "x" } }],
    ["context not an object", { context: [1, 2] }],
    ["context too many keys", { context: Object.fromEntries(Array.from({ length: 41 }, (_, i) => [`k${i}`, i])) }],
    ["context nested object", { context: { nested: { a: 1 } } }],
    ["context array value", { context: { list: [1] } }],
    ["context bad key", { context: { "bad key!": 1 } }],
    ["context long string", { context: { s: "x".repeat(201) } }],
    ["signature missing on crash", { signature: undefined }],
    ["signature missing on error", { kind: "error", signature: null }],
    ["signature too long", { signature: "s".repeat(201) }],
    ["title missing", { title: undefined }],
    ["title empty", { title: "  " }],
    ["title too long", { title: "t".repeat(201) }],
    ["message not a string", { message: 5 }],
    ["message too long", { message: "m".repeat(20_001) }],
    ["details in the JSON", { details: "Thread 0 Crashed" }],
  ];

  for (const [name, overrides] of cases) {
    it(`rejects ${name} with 400`, async () => {
      const res = await post(worker, form([reportPart(validReport(overrides))]));
      expect(res.status).toBe(400);
      const text = await res.text();
      expect(JSON.parse(text)).toHaveProperty("error");
      expect(text).not.toContain(MARKER);
      expect(text).not.toContain("<script>");
    });
  }

  it("rejects a non-object report", async () => {
    const res = await post(worker, form([["report", "[1,2,3]"]]));
    expect(res.status).toBe(400);
  });

  it("rejects invalid JSON", async () => {
    const res = await post(worker, form([["report", `{"schema":1, ${"zz-marker-7f3a"}`]]));
    expect(res.status).toBe(400);
    expect(await res.text()).not.toContain("zz-marker-7f3a");
  });

  it("rejects a missing report part", async () => {
    const res = await post(worker, form([["log", new Blob([await gzip("x")], { type: "application/gzip" })]]));
    expect(res.status).toBe(400);
  });

  it("rejects unknown and duplicate parts", async () => {
    const unknown = await post(worker, form([reportPart(validReport()), ["image5", new Blob([PNG], { type: "image/png" })]]));
    expect(unknown.status).toBe(400);
    const dup = await post(worker, form([reportPart(validReport()), reportPart(validReport())]));
    expect(dup.status).toBe(400);
  });

  it("rejects a log sent as a text field", async () => {
    const res = await post(worker, form([reportPart(validReport()), ["log", "not a file"]]));
    expect(res.status).toBe(400);
  });

  it("stores nothing when validation fails", async () => {
    await post(worker, form([reportPart(validReport({ kind: "bad" }))]));
    expect((await env.DB.prepare("SELECT COUNT(*) AS n FROM reports").first<{ n: number }>())!.n).toBe(0);
    expect((await env.DB.prepare("SELECT COUNT(*) AS n FROM counters").first<{ n: number }>())!.n).toBe(0);
    expect(await r2Keys()).toEqual([]);
  });
});

describe("content types and magic bytes", () => {
  it("rejects a non-multipart body with 415", async () => {
    const res = await worker.fetch(
      ingestRequest(JSON.stringify(validReport()), { "Content-Type": "application/json" }),
      env,
      ctx(),
    );
    expect(res.status).toBe(415);
  });

  it("rejects a malformed multipart body with 400", async () => {
    const res = await worker.fetch(
      ingestRequest("garbage", { "Content-Type": "multipart/form-data; boundary=xyz" }),
      env,
      ctx(),
    );
    expect(res.status).toBe(400);
  });

  it("rejects a log with the wrong declared type", async () => {
    const res = await post(worker, form([reportPart(validReport()), ["log", new Blob([await gzip("x")], { type: "text/plain" })]]));
    expect(res.status).toBe(415);
  });

  it("rejects a log whose content is not gzip", async () => {
    const res = await post(worker, form([reportPart(validReport()), ["log", new Blob(["plain text"], { type: "application/gzip" })]]));
    expect(res.status).toBe(415);
  });

  it("rejects an unsupported image type", async () => {
    const gif = new Uint8Array([0x47, 0x49, 0x46, 0x38, 0x39, 0x61]);
    const res = await post(worker, form([reportPart(validReport()), ["image0", new Blob([gif], { type: "image/gif" })]]));
    expect(res.status).toBe(415);
  });

  it("rejects an image whose bytes do not match the declared type", async () => {
    const jpegAsPng = await post(worker, form([reportPart(validReport()), ["image0", new Blob([JPEG], { type: "image/png" })]]));
    expect(jpegAsPng.status).toBe(415);
    const htmlAsJpeg = await post(
      worker,
      form([reportPart(validReport()), ["image1", new Blob(["<html><script>alert(1)</script>"], { type: "image/jpeg" })]]),
    );
    expect(htmlAsJpeg.status).toBe(415);
    expect(await r2Keys()).toEqual([]);
  });

  it("rejects a report file part with a non-JSON type", async () => {
    const res = await post(worker, form([["report", new Blob([JSON.stringify(validReport())], { type: "text/html" })]]));
    expect(res.status).toBe(415);
  });
});

describe("details part", () => {
  async function storedDetails(res: Response): Promise<string | null> {
    expect(res.status).toBe(202);
    const { id } = (await res.json()) as { id: string };
    const object = await env.BUCKET.get(`reports/${id}/details.txt`);
    return object ? object.text() : null;
  }

  it("stores details and strips control characters except newline and tab", async () => {
    const res = await post(worker, form([reportPart(validReport()), detailsPart("a\tb\r\nc\u0000d\u001b[0m")]));
    expect(await storedDetails(res)).toBe("a\tb\ncd[0m");
  });

  it("accepts text/plain without a charset", async () => {
    const res = await post(worker, form([reportPart(validReport()), detailsPart(DETAILS, "text/plain")]));
    expect(await storedDetails(res)).toBe(DETAILS);
  });

  it("stores no object for empty details", async () => {
    const res = await post(worker, form([reportPart(validReport()), detailsPart("\u0000")]));
    expect(await storedDetails(res)).toBeNull();
  });

  it("rejects invalid UTF-8 with 400", async () => {
    const bytes = new Uint8Array([0x61, 0xff, 0xfe, 0x62]);
    const res = await post(worker, form([reportPart(validReport()), detailsPart(bytes)]));
    expect(res.status).toBe(400);
    expect(await r2Keys()).toEqual([]);
  });

  it("rejects other types and charsets with 415", async () => {
    for (const type of ["application/json", "text/html; charset=utf-8", "text/plain; charset=iso-8859-1", "application/octet-stream"]) {
      const res = await post(worker, form([reportPart(validReport()), detailsPart(DETAILS, type)]));
      expect(res.status, type).toBe(415);
    }
  });

  it("rejects details sent as a text field", async () => {
    const res = await post(worker, form([reportPart(validReport()), ["details", DETAILS]]));
    expect(res.status).toBe(400);
  });
});

describe("size limits", () => {
  it("rejects a declared Content-Length over 24 MiB before reading", async () => {
    const fd = form([reportPart(validReport())]);
    const original = ingestRequest(fd);
    const req = new Request(original, {
      headers: { "Content-Type": original.headers.get("Content-Type")!, "Content-Length": String(24 * MiB + 1) },
    });
    const res = await worker.fetch(req, env, ctx());
    expect(res.status).toBe(413);
  });

  it("rejects a streamed body over 24 MiB without Content-Length", async () => {
    const chunk = new Uint8Array(MiB);
    let sent = 0;
    const stream = new ReadableStream<Uint8Array>({
      pull(controller) {
        if (sent >= 25) {
          controller.close();
          return;
        }
        sent++;
        controller.enqueue(chunk);
      },
    });
    const res = await worker.fetch(
      ingestRequest(stream, { "Content-Type": "multipart/form-data; boundary=xyz" }),
      env,
      ctx(),
    );
    expect(res.status).toBe(413);
  });

  it("rejects a report part over 64 KiB, even when every field is within its own limit", async () => {
    // 3-byte UTF-8 characters: message about 59 KiB plus 40 context values of 600 bytes.
    const report = validReport({
      message: "\u4e00".repeat(20_000),
      context: Object.fromEntries(Array.from({ length: 40 }, (_, i) => [`k${i}`, "\u4e00".repeat(200)])),
    });
    const res = await post(worker, form([reportPart(report)]));
    expect(res.status).toBe(413);
  });

  it("rejects a details part over 1 MiB", async () => {
    const res = await post(worker, form([reportPart(validReport()), detailsPart("d".repeat(MiB + 1))]));
    expect(res.status).toBe(413);
  });

  it("accepts a details part of exactly 1 MiB", async () => {
    const res = await post(worker, form([reportPart(validReport()), detailsPart("d".repeat(MiB))]));
    expect(res.status).toBe(202);
  });

  it("accepts an image of exactly 4 MiB", async () => {
    const exact = new Uint8Array(4 * MiB);
    exact.set(JPEG);
    const res = await post(worker, form([reportPart(validReport()), ["image0", new Blob([exact], { type: "image/jpeg" })]]));
    expect(res.status).toBe(202);
  });

  it("rejects a log over 4 MiB", async () => {
    const big = new Uint8Array(4 * MiB + 1);
    big.set([0x1f, 0x8b]);
    const res = await post(worker, form([reportPart(validReport()), ["log", new Blob([big], { type: "application/gzip" })]]));
    expect(res.status).toBe(413);
  });

  it("rejects an image over 4 MiB", async () => {
    const big = new Uint8Array(4 * MiB + 1);
    big.set(PNG);
    const res = await post(worker, form([reportPart(validReport()), ["image0", new Blob([big], { type: "image/png" })]]));
    expect(res.status).toBe(413);
  });

  it("accepts a log of exactly 4 MiB", async () => {
    const exact = new Uint8Array(4 * MiB);
    exact.set([0x1f, 0x8b]);
    const res = await post(worker, form([reportPart(validReport()), ["log", new Blob([exact], { type: "application/gzip" })]]));
    expect(res.status).toBe(202);
  });
});

describe("rate limits", () => {
  const day = "2026-12-10";
  const secondsToMidnight = 12 * 60 * 60;

  async function seed(scope: string, key: string, count: number): Promise<void> {
    await env.DB.prepare("INSERT INTO counters (scope, key, day, count) VALUES (?1, ?2, ?3, ?4)")
      .bind(scope, key, day, count)
      .run();
  }

  async function expectLimited(res: Response): Promise<void> {
    expect(res.status).toBe(429);
    expect(res.headers.get("Retry-After")).toBe(String(secondsToMidnight));
    expect(await res.json()).toEqual({ error: "rate_limited", retryAfter: secondsToMidnight });
  }

  it("allows the 30th report of an install and blocks the 31st", async () => {
    const report = validReport();
    await seed("install", report.installId as string, 29);
    expect((await post(worker, form([reportPart(report)]))).status).toBe(202);
    await expectLimited(await post(worker, form([reportPart(validReport())])));
    // A different install from the same IP still gets through.
    const other = validReport({ installId: "11111111-2222-4333-8444-555555555555" });
    expect((await post(worker, form([reportPart(other)]))).status).toBe(202);
  });

  it("blocks an IP after 60 reports per day", async () => {
    await seed("ip", await sha256Hex("test-salt:198.51.100.9"), 60);
    await expectLimited(await post(worker, form([reportPart(validReport())]), { "CF-Connecting-IP": "198.51.100.9" }));
    expect((await post(worker, form([reportPart(validReport())]), { "CF-Connecting-IP": "198.51.100.10" })).status).toBe(202);
  });

  it("trips the global circuit breaker at 3000 reports per day", async () => {
    await seed("global", "all", 3000);
    await expectLimited(await post(worker, form([reportPart(validReport())])));
    expect((await env.DB.prepare("SELECT COUNT(*) AS n FROM reports").first<{ n: number }>())!.n).toBe(0);
  });

  it("does not spend the global budget on requests blocked per install", async () => {
    const report = validReport();
    await seed("install", report.installId as string, 30);
    await expectLimited(await post(worker, form([reportPart(report)])));
    const global = await env.DB.prepare("SELECT count FROM counters WHERE scope = 'global'").first();
    expect(global).toBeNull();
  });

  it("resets on the next UTC day", async () => {
    const report = validReport();
    await seed("install", report.installId as string, 30);
    const tomorrow = makeWorker(undefined, () => NOW + 24 * 60 * 60 * 1000).worker;
    expect((await post(tomorrow, form([reportPart(report)]))).status).toBe(202);
  });
});

describe("signature dedup cap", () => {
  const SIGNATURE = "EXC_BAD_ACCESS BatteryManager.refresh";

  /** Seeds `full` stored reports with attachments, `dropped` metadata-only ones, and the lifetime counter. */
  async function seedStored(opts: { full: number; dropped?: number; count?: number; version?: string }): Promise<void> {
    const version = opts.version ?? "1.6.6";
    const dropped = opts.dropped ?? 0;
    const stmt = env.DB.prepare(
      `INSERT INTO reports (id, client_report_id, install_id, kind, created_at, occurred_at, app_version, app_build,
         os, model, arch, locale, signature, title, message, ip_hash, attachments_dropped)
       VALUES (?1, ?2, 'i', 'crash', ?3, '2026-12-01T00:00:00Z', ?4, 1, '15.0', 'Mac', 'arm64', 'en', ?5, 't', '', 'h', ?6)`,
    );
    const rows = [];
    for (let i = 0; i < opts.full + dropped; i++) {
      rows.push(stmt.bind(`01J${version.replace(/\./g, "")}${String(i).padStart(20, "0")}`, crypto.randomUUID(), NOW - 1000 + i, version, SIGNATURE, i < opts.full ? 0 : 1));
    }
    if (rows.length) await env.DB.batch(rows);
    await env.DB.prepare(
      `INSERT INTO signatures (signature, kind, app_version, first_seen, last_seen, count, last_report_id)
       VALUES (?1, 'crash', ?2, ?3, ?3, ?4, 'x')`,
    )
      .bind(SIGNATURE, version, NOW - 1000, opts.count ?? opts.full + dropped)
      .run();
  }

  async function postWithFiles(): Promise<Response> {
    return post(
      worker,
      form([
        reportPart(validReport()),
        detailsPart(),
        ["log", new Blob([await gzip("log")], { type: "application/gzip" })],
        ["image0", new Blob([PNG], { type: "image/png" })],
      ]),
    );
  }

  it("keeps attachments while fewer than 20 full reports are stored for the signature and version", async () => {
    await seedStored({ full: 19, dropped: 30 });
    const res = await postWithFiles();
    expect(res.status).toBe(202);
    const { id } = (await res.json()) as { id: string };
    expect((await r2Keys(`reports/${id}/`)).length).toBe(3);
    expect((await reportRow(id)).attachments_dropped).toBe(0);
  });

  it("stores only metadata once 20 full reports are stored, and keeps counting", async () => {
    await seedStored({ full: 20 });
    const res = await postWithFiles();
    expect(res.status).toBe(202);
    const { id } = (await res.json()) as { id: string };
    const row = await reportRow(id);
    expect(row).toMatchObject({ details_r2_key: null, log_r2_key: null, image_keys_json: "[]", attachments_dropped: 1 });
    expect(row.message).toBe("The app quit unexpectedly.");
    expect(await r2Keys()).toEqual([]);
    const sig = await env.DB.prepare("SELECT count, last_report_id FROM signatures").first<{ count: number; last_report_id: string }>();
    expect(sig).toEqual({ count: 21, last_report_id: id });
  });

  it("reopens the cap when retention has removed earlier full reports", async () => {
    await seedStored({ full: 3, count: 50 });
    const res = await postWithFiles();
    const { id } = (await res.json()) as { id: string };
    expect((await r2Keys(`reports/${id}/`)).length).toBe(3);
    const sig = await env.DB.prepare("SELECT count FROM signatures").first<{ count: number }>();
    expect(sig!.count).toBe(51);
  });

  it("counts each app version separately", async () => {
    await seedStored({ full: 20, version: "1.6.5" });
    const res = await postWithFiles();
    const { id } = (await res.json()) as { id: string };
    expect((await r2Keys(`reports/${id}/`)).length).toBe(3);
  });
});

describe("configuration", () => {
  it("refuses ingest when IP_SALT is missing", async () => {
    const res = await worker.fetch(ingestRequest(form([reportPart(validReport())])), { ...env, IP_SALT: undefined }, ctx());
    expect(res.status).toBe(503);
  });
});
