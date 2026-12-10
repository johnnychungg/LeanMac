// SPDX-License-Identifier: GPL-3.0-only
//
// POST /v1/reports: multipart ingest. See README.md for the contract.

import type { Deps, Env } from "./env";
import { error, json, sha256Hex, ulid } from "./http";
import { checkRateLimits } from "./ratelimit";
import { type ReportInput, ValidationError, stripControl, validateReport } from "./validate";

const KiB = 1024;
const MiB = 1024 * KiB;

export const INGEST_LIMITS = {
  request: 24 * MiB,
  report: 64 * KiB,
  details: 1 * MiB,
  log: 4 * MiB,
  image: 4 * MiB,
  images: 5,
} as const;

/** A signature/version pair keeps attachments for this many reports, then metadata only. */
export const SIGNATURE_FULL_REPORTS = 20;

const PART_NAMES = new Set(["report", "details", "log", "image0", "image1", "image2", "image3", "image4"]);
const GZIP_TYPES = new Set(["application/gzip", "application/x-gzip"]);
const IMAGE_TYPES: Record<string, { ext: string; magic: number[] }> = {
  "image/png": { ext: "png", magic: [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a] },
  "image/jpeg": { ext: "jpg", magic: [0xff, 0xd8, 0xff] },
};

class HttpError extends Error {
  constructor(
    readonly status: number,
    message: string,
  ) {
    super(message);
  }
}

interface ImagePart {
  index: number;
  ext: string;
  type: string;
  bytes: ArrayBuffer;
}

interface ParsedRequest {
  report: ReportInput;
  details: string | null;
  log: ArrayBuffer | null;
  images: ImagePart[];
}

function mediaType(header: string | null | undefined): string {
  return (header ?? "").split(";")[0]!.trim().toLowerCase();
}

function startsWith(bytes: ArrayBuffer, magic: number[]): boolean {
  if (bytes.byteLength < magic.length) return false;
  const view = new Uint8Array(bytes, 0, magic.length);
  return magic.every((b, i) => view[i] === b);
}

/** Reads the body, aborting as soon as it exceeds `limit` bytes (covers chunked uploads). */
async function readLimited(body: ReadableStream<Uint8Array> | null, limit: number): Promise<Uint8Array> {
  if (!body) return new Uint8Array();
  const reader = body.getReader();
  const chunks: Uint8Array[] = [];
  let total = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    total += value.byteLength;
    if (total > limit) {
      await reader.cancel();
      throw new HttpError(413, "request_too_large");
    }
    chunks.push(value);
  }
  const out = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    out.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return out;
}

