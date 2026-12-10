// SPDX-License-Identifier: GPL-3.0-only
// Contract test: the exact multipart body the Swift app builds (ReportPayload.multipartBody) must be accepted.
// Regenerate the fixture after changing the client:
//   LEANMAC_WRITE_CONTRACT_FIXTURE=$PWD/Services/report-worker/test/fixtures/swift-client.ts swift test --filter ContractFixture
import { env } from "cloudflare:workers";
import { beforeEach, describe, expect, it } from "vitest";
import { SWIFT_CLIENT_BODY_BASE64, SWIFT_CLIENT_CONTENT_TYPE } from "./fixtures/swift-client";
import { ctx, ingestRequest, makeWorker, r2Keys, resetState } from "./helpers";

const { worker } = makeWorker();

beforeEach(resetState);

function body(): Uint8Array {
  return Uint8Array.from(atob(SWIFT_CLIENT_BODY_BASE64), (c) => c.charCodeAt(0));
}

describe("Swift client contract", () => {
  it("accepts the request the app sends and stores every part", async () => {
    const bytes = body();
    const res = await worker.fetch(
      ingestRequest(bytes, { "Content-Type": SWIFT_CLIENT_CONTENT_TYPE, "Content-Length": String(bytes.byteLength) }),
      env,
      ctx(),
    );
    expect(res.status).toBe(202);
    const { id } = (await res.json()) as { id: string };
    const row = await env.DB.prepare("SELECT * FROM reports WHERE id = ?1").bind(id).first<Record<string, unknown>>();
    expect(row).toMatchObject({
      kind: "crash",
      app_version: "1.7.0",
      app_build: 29,
      os: "26.2.0",
      model: "Mac15,6",
      signature: "crash:EXC_BAD_ACCESS:0123456789abcdef",
    });
    expect(await r2Keys(`reports/${id}/`)).toEqual(
      [`reports/${id}/details.txt`, `reports/${id}/image0.png`, `reports/${id}/log.gz`].sort(),
    );

    // The client retries with the same clientReportId: no duplicate.
    const again = await worker.fetch(
      ingestRequest(body(), { "Content-Type": SWIFT_CLIENT_CONTENT_TYPE }),
      env,
      ctx(),
    );
    expect(again.status).toBe(200);
    expect(((await again.json()) as { id: string }).id).toBe(id);
  });
});
