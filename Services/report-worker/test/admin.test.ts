// SPDX-License-Identifier: GPL-3.0-only
import { env } from "cloudflare:workers";
import { beforeAll, beforeEach, describe, expect, it } from "vitest";
import {
  CERTS_URL,
  CSRF_HEADERS,
  NOW,
  PNG,
  TEAM,
  adminRequest,
  ctx,
  detailsPart,
  form,
  gzip,
  jwksFetch,
  makeSigner,
  makeWorker,
  post,
  reportPart,
  resetState,
  signJwt,
  validClaims,
  validReport,
  type Part,
  type Signer,
} from "./helpers";

let signer: Signer;
let stranger: Signer;
let token: string;

beforeAll(async () => {
  signer = await makeSigner("kid-1");
  stranger = await makeSigner("kid-1"); // same kid, different key
  token = await signJwt(signer, validClaims());
});

beforeEach(resetState);

function admin(other?: typeof fetch) {
  return makeWorker(jwksFetch([signer], other));
}

async function seedReport(overrides: Record<string, unknown> = {}, withFiles = false): Promise<string> {
  const { worker } = makeWorker();
  const parts: [string, Part, string?][] = [reportPart(validReport(overrides))];
  if (withFiles) {
    parts.push(detailsPart());
    parts.push(["log", new Blob([await gzip("first line\nsecret-free log\n")], { type: "application/gzip" })]);
    parts.push(["image0", new Blob([PNG], { type: "image/png" })]);
  }
  const res = await post(worker, form(parts));
  expect(res.status).toBe(202);
  return ((await res.json()) as { id: string }).id;
}

describe("Access JWT", () => {
  async function status(tokenValue: string | null, path = "/api/reports"): Promise<number> {
    const { worker } = admin();
    const res = await worker.fetch(adminRequest(path, tokenValue), env, ctx());
    return res.status;
  }

  it("accepts a valid token", async () => {
    expect(await status(token)).toBe(200);
    expect(await status(token, "/")).toBe(200);
  });

  it("accepts aud as a string and a differently cased allowed email", async () => {
    expect(await status(await signJwt(signer, validClaims({ aud: "test-aud", email: "SECOND@example.COM" })))).toBe(200);
  });

  it("rejects a missing token", async () => {
    expect(await status(null)).toBe(403);
    expect(await status(null, "/")).toBe(403);
  });

  it("rejects malformed tokens", async () => {
    for (const bad of ["", "abc", "a.b.c", "a.b", `${token}x`]) {
      expect(await status(bad), bad).toBe(403);
    }
  });

  it("rejects a token signed by another key", async () => {
    expect(await status(await signJwt(stranger, validClaims()))).toBe(403);
  });

  it("rejects an unknown kid", async () => {
    const other = await makeSigner("kid-unknown");
    expect(await status(await signJwt(other, validClaims()))).toBe(403);
  });

  it("rejects alg none and HS256 headers", async () => {
    expect(await status(await signJwt(signer, validClaims(), { alg: "none" }))).toBe(403);
    expect(await status(await signJwt(signer, validClaims(), { alg: "HS256" }))).toBe(403);
  });

  it("rejects the wrong audience", async () => {
    expect(await status(await signJwt(signer, validClaims({ aud: ["other-aud"] })))).toBe(403);
  });

  it("rejects the wrong issuer", async () => {
    expect(await status(await signJwt(signer, validClaims({ iss: "https://evil.cloudflareaccess.com" })))).toBe(403);
  });

  it("rejects an expired token", async () => {
    const now = Math.floor(NOW / 1000);
    expect(await status(await signJwt(signer, validClaims({ exp: now - 120 })))).toBe(403);
    expect(await status(await signJwt(signer, validClaims({ exp: undefined })))).toBe(403);
  });

  it("rejects a token that is not valid yet", async () => {
    const now = Math.floor(NOW / 1000);
    expect(await status(await signJwt(signer, validClaims({ nbf: now + 600 })))).toBe(403);
  });

  it("rejects an email that is not allowed", async () => {
    expect(await status(await signJwt(signer, validClaims({ email: "someone@example.org" })))).toBe(403);
    expect(await status(await signJwt(signer, validClaims({ email: undefined })))).toBe(403);
  });

  it("returns 403 when the JWKS cannot be fetched", async () => {
    const { worker } = makeWorker(async () => new Response("down", { status: 500 }));
    const res = await worker.fetch(adminRequest("/api/reports", token), env, ctx());
    expect(res.status).toBe(403);
  });

  it("caches the JWKS between requests", async () => {
    const { worker, fetchMock } = admin();
    for (let i = 0; i < 3; i++) {
      expect((await worker.fetch(adminRequest("/api/reports", token), env, ctx())).status).toBe(200);
    }
    expect(fetchMock).toHaveBeenCalledTimes(1);
    expect(fetchMock.mock.calls[0]![0]).toBe(CERTS_URL);
  });

  it("returns 404 for unknown admin paths after auth", async () => {
    const { worker } = admin();
    expect((await worker.fetch(adminRequest("/api/nope", token), env, ctx())).status).toBe(404);
    expect((await worker.fetch(adminRequest("/index.html", token), env, ctx())).status).toBe(404);
  });

  it("uses the issuer derived from the team domain", () => {
    expect(TEAM).toBe(`https://${env.ACCESS_TEAM_DOMAIN}`);
  });
});

