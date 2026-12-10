// SPDX-License-Identifier: GPL-3.0-only
//
// LeanMac report Worker. One Worker, two hostnames:
//   INGEST_HOST: POST /v1/reports, GET /v1/health (public)
//   ADMIN_HOST:  GET / dashboard and /api/... (Cloudflare Access + JWT check in the Worker)
// Any other host or path is 404.

import { AccessError, AccessVerifier } from "./admin/access";
import { csrfOk, handleAdminApi } from "./admin/api";
import { dashboardResponse } from "./admin/dashboard";
import type { Deps, Env } from "./env";
import { error, json, notFound } from "./http";
import { handleIngest } from "./ingest";
import { runRetention } from "./retention";

export type { Env } from "./env";

export interface ReportWorker {
  fetch(request: Request, env: Env, ctx: ExecutionContext): Promise<Response>;
  scheduled(controller: ScheduledController, env: Env, ctx: ExecutionContext): Promise<void>;
}

async function handleIngestHost(request: Request, url: URL, env: Env, deps: Deps): Promise<Response> {
  if (url.pathname === "/v1/reports") {
    if (request.method !== "POST") return error(405, "method_not_allowed", { Allow: "POST" });
    return handleIngest(request, env, deps);
  }
  if (url.pathname === "/v1/health") {
    if (request.method !== "GET" && request.method !== "HEAD") return error(405, "method_not_allowed", { Allow: "GET" });
    return json({ ok: true });
  }
  return notFound();
}

async function handleAdminHost(
  request: Request,
  url: URL,
  env: Env,
  deps: Deps,
  verifier: AccessVerifier,
): Promise<Response> {
  const isDashboard = url.pathname === "/";
  const isApi = url.pathname.startsWith("/api/");
  if (!isDashboard && !isApi) return notFound();

  try {
    await verifier.verify(request.headers.get("Cf-Access-Jwt-Assertion"), env);
  } catch (e) {
    if (e instanceof AccessError) return error(403, "forbidden");
    throw e;
  }

  if (isDashboard) {
    return request.method === "GET" ? dashboardResponse() : error(405, "method_not_allowed", { Allow: "GET" });
  }
  const mutating = request.method !== "GET" && request.method !== "HEAD";
  if (mutating && !csrfOk(request, env)) return error(403, "csrf_check_failed");
  return handleAdminApi(request, url, env, deps);
}

/** Builds the Worker with injectable network and clock (tests pass their own). */
export function createWorker(deps: Deps): ReportWorker {
  const verifier = new AccessVerifier(deps.fetch, deps.now);
  return {
    async fetch(request, env) {
      const url = new URL(request.url);
      const host = url.hostname.toLowerCase();
      try {
        if (host === env.INGEST_HOST) return await handleIngestHost(request, url, env, deps);
        if (host === env.ADMIN_HOST) return await handleAdminHost(request, url, env, deps, verifier);
        return notFound();
      } catch (e) {
        // Log the error type only; messages may contain request data.
        console.error("unhandled error", e instanceof Error ? e.name : typeof e);
        return error(500, "internal_error");
      }
    },
    async scheduled(_controller, env) {
      const result = await runRetention(env, deps.now());
      console.log("retention", JSON.stringify(result));
    },
  };
}

const worker = createWorker({
  fetch: (input, init) => fetch(input, init),
  now: () => Date.now(),
});

export default {
  fetch: (request, env, ctx) => worker.fetch(request, env, ctx),
  scheduled: (controller, env, ctx) => worker.scheduled(controller, env, ctx),
} satisfies ExportedHandler<Env>;