async function parseRequest(request: Request): Promise<ParsedRequest> {
  const contentType = request.headers.get("Content-Type");
  if (mediaType(contentType) !== "multipart/form-data") {
    throw new HttpError(415, "expected multipart/form-data");
  }
  const declared = request.headers.get("Content-Length");
  if (declared !== null && Number(declared) > INGEST_LIMITS.request) {
    throw new HttpError(413, "request_too_large");
  }
  const body = await readLimited(request.body, INGEST_LIMITS.request);

  let form: FormData;
  try {
    form = await new Response(body, { headers: { "Content-Type": contentType! } }).formData();
  } catch {
    throw new HttpError(400, "malformed multipart body");
  }

  const seen = new Set<string>();
  for (const name of form.keys()) {
    if (!PART_NAMES.has(name)) throw new HttpError(400, "unknown form part");
    if (seen.has(name)) throw new HttpError(400, "duplicate form part");
    seen.add(name);
  }

  // report: a JSON text part (a file part is accepted too).
  const reportPart = form.get("report");
  if (reportPart === null) throw new HttpError(400, "report: missing");
  let reportText: string;
  if (typeof reportPart === "string") {
    if (new TextEncoder().encode(reportPart).byteLength > INGEST_LIMITS.report) {
      throw new HttpError(413, "report: too large");
    }
    reportText = reportPart;
  } else {
    if (reportPart.size > INGEST_LIMITS.report) throw new HttpError(413, "report: too large");
    const type = mediaType(reportPart.type);
    if (type !== "" && type !== "application/json") throw new HttpError(415, "report: must be application/json");
    reportText = await reportPart.text();
  }

  // details: optional UTF-8 text file (crash report or stack info).
  let details: string | null = null;
  const detailsPart = form.get("details");
  if (detailsPart !== null) {
    if (typeof detailsPart === "string") throw new HttpError(400, "details: must be a file part");
    const [type, ...params] = detailsPart.type.split(";").map((p) => p.trim().toLowerCase());
    const charset = params.find((p) => p.startsWith("charset="))?.slice("charset=".length).replace(/"/g, "");
    if (type !== "text/plain" || (charset !== undefined && charset !== "utf-8" && charset !== "utf8")) {
      throw new HttpError(415, "details: must be text/plain; charset=utf-8");
    }
    if (detailsPart.size > INGEST_LIMITS.details) throw new HttpError(413, "details: too large");
    let decoded: string;
    try {
      decoded = new TextDecoder("utf-8", { fatal: true, ignoreBOM: false }).decode(await detailsPart.arrayBuffer());
    } catch {
      throw new HttpError(400, "details: invalid UTF-8");
    }
    details = stripControl(decoded);
    if (details.length === 0) details = null;
  }

  // log: optional gzip file.
  let log: ArrayBuffer | null = null;
  const logPart = form.get("log");
  if (logPart !== null) {
    if (typeof logPart === "string") throw new HttpError(400, "log: must be a file part");
    if (!GZIP_TYPES.has(mediaType(logPart.type))) throw new HttpError(415, "log: must be application/gzip");
    if (logPart.size > INGEST_LIMITS.log) throw new HttpError(413, "log: too large");
    log = await logPart.arrayBuffer();
    if (!startsWith(log, [0x1f, 0x8b])) throw new HttpError(415, "log: content is not gzip");
  }

  // image0..image4: optional PNG or JPEG files.
  const images: ImagePart[] = [];
  for (let index = 0; index < INGEST_LIMITS.images; index++) {
    const part = form.get(`image${index}`);
    if (part === null) continue;
    if (typeof part === "string") throw new HttpError(400, `image${index}: must be a file part`);
    const type = mediaType(part.type);
    const spec = IMAGE_TYPES[type];
    if (!spec) throw new HttpError(415, `image${index}: must be image/png or image/jpeg`);
    if (part.size > INGEST_LIMITS.image) throw new HttpError(413, `image${index}: too large`);
    const bytes = await part.arrayBuffer();
    if (!startsWith(bytes, spec.magic)) throw new HttpError(415, `image${index}: content does not match its type`);
    images.push({ index, ext: spec.ext, type, bytes });
  }

  let parsed: unknown;
  try {
    parsed = JSON.parse(reportText);
  } catch {
    throw new HttpError(400, "report: invalid JSON");
  }
  let report: ReportInput;
  try {
    report = validateReport(parsed);
  } catch (e) {
    if (e instanceof ValidationError) throw new HttpError(400, e.message);
    throw e;
  }
  return { report, details, log, images };
}

async function existingId(db: D1Database, clientReportId: string): Promise<string | null> {
  const row = await db
    .prepare("SELECT id FROM reports WHERE client_report_id = ?1")
    .bind(clientReportId)
    .first<{ id: string }>();
  return row?.id ?? null;
}

function isUniqueViolation(e: unknown): boolean {
  return e instanceof Error && /UNIQUE constraint failed/i.test(e.message);
}

export async function handleIngest(request: Request, env: Env, deps: Deps): Promise<Response> {
  if (!env.IP_SALT) return error(503, "service_unavailable");

  let parsed: ParsedRequest;
  try {
    parsed = await parseRequest(request);
  } catch (e) {
    if (e instanceof HttpError) return error(e.status, e.message);
    throw e;
  }
  const { report } = parsed;

  const previous = await existingId(env.DB, report.clientReportId);
  if (previous) return json({ id: previous }, 200);

  const now = deps.now();
  const ip = request.headers.get("CF-Connecting-IP") ?? "unknown";
  const ipHash = await sha256Hex(`${env.IP_SALT}:${ip}`);

  const rate = await checkRateLimits(env.DB, report.installId, ipHash, now);
  if (!rate.allowed) {
    return json({ error: "rate_limited", retryAfter: rate.retryAfter }, 429, {
      "Retry-After": String(rate.retryAfter),
    });
  }

  // Signature cap: while SIGNATURE_FULL_REPORTS stored reports with attachments exist for one
  // signature, kind and app version, keep only the D1 metadata (no details, log or images).
  // Counts surviving rows rather than the lifetime total, so the cap reopens after retention.
  let metadataOnly = false;
  if (report.signature !== null && report.kind !== "user") {
    const stored = await env.DB.prepare(
      `SELECT COUNT(*) AS n FROM (
         SELECT 1 FROM reports
         WHERE signature = ?1 AND kind = ?2 AND app_version = ?3 AND attachments_dropped = 0
         LIMIT ?4)`,
    )
      .bind(report.signature, report.kind, report.app.version, SIGNATURE_FULL_REPORTS)
      .first<{ n: number }>();
    metadataOnly = (stored?.n ?? 0) >= SIGNATURE_FULL_REPORTS;
  }

  const id = ulid(now);
  const prefix = `reports/${id}`;
  const written: string[] = [];
  let detailsKey: string | null = null;
  let logKey: string | null = null;
  const imageKeys: string[] = [];

  if (!metadataOnly) {
    if (parsed.details !== null) {
      detailsKey = `${prefix}/details.txt`;
      await env.BUCKET.put(detailsKey, parsed.details, {
        httpMetadata: { contentType: "text/plain; charset=utf-8" },
      });
      written.push(detailsKey);
    }
    if (parsed.log) {
      logKey = `${prefix}/log.gz`;
      await env.BUCKET.put(logKey, parsed.log, { httpMetadata: { contentType: "application/gzip" } });
      written.push(logKey);
    }
    for (const image of parsed.images) {
      const key = `${prefix}/image${image.index}.${image.ext}`;
      await env.BUCKET.put(key, image.bytes, { httpMetadata: { contentType: image.type } });
      imageKeys.push(key);
      written.push(key);
    }
  }

  try {
    await env.DB.prepare(
      `INSERT INTO reports (id, client_report_id, install_id, kind, status, created_at, occurred_at,
         app_version, app_build, os, model, arch, locale, context_json, signature, title, message,
         details_r2_key, log_r2_key, image_keys_json, ip_hash, attachments_dropped)
       VALUES (?1, ?2, ?3, ?4, 'new', ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15, ?16, ?17, ?18, ?19, ?20, ?21)`,
    )
      .bind(
        id,
        report.clientReportId,
        report.installId,
        report.kind,
        now,
        report.occurredAt,
        report.app.version,
        report.app.build,
        report.system.os,
        report.system.model,
        report.system.arch,
        report.system.locale,
        JSON.stringify(report.context),
        report.signature,
        report.title,
        report.message,
        detailsKey,
        logKey,
        JSON.stringify(imageKeys),
        ipHash,
        metadataOnly ? 1 : 0,
      )
      .run();
  } catch (e) {
    if (written.length > 0) await env.BUCKET.delete(written);
    if (isUniqueViolation(e)) {
      // A concurrent request with the same clientReportId won the race.
      const winner = await existingId(env.DB, report.clientReportId);
      if (winner) return json({ id: winner }, 200);
    }
    throw e;
  }

  if (report.signature !== null && report.kind !== "user") {
    await env.DB.prepare(
      `INSERT INTO signatures (signature, kind, app_version, first_seen, last_seen, count, last_report_id)
       VALUES (?1, ?2, ?3, ?4, ?4, 1, ?5)
       ON CONFLICT (signature, kind, app_version)
       DO UPDATE SET count = count + 1, last_seen = ?4, last_report_id = ?5`,
    )
      .bind(report.signature, report.kind, report.app.version, now, id)
      .run();
  }

  return json({ id }, 202);
}