describe("dashboard", () => {
  it("serves self-contained HTML with a strict nonce CSP", async () => {
    const { worker } = admin();
    const res = await worker.fetch(adminRequest("/", token), env, ctx());
    expect(res.status).toBe(200);
    expect(res.headers.get("Content-Type")).toBe("text/html; charset=utf-8");
    const csp = res.headers.get("Content-Security-Policy")!;
    const nonce = /script-src 'nonce-([A-Za-z0-9+/=]+)'/.exec(csp)?.[1];
    expect(nonce).toBeTruthy();
    expect(csp).toContain("default-src 'none'");
    expect(csp).toContain("frame-ancestors 'none'");
    expect(csp).not.toContain("unsafe-inline");
    expect(res.headers.get("X-Content-Type-Options")).toBe("nosniff");
    const html = await res.text();
    expect(html).toContain(`<script nonce="${nonce}">`);
    expect(html).not.toMatch(/<script[^>]+src=/);
    expect(html).not.toContain("innerHTML");
  });

  it("uses a fresh nonce per request", async () => {
    const { worker } = admin();
    const a = (await worker.fetch(adminRequest("/", token), env, ctx())).headers.get("Content-Security-Policy");
    const b = (await worker.fetch(adminRequest("/", token), env, ctx())).headers.get("Content-Security-Policy");
    expect(a).not.toBe(b);
  });
});

