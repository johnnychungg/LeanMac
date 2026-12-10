// SPDX-License-Identifier: GPL-3.0-only
//
// Verifies the Cloudflare Access JWT (Cf-Access-Jwt-Assertion) on every admin request.
// Access already blocks unauthenticated traffic at the edge; this check makes the Worker
// safe even if the Access application is misconfigured or removed.

import type { Env } from "../env";

const CLOCK_SKEW_SECONDS = 60;
const JWKS_TTL_MS = 60 * 60 * 1000;
const JWKS_MIN_REFRESH_MS = 30 * 1000;

interface Jwk extends JsonWebKey {
  kid?: string;
}

interface CachedKeys {
  url: string;
  fetchedAt: number;
  keys: Map<string, CryptoKey>;
}

export interface AccessIdentity {
  email: string;
}

export class AccessError extends Error {}

function base64UrlDecode(input: string): Uint8Array {
  if (!/^[A-Za-z0-9_-]*$/.test(input)) throw new AccessError("bad encoding");
  const padded = input.replace(/-/g, "+").replace(/_/g, "/") + "===".slice((input.length + 3) % 4);
  const binary = atob(padded);
  const out = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) out[i] = binary.charCodeAt(i);
  return out;
}

function decodeJson(segment: string): Record<string, unknown> {
  const value: unknown = JSON.parse(new TextDecoder().decode(base64UrlDecode(segment)));
  if (typeof value !== "object" || value === null || Array.isArray(value)) throw new AccessError("bad json");
  return value as Record<string, unknown>;
}

/** Accepts "team.cloudflareaccess.com" or "https://team.cloudflareaccess.com". */
export function teamOrigin(domain: string): string {
  let host = domain.trim().replace(/^https:\/\//i, "").toLowerCase();
  while (host.endsWith("/")) host = host.slice(0, -1);
  if (!/^[a-z0-9-]+(\.[a-z0-9-]+)+$/.test(host)) throw new AccessError("ACCESS_TEAM_DOMAIN is invalid");
  return `https://${host}`;
}

export function allowedEmails(list: string): Set<string> {
  return new Set(
    list
      .split(",")
      .map((e) => e.trim().toLowerCase())
      .filter((e) => e.length > 0),
  );
}

/** Verifies Access JWTs. Holds a JWKS cache; create one per isolate. */
export class AccessVerifier {
  private cache: CachedKeys | null = null;

  constructor(
    private readonly fetchFn: typeof fetch,
    private readonly now: () => number,
  ) {}

  private async loadKeys(url: string, force: boolean): Promise<Map<string, CryptoKey>> {
    const now = this.now();
    const cached = this.cache;
    if (cached && cached.url === url) {
      const age = now - cached.fetchedAt;
      if (!force && age < JWKS_TTL_MS) return cached.keys;
      if (force && age < JWKS_MIN_REFRESH_MS) return cached.keys;
    }
    const response = await this.fetchFn(url, { headers: { Accept: "application/json" } });
    if (!response.ok) throw new AccessError("jwks fetch failed");
    const body = (await response.json()) as { keys?: Jwk[] };
    const keys = new Map<string, CryptoKey>();
    for (const jwk of body.keys ?? []) {
      if (jwk.kty !== "RSA" || !jwk.kid) continue;
      if (jwk.alg !== undefined && jwk.alg !== "RS256") continue;
      const key = await crypto.subtle.importKey(
        "jwk",
        { kty: "RSA", n: jwk.n, e: jwk.e, alg: "RS256", ext: true },
        { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
        false,
        ["verify"],
      );
      keys.set(jwk.kid, key);
    }
    this.cache = { url, fetchedAt: now, keys };
    return keys;
  }

  /** Throws AccessError for any invalid token, including malformed encodings. */
  async verify(token: string | null, env: Env): Promise<AccessIdentity> {
    try {
      return await this.verifyToken(token, env);
    } catch (e) {
      if (e instanceof AccessError) throw e;
      throw new AccessError("invalid token");
    }
  }

  private async verifyToken(token: string | null, env: Env): Promise<AccessIdentity> {
    if (!token) throw new AccessError("missing token");
    if (!env.ACCESS_AUD) throw new AccessError("ACCESS_AUD is not set");
    const origin = teamOrigin(env.ACCESS_TEAM_DOMAIN ?? "");

    const parts = token.split(".");
    if (parts.length !== 3) throw new AccessError("malformed token");
    const [headerB64, payloadB64, signatureB64] = parts as [string, string, string];
    const header = decodeJson(headerB64);
    if (header.alg !== "RS256" || typeof header.kid !== "string") throw new AccessError("unsupported token");

    const certsUrl = `${origin}/cdn-cgi/access/certs`;
    let key = (await this.loadKeys(certsUrl, false)).get(header.kid);
    if (!key) key = (await this.loadKeys(certsUrl, true)).get(header.kid);
    if (!key) throw new AccessError("unknown key");

    const valid = await crypto.subtle.verify(
      "RSASSA-PKCS1-v1_5",
      key,
      base64UrlDecode(signatureB64),
      new TextEncoder().encode(`${headerB64}.${payloadB64}`),
    );
    if (!valid) throw new AccessError("bad signature");

    const payload = decodeJson(payloadB64);
    const nowSeconds = Math.floor(this.now() / 1000);

    const aud = payload.aud;
    const audiences = Array.isArray(aud) ? aud : [aud];
    if (!audiences.includes(env.ACCESS_AUD)) throw new AccessError("wrong audience");
    if (payload.iss !== origin) throw new AccessError("wrong issuer");
    if (typeof payload.exp !== "number" || payload.exp + CLOCK_SKEW_SECONDS < nowSeconds) {
      throw new AccessError("expired");
    }
    if (payload.nbf !== undefined && (typeof payload.nbf !== "number" || payload.nbf - CLOCK_SKEW_SECONDS > nowSeconds)) {
      throw new AccessError("not yet valid");
    }
    if (typeof payload.email !== "string") throw new AccessError("no email");
    const email = payload.email.trim().toLowerCase();
    if (!allowedEmails(env.ADMIN_EMAILS ?? "").has(email)) throw new AccessError("email not allowed");
    return { email };
  }
}
