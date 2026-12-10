// SPDX-License-Identifier: GPL-3.0-only
//
// GitHub issue creation from the admin dashboard. The draft contains only fields that are safe
// to publish; logs, images, the install id and the IP hash are never included.

import type { Deps } from "./env";

export const ISSUE_LIMITS = { title: 256, body: 60_000 } as const;
const REPO_PATTERN = /^[A-Za-z0-9-]{1,39}\/[A-Za-z0-9._-]{1,100}$/;

export interface DraftSource {
  id: string;
  kind: string;
  app_version: string;
  app_build: number;
  os: string;
  model: string;
  arch: string;
  signature: string | null;
  title: string;
  message: string;
}

export interface IssueDraft {
  title: string;
  body: string;
}

/** Wraps untrusted text in a fence that cannot be closed from inside. */
function fenced(text: string): string {
  let fence = "```";
  while (text.includes(fence)) fence += "`";
  return `${fence}text\n${text}\n${fence}`;
}

export function buildIssueDraft(report: DraftSource): IssueDraft {
  const lines = [
    `Reported through LeanMac error reporting (report \`${report.id}\`).`,
    "",
    "| Field | Value |",
    "| --- | --- |",
    `| Kind | ${report.kind} |`,
    `| App version | ${report.app_version} (${report.app_build}) |`,
    `| macOS | ${report.os} |`,
    `| Model | ${report.model} (${report.arch}) |`,
  ];
  if (report.signature) lines.push("", "Signature:", "", fenced(report.signature));
  if (report.message.trim().length > 0) lines.push("", "Message:", "", fenced(report.message));
  const body = lines.join("\n");
  const prefix = report.kind === "user" ? "[Feedback]" : `[${report.kind}]`;
  return {
    title: `${prefix} ${report.title}`.slice(0, ISSUE_LIMITS.title),
    body: body.length > ISSUE_LIMITS.body ? body.slice(0, ISSUE_LIMITS.body) : body,
  };
}

export class GitHubError extends Error {
  constructor(
    readonly status: number,
    message: string,
  ) {
    super(message);
  }
}

/** Creates the issue and returns its html_url. */
export async function createIssue(
  deps: Deps,
  token: string | undefined,
  repo: string,
  draft: IssueDraft,
): Promise<string> {
  if (!token) throw new GitHubError(503, "GITHUB_TOKEN is not set");
  if (!REPO_PATTERN.test(repo)) throw new GitHubError(503, "GITHUB_REPO is invalid");
  const response = await deps.fetch(`https://api.github.com/repos/${repo}/issues`, {
    method: "POST",
    headers: {
      Authorization: `Bearer ${token}`,
      Accept: "application/vnd.github+json",
      "X-GitHub-Api-Version": "2022-11-28",
      "User-Agent": "leanmac-report-worker",
      "Content-Type": "application/json",
    },
    body: JSON.stringify({ title: draft.title, body: draft.body }),
  });
  if (!response.ok) throw new GitHubError(502, `github_error_${response.status}`);
  const result = (await response.json()) as { html_url?: unknown };
  const url = result.html_url;
  const expected = `https://github.com/${repo}/issues/`;
  if (typeof url !== "string" || !url.toLowerCase().startsWith(expected.toLowerCase()) || !/^\d+$/.test(url.slice(expected.length))) {
    throw new GitHubError(502, "github_unexpected_response");
  }
  return url;
}
