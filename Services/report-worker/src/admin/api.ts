// SPDX-License-Identifier: GPL-3.0-only
//
// JSON API for the admin dashboard. Callers have already passed the Access check.

import type { Deps, Env } from "../env";
import { buildAiContext } from "./aicontext";
import { GitHubError, ISSUE_LIMITS, buildIssueDraft, createIssue, type DraftSource } from "../github";
import { REPORT_ID_PATTERN, error, json, notFound, withBaseHeaders } from "../http";

export const CSRF_HEADER = "X-Requested-With";
export const CSRF_VALUE = "LeanMacAdmin";

const KINDS = new Set(["crash", "error", "user"]);
const STATUSES = new Set(["new", "triaged", "resolved", "ignored"]);
const IMAGE_CONTENT_TYPES: Record<string, string> = { png: "image/png", jpg: "image/jpeg" };

interface ReportRow extends DraftSource {
  client_report_id: string;
  install_id: string;
  status: string;
  created_at: number;
  occurred_at: string;
  locale: string;
  context_json: string;
  details_r2_key: string | null;
  log_r2_key: string | null;
  image_keys_json: string;
  github_issue_url: string | null;
  attachments_dropped: number;
}

/** Mutating calls need the custom header and a same-origin Origin; a cross-site form cannot set either. */
export function csrfOk(request: Request, env: Env): boolean {
  if (request.headers.get(CSRF_HEADER) !== CSRF_VALUE) return false;
  if (request.headers.get("Origin") !== `https://${env.ADMIN_HOST}`) return false;
  const site = request.headers.get("Sec-Fetch-Site");
  return site === null || site === "same-origin";
}

