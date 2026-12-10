// SPDX-License-Identifier: GPL-3.0-only
import { env } from "cloudflare:workers";
import { vi } from "vitest";
import { createWorker, type ReportWorker } from "../src/index";

export const INGEST = "https://leanmac-report.johnnychung.vip";
export const ADMIN = "https://leanmac-admin.johnnychung.vip";
export const TEAM = "https://example-team.cloudflareaccess.com";
export const CERTS_URL = `${TEAM}/cdn-cgi/access/certs`;
/** 2026-12-10T12:00:00Z */
export const NOW = Date.UTC(2026, 11, 10, 12, 0, 0);

export type FetchMock = ReturnType<typeof vi.fn<typeof fetch>>;

export function makeWorker(fetchImpl?: typeof fetch, now: () => number = () => NOW): {
  worker: ReportWorker;
  fetchMock: FetchMock;
} {
  const fetchMock = vi.fn<typeof fetch>(
    fetchImpl ??
      (async () => {
        throw new Error("unexpected fetch");
      }),
  );
  return { worker: createWorker({ fetch: fetchMock, now }), fetchMock };
}

export function ctx(): ExecutionContext {
  return { waitUntil() {}, passThroughOnException() {}, props: {} } as unknown as ExecutionContext;
}

/** Empties D1 tables and the R2 bucket between tests. */
export async function resetState(): Promise<void> {
  await env.DB.batch([
    env.DB.prepare("DELETE FROM reports"),
    env.DB.prepare("DELETE FROM signatures"),
    env.DB.prepare("DELETE FROM counters"),
  ]);
  for (;;) {
    const listed = await env.BUCKET.list();
    if (listed.objects.length === 0) break;
    await env.BUCKET.delete(listed.objects.map((o) => o.key));
  }
}

export async function r2Keys(prefix = ""): Promise<string[]> {
  const listed = await env.BUCKET.list({ prefix });
  return listed.objects.map((o) => o.key).sort();
}

// ---------------------------------------------------------------------------------------------
// Ingest payloads

let counter = 0;
export function uuid(): string {
  return crypto.randomUUID();
}

export function validReport(overrides: Record<string, unknown> = {}): Record<string, unknown> {
  counter++;
  return {
    schema: 1,
    clientReportId: uuid(),
    installId: "6f1c2d3e-4a5b-4c6d-8e7f-001122334455",
    kind: "crash",
    occurredAt: "2026-12-10T11:59:00Z",
    app: { version: "1.6.6", build: 28 },
    system: { os: "15.2.0", model: "Mac15,6", arch: "arm64", locale: "en_US" },
    context: { helperInstalled: true, devBuild: false, uptimeSeconds: 1234 },
    signature: "EXC_BAD_ACCESS BatteryManager.refresh",
    title: `Crash ${counter}`,
    message: "The app quit unexpectedly.",
    ...overrides,
  };
}

export const PNG = new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 13, 73, 72, 68, 82]);
export const JPEG = new Uint8Array([0xff, 0xd8, 0xff, 0xe0, 0, 16, 74, 70, 73, 70, 0]);

export async function gzip(text: string): Promise<Uint8Array> {
  const stream = new Blob([text]).stream().pipeThrough(new CompressionStream("gzip"));
  return new Uint8Array(await new Response(stream).arrayBuffer());
}

export type Part = string | Blob;

export function form(parts: [string, Part, string?][]): FormData {
  const fd = new FormData();
  for (const [name, value, filename] of parts) {
    if (typeof value === "string") fd.append(name, value);
    else fd.append(name, value, filename ?? name);
  }
  return fd;
}

export function reportPart(report: unknown): [string, Part] {
  return ["report", JSON.stringify(report)];
}

export const DETAILS = "Thread 0 Crashed:\n0 LeanMac BatteryManager.refresh";

export function detailsPart(text: string | Uint8Array = DETAILS, type = "text/plain; charset=utf-8"): [string, Part, string] {
  return ["details", new Blob([text], { type }), "details.txt"];
}

export function ingestRequest(body: BodyInit, headers: Record<string, string> = {}): Request {
  return new Request(`${INGEST}/v1/reports`, {
    method: "POST",
    body,
    headers: { "CF-Connecting-IP": "203.0.113.7", ...headers },
  });
}

export async function post(worker: ReportWorker, fd: FormData, headers: Record<string, string> = {}): Promise<Response> {
  return worker.fetch(ingestRequest(fd, headers), env, ctx());
}

// ---------------------------------------------------------------------------------------------
// Cloudflare Access JWTs

export interface Signer {
  kid: string;
  privateKey: CryptoKey;
  jwk: JsonWebKey & { kid: string };
}

export async function makeSigner(kid: string): Promise<Signer> {
  const pair = (await crypto.subtle.generateKey(
    { name: "RSASSA-PKCS1-v1_5", modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: "SHA-256" },
    true,
    ["sign", "verify"],
  )) as CryptoKeyPair;
  const exported = (await crypto.subtle.exportKey("jwk", pair.publicKey)) as JsonWebKey;
  return { kid, privateKey: pair.privateKey, jwk: { kty: "RSA", n: exported.n, e: exported.e, alg: "RS256", kid } };
}

function b64url(bytes: Uint8Array | string): string {
  const raw = typeof bytes === "string" ? new TextEncoder().encode(bytes) : bytes;
  let binary = "";
  for (const b of raw) binary += String.fromCharCode(b);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

export async function signJwt(signer: Signer, claims: Record<string, unknown>, header: Record<string, unknown> = {}): Promise<string> {
  const h = b64url(JSON.stringify({ alg: "RS256", kid: signer.kid, typ: "JWT", ...header }));
  const p = b64url(JSON.stringify(claims));
  const sig = await crypto.subtle.sign("RSASSA-PKCS1-v1_5", signer.privateKey, new TextEncoder().encode(`${h}.${p}`));
  return `${h}.${p}.${b64url(new Uint8Array(sig))}`;
}

export function validClaims(overrides: Record<string, unknown> = {}): Record<string, unknown> {
  const now = Math.floor(NOW / 1000);
  return {
    aud: ["test-aud"],
    iss: TEAM,
    email: "admin@example.com",
    iat: now - 10,
    nbf: now - 10,
    exp: now + 3600,
    sub: "user-id",
    ...overrides,
  };
}

/** A fetch stub serving the JWKS and delegating everything else to `other`. */
export function jwksFetch(signers: Signer[], other?: typeof fetch): typeof fetch {
  return async (input, init) => {
    const url = typeof input === "string" ? input : input instanceof URL ? input.href : input.url;
    if (url === CERTS_URL) {
      return Response.json({ keys: signers.map((s) => s.jwk), public_cert: { kid: "x", cert: "unused" } });
    }
    if (other) return other(input, init);
    throw new Error(`unexpected fetch ${url}`);
  };
}

export function adminRequest(path: string, token: string | null, init: RequestInit = {}): Request {
  const headers = new Headers(init.headers);
  if (token !== null) headers.set("Cf-Access-Jwt-Assertion", token);
  return new Request(`${ADMIN}${path}`, { ...init, headers });
}

export const CSRF_HEADERS = {
  "X-Requested-With": "LeanMacAdmin",
  Origin: ADMIN,
  "Content-Type": "application/json",
};