describe("admin API", () => {
  it("lists reports with filters and cursor pagination", async () => {
    const ids: string[] = [];
    for (let i = 0; i < 5; i++) ids.push(await seedReport({ title: `Crash number ${i}` }));
    await seedReport({ kind: "user", signature: undefined, title: "Feedback 100%_done" });
    const { worker } = admin();

    const page1 = await (await worker.fetch(adminRequest("/api/reports?kind=crash&limit=2", token), env, ctx())).json<{
      items: { id: string; title: string }[];
      nextCursor: string | null;
    }>();
    expect(page1.items).toHaveLength(2);
    expect(page1.nextCursor).toBeTruthy();
    const seen = [...page1.items.map((r) => r.id)];
    let cursor = page1.nextCursor;
    while (cursor) {
      const page = await (
        await worker.fetch(adminRequest(`/api/reports?kind=crash&limit=2&cursor=${cursor}`, token), env, ctx())
      ).json<{ items: { id: string }[]; nextCursor: string | null }>();
      seen.push(...page.items.map((r) => r.id));
      cursor = page.nextCursor;
    }
    expect(seen.sort()).toEqual([...ids].sort());

    const search = await (await worker.fetch(adminRequest("/api/reports?q=100%25_", token), env, ctx())).json<{
      items: { title: string }[];
    }>();
    expect(search.items.map((r) => r.title)).toEqual(["Feedback 100%_done"]);

    // LIKE wildcards in the search are literal.
    const wildcard = await (await worker.fetch(adminRequest("/api/reports?q=%25", token), env, ctx())).json<{
      items: unknown[];
    }>();
    expect(wildcard.items).toHaveLength(1);

    const bad = await worker.fetch(adminRequest("/api/reports?kind=panic", token), env, ctx());
    expect(bad.status).toBe(400);
    const badCursor = await worker.fetch(adminRequest("/api/reports?cursor=bogus", token), env, ctx());
    expect(badCursor.status).toBe(400);
  });

  it("returns report detail with details text and without the IP hash", async () => {
    const id = await seedReport({}, true);
    const { worker } = admin();
    const res = await worker.fetch(adminRequest(`/api/reports/${id}`, token), env, ctx());
    expect(res.status).toBe(200);
    const detail = await res.json<Record<string, unknown>>();
    expect(detail).toMatchObject({ id, kind: "crash", hasLog: true, images: [0] });
    expect(detail.details).toContain("Thread 0 Crashed");
    expect(detail).not.toHaveProperty("ipHash");
    expect(JSON.stringify(detail)).not.toMatch(/[0-9a-f]{64}/);
  });

  it("returns 404 for unknown or malformed report ids", async () => {
    const { worker } = admin();
    expect((await worker.fetch(adminRequest("/api/reports/01JZZZZZZZZZZZZZZZZZZZZZZZ", token), env, ctx())).status).toBe(404);
    expect((await worker.fetch(adminRequest("/api/reports/..%2Fsecret", token), env, ctx())).status).toBe(404);
  });

  it("downloads the log gunzipped as a text attachment", async () => {
    const id = await seedReport({}, true);
    const { worker } = admin();
    const res = await worker.fetch(adminRequest(`/api/reports/${id}/log`, token), env, ctx());
    expect(res.status).toBe(200);
    expect(res.headers.get("Content-Type")).toBe("text/plain; charset=utf-8");
    expect(res.headers.get("Content-Disposition")).toBe(`attachment; filename="leanmac-${id}.log"`);
    expect(res.headers.get("X-Content-Type-Options")).toBe("nosniff");
    expect(await res.text()).toBe("first line\nsecret-free log\n");
  });

  it("downloads an investigation file with details, log, image links and the source version", async () => {
    const id = await seedReport({ context: { crashedVersion: "1.6.6" } }, true);
    const { worker } = admin();
    const res = await worker.fetch(adminRequest(`/api/reports/${id}/ai-context`, token), env, ctx());
    expect(res.status).toBe(200);
    expect(res.headers.get("Content-Type")).toBe("text/markdown; charset=utf-8");
    expect(res.headers.get("Content-Disposition")).toBe(`attachment; filename="leanmac-${id}.md"`);
    expect(res.headers.get("Content-Security-Policy")).toContain("sandbox");
    const md = await res.text();
    expect(md).toContain("| Source version | 1.6.6 |");
    expect(md).toContain("git switch --detach v1.6.6");
    expect(md).toContain("Thread 0 Crashed");
    expect(md).toContain("first line\nsecret-free log");
    expect(md).toContain(`/api/reports/${id}/images/0`);
    expect(md).not.toMatch(/[0-9a-f]{64}/);
    const post = await worker.fetch(adminRequest(`/api/reports/${id}/ai-context`, token, { method: "POST" }), env, ctx());
    expect(post.status).not.toBe(200);
  });

  it("serves images inline with nosniff and a sandbox CSP", async () => {
    const id = await seedReport({}, true);
    const { worker } = admin();
    const res = await worker.fetch(adminRequest(`/api/reports/${id}/images/0`, token), env, ctx());
    expect(res.status).toBe(200);
    expect(res.headers.get("Content-Type")).toBe("image/png");
    expect(res.headers.get("Content-Disposition")).toMatch(/^inline;/);
    expect(res.headers.get("X-Content-Type-Options")).toBe("nosniff");
    expect(res.headers.get("Content-Security-Policy")).toContain("sandbox");
    expect(new Uint8Array(await res.arrayBuffer())).toEqual(PNG);
    expect((await worker.fetch(adminRequest(`/api/reports/${id}/images/1`, token), env, ctx())).status).toBe(404);
  });

  it("changes the status with the CSRF header and a same-origin Origin", async () => {
    const id = await seedReport();
    const { worker } = admin();
    const res = await worker.fetch(
      adminRequest(`/api/reports/${id}`, token, { method: "PATCH", headers: CSRF_HEADERS, body: JSON.stringify({ status: "triaged" }) }),
      env,
      ctx(),
    );
    expect(res.status).toBe(200);
    const row = await env.DB.prepare("SELECT status FROM reports WHERE id = ?1").bind(id).first<{ status: string }>();
    expect(row!.status).toBe("triaged");

    const invalid = await worker.fetch(
      adminRequest(`/api/reports/${id}`, token, { method: "PATCH", headers: CSRF_HEADERS, body: JSON.stringify({ status: "done" }) }),
      env,
      ctx(),
    );
    expect(invalid.status).toBe(400);
  });

  it("rejects mutating calls without the CSRF header, with a foreign Origin or cross-site fetch metadata", async () => {
    const id = await seedReport();
    const { worker } = admin();
    const body = JSON.stringify({ status: "ignored" });
    const variants: Record<string, string>[] = [
      { Origin: CSRF_HEADERS.Origin, "Content-Type": "application/json" },
      { ...CSRF_HEADERS, "X-Requested-With": "XMLHttpRequest" },
      { ...CSRF_HEADERS, Origin: "https://evil.example" },
      { "X-Requested-With": "LeanMacAdmin", "Content-Type": "application/json" },
      { ...CSRF_HEADERS, "Sec-Fetch-Site": "cross-site" },
    ];
    for (const headers of variants) {
      const res = await worker.fetch(adminRequest(`/api/reports/${id}`, token, { method: "PATCH", headers, body }), env, ctx());
      expect(res.status, JSON.stringify(headers)).toBe(403);
    }
    const issue = await worker.fetch(
      adminRequest(`/api/reports/${id}/github-issue`, token, { method: "POST", body: JSON.stringify({ title: "t", body: "b" }) }),
      env,
      ctx(),
    );
    expect(issue.status).toBe(403);
    const row = await env.DB.prepare("SELECT status FROM reports WHERE id = ?1").bind(id).first<{ status: string }>();
    expect(row!.status).toBe("new");
  });

  it("lists signature groups with counts", async () => {
    await seedReport();
    await seedReport();
    await seedReport({ signature: "other" });
    const { worker } = admin();
    const res = await worker.fetch(adminRequest("/api/signatures", token), env, ctx());
    const { items } = await res.json<{ items: { signature: string; count: number }[] }>();
    expect(items.map((s) => [s.signature, s.count]).sort()).toEqual([
      ["EXC_BAD_ACCESS BatteryManager.refresh", 2],
      ["other", 1],
    ]);
  });
});