function encodeCursor(createdAt: number, id: string): string {
  return btoa(`${createdAt}:${id}`).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function decodeCursor(cursor: string): { createdAt: number; id: string } | null {
  try {
    const raw = atob(cursor.replace(/-/g, "+").replace(/_/g, "/"));
    const match = /^(\d{1,16}):([0-9A-Z]{26})$/.exec(raw);
    if (!match) return null;
    return { createdAt: Number(match[1]), id: match[2]! };
  } catch {
    return null;
  }
}

function likeEscape(text: string): string {
  return text.replace(/[\\%_]/g, (c) => `\\${c}`);
}

async function listReports(url: URL, env: Env): Promise<Response> {
  const p = url.searchParams;
  const where: string[] = [];
  const binds: (string | number)[] = [];
  const add = (clause: string, value: string | number) => {
    binds.push(value);
    where.push(clause.replace("?", `?${binds.length}`));
  };

  const kind = p.get("kind");
  if (kind) {
    if (!KINDS.has(kind)) return error(400, "kind: invalid");
    add("kind = ?", kind);
  }
  const status = p.get("status");
  if (status) {
    if (!STATUSES.has(status)) return error(400, "status: invalid");
    add("status = ?", status);
  }
  const version = p.get("version");
  if (version) {
    if (version.length > 64) return error(400, "version: too long");
    add("app_version = ?", version);
  }
  const signature = p.get("signature");
  if (signature) {
    if (signature.length > 200) return error(400, "signature: too long");
    add("signature = ?", signature);
  }
  const q = p.get("q");
  if (q) {
    if (q.length > 100) return error(400, "q: too long");
    add("title LIKE ? ESCAPE '\\'", `%${likeEscape(q)}%`);
  }
  const cursorParam = p.get("cursor");
  if (cursorParam) {
    const cursor = decodeCursor(cursorParam);
    if (!cursor) return error(400, "cursor: invalid");
    binds.push(cursor.createdAt, cursor.id);
    const c = binds.length - 1;
    const i = binds.length;
    where.push(`(created_at < ?${c} OR (created_at = ?${c} AND id < ?${i}))`);
  }
  const limit = Math.min(100, Math.max(1, Number(p.get("limit") ?? 50) || 50));

  const sql = `SELECT id, kind, status, created_at, occurred_at, app_version, app_build, os, model, arch,
      title, signature, log_r2_key IS NOT NULL AS has_log, image_keys_json, github_issue_url, attachments_dropped
    FROM reports ${where.length ? `WHERE ${where.join(" AND ")}` : ""}
    ORDER BY created_at DESC, id DESC LIMIT ${limit + 1}`;
  const { results } = await env.DB.prepare(sql)
    .bind(...binds)
    .all<Record<string, unknown> & { id: string; created_at: number; image_keys_json: string }>();

  const page = results.slice(0, limit);
  const items = page.map(({ image_keys_json, ...row }) => ({
    ...row,
    has_log: Boolean(row.has_log),
    image_count: (JSON.parse(image_keys_json) as string[]).length,
  }));
  const last = page[page.length - 1];
  const nextCursor = results.length > limit && last ? encodeCursor(last.created_at, last.id) : null;
  return json({ items, nextCursor });
}

async function getReport(env: Env, id: string): Promise<ReportRow | null> {
  return env.DB.prepare("SELECT * FROM reports WHERE id = ?1").bind(id).first<ReportRow>();
}

async function reportDetail(env: Env, row: ReportRow): Promise<Response> {
  let details: string | null = null;
  if (row.details_r2_key) {
    const object = await env.BUCKET.get(row.details_r2_key);
    details = object ? await object.text() : null;
  }
  const images = (JSON.parse(row.image_keys_json) as string[])
    .map((key) => /\/image(\d)\.\w+$/.exec(key)?.[1])
    .filter((n): n is string => n !== undefined)
    .map(Number);
  return json({
    id: row.id,
    clientReportId: row.client_report_id,
    installId: row.install_id,
    kind: row.kind,
    status: row.status,
    createdAt: row.created_at,
    occurredAt: row.occurred_at,
    app: { version: row.app_version, build: row.app_build },
    system: { os: row.os, model: row.model, arch: row.arch, locale: row.locale },
    context: JSON.parse(row.context_json) as unknown,
    signature: row.signature,
    title: row.title,
    message: row.message,
    details,
    hasLog: row.log_r2_key !== null,
    images,
    attachmentsDropped: row.attachments_dropped === 1,
    githubIssueUrl: row.github_issue_url,
  });
}

async function downloadLog(env: Env, row: ReportRow): Promise<Response> {
  if (!row.log_r2_key) return notFound();
  const object = await env.BUCKET.get(row.log_r2_key);
  if (!object) return notFound();
  const text = object.body.pipeThrough(new DecompressionStream("gzip"));
  return new Response(text, {
    headers: withBaseHeaders({
      "Content-Type": "text/plain; charset=utf-8",
      "Content-Disposition": `attachment; filename="leanmac-${row.id}.log"`,
      "Content-Security-Policy": "default-src 'none'; sandbox",
    }),
  });
}

async function readText(env: Env, key: string | null, gzip = false): Promise<string | null> {
  if (!key) return null;
  const object = await env.BUCKET.get(key);
  if (!object) return null;
  if (!gzip) return object.text();
  return new Response(object.body.pipeThrough(new DecompressionStream("gzip"))).text();
}

async function downloadAiContext(url: URL, env: Env, row: ReportRow): Promise<Response> {
  const imageUrls = (JSON.parse(row.image_keys_json) as string[])
    .map((key) => /\/image(\d)\.\w+$/.exec(key)?.[1])
    .filter((n): n is string => n !== undefined)
    .map((n) => `${url.origin}/api/reports/${row.id}/images/${n}`);
  const markdown = buildAiContext({
    id: row.id,
    kind: row.kind,
    status: row.status,
    createdAt: row.created_at,
    occurredAt: row.occurred_at,
    appVersion: row.app_version,
    appBuild: row.app_build,
    os: row.os,
    model: row.model,
    arch: row.arch,
    locale: row.locale,
    installId: row.install_id,
    signature: row.signature,
    title: row.title,
    message: row.message,
    context: JSON.parse(row.context_json) as Record<string, unknown>,
    details: await readText(env, row.details_r2_key),
    log: await readText(env, row.log_r2_key, true),
    imageUrls,
  });
  return new Response(markdown, {
    headers: withBaseHeaders({
      "Content-Type": "text/markdown; charset=utf-8",
      "Content-Disposition": `attachment; filename="leanmac-${row.id}.md"`,
      "Content-Security-Policy": "default-src 'none'; sandbox",
    }),
  });
}

async function getImage(env: Env, row: ReportRow, index: string): Promise<Response> {
  const key = (JSON.parse(row.image_keys_json) as string[]).find((k) => k.startsWith(`reports/${row.id}/image${index}.`));
  if (!key) return notFound();
  const ext = key.slice(key.lastIndexOf(".") + 1);
  const contentType = IMAGE_CONTENT_TYPES[ext];
  if (!contentType) return notFound();
  const object = await env.BUCKET.get(key);
  if (!object) return notFound();
  return new Response(object.body, {
    headers: withBaseHeaders({
      "Content-Type": contentType,
      "Content-Disposition": `inline; filename="leanmac-${row.id}-image${index}.${ext}"`,
      "Content-Security-Policy": "default-src 'none'; sandbox",
      "Cross-Origin-Resource-Policy": "same-origin",
    }),
  });
}

async function readJsonBody(request: Request): Promise<Record<string, unknown> | null> {
  const type = (request.headers.get("Content-Type") ?? "").split(";")[0]!.trim().toLowerCase();
  if (type !== "application/json") return null;
  const length = Number(request.headers.get("Content-Length") ?? 0);
  if (length > 128 * 1024) return null;
  try {
    const text = await request.text();
    if (text.length > 128 * 1024) return null;
    const value: unknown = JSON.parse(text);
    return typeof value === "object" && value !== null && !Array.isArray(value) ? (value as Record<string, unknown>) : null;
  } catch {
    return null;
  }
}

async function updateStatus(request: Request, env: Env, row: ReportRow): Promise<Response> {
  const body = await readJsonBody(request);
  const status = body?.status;
  if (typeof status !== "string" || !STATUSES.has(status)) return error(400, "status: invalid");
  await env.DB.prepare("UPDATE reports SET status = ?1 WHERE id = ?2").bind(status, row.id).run();
  return json({ id: row.id, status });
}

async function postIssue(request: Request, env: Env, deps: Deps, row: ReportRow): Promise<Response> {
  if (row.github_issue_url) return json({ error: "issue_exists", url: row.github_issue_url }, 409);
  const body = await readJsonBody(request);
  const title = body?.title;
  const text = body?.body;
  if (typeof title !== "string" || title.trim().length === 0 || title.length > ISSUE_LIMITS.title) {
    return error(400, "title: invalid");
  }
  if (typeof text !== "string" || text.length > ISSUE_LIMITS.body) return error(400, "body: invalid");
  let url: string;
  try {
    url = await createIssue(deps, env.GITHUB_TOKEN, env.GITHUB_REPO, { title: title.trim(), body: text });
  } catch (e) {
    if (e instanceof GitHubError) return error(e.status, e.message);
    throw e;
  }
  await env.DB.prepare("UPDATE reports SET github_issue_url = ?1 WHERE id = ?2").bind(url, row.id).run();
  return json({ url }, 201);
}

async function listSignatures(url: URL, env: Env): Promise<Response> {
  const binds: string[] = [];
  const where: string[] = [];
  const kind = url.searchParams.get("kind");
  if (kind) {
    if (!KINDS.has(kind)) return error(400, "kind: invalid");
    binds.push(kind);
    where.push(`kind = ?${binds.length}`);
  }
  const version = url.searchParams.get("version");
  if (version) {
    if (version.length > 64) return error(400, "version: too long");
    binds.push(version);
    where.push(`app_version = ?${binds.length}`);
  }
  const { results } = await env.DB.prepare(
    `SELECT signature, kind, app_version, first_seen, last_seen, count, last_report_id FROM signatures
     ${where.length ? `WHERE ${where.join(" AND ")}` : ""}
     ORDER BY last_seen DESC LIMIT 200`,
  )
    .bind(...binds)
    .all();
  return json({ items: results });
}

/** Routes /api/... on the admin host. Returns 404 for anything unknown. */
export async function handleAdminApi(request: Request, url: URL, env: Env, deps: Deps): Promise<Response> {
  const method = request.method;
  const path = url.pathname;

  if (path === "/api/reports") return method === "GET" ? listReports(url, env) : error(405, "method_not_allowed");
  if (path === "/api/signatures") return method === "GET" ? listSignatures(url, env) : error(405, "method_not_allowed");

  const match = /^\/api\/reports\/([^/]+)(\/log|\/images\/([0-4])|\/github-issue|\/ai-context)?$/.exec(path);
  if (!match) return notFound();
  const id = match[1]!;
  if (!REPORT_ID_PATTERN.test(id)) return notFound();
  const row = await getReport(env, id);
  if (!row) return notFound();
  const sub = match[2];

  if (sub === undefined) {
    if (method === "GET") return reportDetail(env, row);
    if (method === "PATCH") return updateStatus(request, env, row);
    return error(405, "method_not_allowed");
  }
  if (sub === "/log") return method === "GET" ? downloadLog(env, row) : error(405, "method_not_allowed");
  if (sub === "/ai-context") return method === "GET" ? downloadAiContext(url, env, row) : error(405, "method_not_allowed");
  if (sub === "/github-issue") {
    if (method === "GET") return json(buildIssueDraft(row));
    if (method === "POST") return postIssue(request, env, deps, row);
    return error(405, "method_not_allowed");
  }
  return method === "GET" ? getImage(env, row, match[3]!) : error(405, "method_not_allowed");
}
