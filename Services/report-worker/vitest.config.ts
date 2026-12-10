// SPDX-License-Identifier: GPL-3.0-only
import { cloudflareTest, readD1Migrations } from "@cloudflare/vitest-pool-workers";
import { defineConfig } from "vitest/config";

export default defineConfig(async () => {
  const migrations = await readD1Migrations("./migrations");
  return {
    plugins: [
      cloudflareTest({
        wrangler: { configPath: "./wrangler.jsonc" },
        miniflare: {
          // Test-only values; the deployed Worker gets these from `wrangler secret put` and vars.
          bindings: {
            TEST_MIGRATIONS: migrations,
            IP_SALT: "test-salt",
            GITHUB_TOKEN: "test-github-token",
            ADMIN_EMAILS: "admin@example.com, Second@Example.com",
            ACCESS_TEAM_DOMAIN: "example-team.cloudflareaccess.com",
            ACCESS_AUD: "test-aud",
          },
        },
      }),
    ],
    test: {
      setupFiles: ["./test/apply-migrations.ts"],
    },
  };
});