describe("GitHub issue", () => {
  const INSTALL = "6f1c2d3e-4a5b-4c6d-8e7f-001122334455";

  it("drafts an issue from safe fields only", async () => {
    const id = await seedReport({ message: "It froze when I opened the popover." }, true);
    const { worker } = admin();
    const draft = await (await worker.fetch(adminRequest(`/api/reports/${id}/github-issue`, token), env, ctx())).json<{
      title: string;
      body: string;
    }>();
    expect(draft.title).toMatch(/^\[crash\] Crash/);
    for (const expected of ["1.6.6 (28)", "15.2.0", "Mac15,6", "crash", "EXC_BAD_ACCESS BatteryManager.refresh", "It froze"]) {
      expect(draft.body).toContain(expected);
    }
    const ipHash = (await env.DB.prepare("SELECT ip_hash FROM reports WHERE id = ?1").bind(id).first<{ ip_hash: string }>())!.ip_hash;
    const all = JSON.stringify(draft);
    expect(all).not.toContain(INSTALL);
    expect(all).not.toContain(ipHash);
    expect(all).not.toContain("secret-free log");
    expect(all).not.toContain("Thread 0 Crashed");
  });

  it("creates the issue with the edited text and stores its URL", async () => {
    const id = await seedReport({}, true);
    const ipHash = (await env.DB.prepare("SELECT ip_hash FROM reports WHERE id = ?1").bind(id).first<{ ip_hash: string }>())!.ip_hash;
    const github = async () => Response.json({ html_url: "https://github.com/johnnychungg/LeanMac/issues/123" }, { status: 201 });
    const { worker, fetchMock } = admin(github);

    const res = await worker.fetch(
      adminRequest(`/api/reports/${id}/github-issue`, token, {
        method: "POST",
        headers: CSRF_HEADERS,
        body: JSON.stringify({ title: "  Edited title ", body: "Edited body" }),
      }),
      env,
      ctx(),
    );
    expect(res.status).toBe(201);
    expect(await res.json()).toEqual({ url: "https://github.com/johnnychungg/LeanMac/issues/123" });

    const call = fetchMock.mock.calls.find(([input]) => String(input).startsWith("https://api.github.com/"));
    expect(call).toBeDefined();
    const [input, init] = call!;
    expect(String(input)).toBe("https://api.github.com/repos/johnnychungg/LeanMac/issues");
    expect(init!.method).toBe("POST");
    const headers = new Headers(init!.headers);
    expect(headers.get("Authorization")).toBe("Bearer test-github-token");
    expect(headers.get("User-Agent")).toBeTruthy();
    const sent = String(init!.body);
    expect(JSON.parse(sent)).toEqual({ title: "Edited title", body: "Edited body" });
    expect(sent).not.toContain(INSTALL);
    expect(sent).not.toContain(ipHash);
    expect(sent).not.toContain("log");

    const row = await env.DB.prepare("SELECT github_issue_url FROM reports WHERE id = ?1").bind(id).first<{ github_issue_url: string }>();
    expect(row!.github_issue_url).toBe("https://github.com/johnnychungg/LeanMac/issues/123");

    const again = await worker.fetch(
      adminRequest(`/api/reports/${id}/github-issue`, token, {
        method: "POST",
        headers: CSRF_HEADERS,
        body: JSON.stringify({ title: "x", body: "y" }),
      }),
      env,
      ctx(),
    );
    expect(again.status).toBe(409);
  });

  it("reports GitHub failures without storing a URL", async () => {
    const id = await seedReport();
    const { worker } = admin(async () => new Response("{}", { status: 401 }));
    const res = await worker.fetch(
      adminRequest(`/api/reports/${id}/github-issue`, token, {
        method: "POST",
        headers: CSRF_HEADERS,
        body: JSON.stringify({ title: "t", body: "b" }),
      }),
      env,
      ctx(),
    );
    expect(res.status).toBe(502);
    const row = await env.DB.prepare("SELECT github_issue_url FROM reports WHERE id = ?1").bind(id).first<{ github_issue_url: string | null }>();
    expect(row!.github_issue_url).toBeNull();
  });

  it("refuses a response URL outside the configured repository", async () => {
    const id = await seedReport();
    const { worker } = admin(async () => Response.json({ html_url: "javascript:alert(1)" }, { status: 201 }));
    const res = await worker.fetch(
      adminRequest(`/api/reports/${id}/github-issue`, token, {
        method: "POST",
        headers: CSRF_HEADERS,
        body: JSON.stringify({ title: "t", body: "b" }),
      }),
      env,
      ctx(),
    );
    expect(res.status).toBe(502);
  });

  it("validates the title", async () => {
    const id = await seedReport();
    const { worker, fetchMock } = admin();
    const res = await worker.fetch(
      adminRequest(`/api/reports/${id}/github-issue`, token, {
        method: "POST",
        headers: CSRF_HEADERS,
        body: JSON.stringify({ title: "", body: "b" }),
      }),
      env,
      ctx(),
    );
    expect(res.status).toBe(400);
    expect(fetchMock.mock.calls.some(([input]) => new URL(String(input)).hostname === "api.github.com")).toBe(false);
  });
});
