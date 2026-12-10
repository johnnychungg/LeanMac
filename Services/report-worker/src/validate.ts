// SPDX-License-Identifier: GPL-3.0-only
//
// Strict validation of the `report` JSON part. Error messages name the field and the rule,
// never the submitted value. Text length limits count Unicode code points after control
// characters have been stripped.

export type ReportKind = "crash" | "error" | "user";

export interface ReportInput {
  schema: 1;
  clientReportId: string;
  installId: string;
  kind: ReportKind;
  occurredAt: string;
  app: { version: string; build: number };
  system: { os: string; model: string; arch: string; locale: string };
  context: Record<string, string | number | boolean | null>;
  signature: string | null;
  title: string;
  message: string;
  details: string | null;
}

export class ValidationError extends Error {}

const TOP_LEVEL_KEYS = new Set([
  "schema",
  "clientReportId",
  "installId",
  "kind",
  "occurredAt",
  "app",
  "system",
  "context",
  "signature",
  "title",
  "message",
  "details",
]);

const UUID_V4 = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const SEMVER =
  /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?$/;
const ISO_8601 = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,9})?(?:Z|[+-]\d{2}:?\d{2})$/;
const OS_VERSION = /^\d{1,3}(?:\.\d{1,4}){0,3}$/;
const MODEL = /^[A-Za-z0-9,._ -]{1,64}$/;
const ARCH = /^[A-Za-z0-9_]{1,16}$/;
const LOCALE = /^[A-Za-z0-9_@.=-]{1,64}$/;
const CONTEXT_KEY = /^[A-Za-z0-9_.-]{1,64}$/;

export const LIMITS = {
  contextKeys: 40,
  contextString: 200,
  signature: 200,
  title: 200,
  message: 20_000,
  details: 200_000,
} as const;

// C0 controls except \t (0x09) and \n (0x0A), DEL, and C1 controls. \r is stripped too.
// eslint-disable-next-line no-control-regex
const CONTROL_CHARS = /[\u0000-\u0008\u000B-\u001F\u007F-\u009F]/g;

export function stripControl(text: string): string {
  return text.replace(CONTROL_CHARS, "");
}

function codePoints(text: string): number {
  let n = 0;
  for (const _ of text) n++;
  return n;
}

function isPlainObject(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function fail(message: string): never {
  throw new ValidationError(message);
}

function requireKeys(obj: Record<string, unknown>, allowed: string[], field: string): void {
  for (const key of Object.keys(obj)) {
    if (!allowed.includes(key)) fail(`${field}: unknown key`);
  }
}

function text(value: unknown, field: string, max: number, opts: { allowEmpty?: boolean } = {}): string {
  if (typeof value !== "string") fail(`${field}: must be a string`);
  const cleaned = stripControl(value);
  if (!opts.allowEmpty && cleaned.trim().length === 0) fail(`${field}: must not be empty`);
  if (codePoints(cleaned) > max) fail(`${field}: longer than ${max} characters`);
  return cleaned;
}

function pattern(value: unknown, field: string, re: RegExp): string {
  if (typeof value !== "string" || !re.test(value)) fail(`${field}: invalid format`);
  return value;
}

/** Validates and normalizes a parsed `report` part. Throws ValidationError. */
export function validateReport(raw: unknown): ReportInput {
  if (!isPlainObject(raw)) fail("report: must be a JSON object");
  for (const key of Object.keys(raw)) {
    if (!TOP_LEVEL_KEYS.has(key)) fail("report: unknown top-level key");
  }

  if (raw.schema !== 1) fail("schema: unsupported version");

  const clientReportId = pattern(raw.clientReportId, "clientReportId", UUID_V4).toLowerCase();
  const installId = pattern(raw.installId, "installId", UUID_V4).toLowerCase();

  const kind = raw.kind;
  if (kind !== "crash" && kind !== "error" && kind !== "user") fail("kind: must be crash, error or user");

  const occurredAt = pattern(raw.occurredAt, "occurredAt", ISO_8601);
  if (Number.isNaN(Date.parse(occurredAt))) fail("occurredAt: invalid date");

  const app = raw.app;
  if (!isPlainObject(app)) fail("app: must be an object");
  requireKeys(app, ["version", "build"], "app");
  if (typeof app.version !== "string" || app.version.length > 64 || !SEMVER.test(app.version)) {
    fail("app.version: must be a semantic version");
  }
  if (typeof app.build !== "number" || !Number.isSafeInteger(app.build) || app.build < 0) {
    fail("app.build: must be a non-negative integer");
  }

  const system = raw.system;
  if (!isPlainObject(system)) fail("system: must be an object");
  requireKeys(system, ["os", "model", "arch", "locale"], "system");
  const os = pattern(system.os, "system.os", OS_VERSION);
  const model = pattern(system.model, "system.model", MODEL);
  const arch = pattern(system.arch, "system.arch", ARCH);
  const locale = pattern(system.locale, "system.locale", LOCALE);

  const context: Record<string, string | number | boolean | null> = {};
  if (raw.context !== undefined) {
    if (!isPlainObject(raw.context)) fail("context: must be an object");
    const entries = Object.entries(raw.context);
    if (entries.length > LIMITS.contextKeys) fail(`context: more than ${LIMITS.contextKeys} keys`);
    for (const [key, value] of entries) {
      if (!CONTEXT_KEY.test(key)) fail("context: invalid key");
      if (typeof value === "string") {
        context[key] = text(value, "context value", LIMITS.contextString, { allowEmpty: true });
      } else if (typeof value === "number") {
        if (!Number.isFinite(value)) fail("context value: must be finite");
        context[key] = value;
      } else if (typeof value === "boolean" || value === null) {
        context[key] = value;
      } else {
        fail("context value: must be a scalar");
      }
    }
  }

  let signature: string | null = null;
  if (raw.signature !== undefined && raw.signature !== null) {
    signature = text(raw.signature, "signature", LIMITS.signature);
  }
  if (signature === null && kind !== "user") fail("signature: required for crash and error reports");

  const title = text(raw.title, "title", LIMITS.title);
  const message = text(raw.message, "message", LIMITS.message, { allowEmpty: true });

  let details: string | null = null;
  if (raw.details !== undefined && raw.details !== null) {
    details = text(raw.details, "details", LIMITS.details, { allowEmpty: true });
    if (details.length === 0) details = null;
  }

  return {
    schema: 1,
    clientReportId,
    installId,
    kind,
    occurredAt,
    app: { version: app.version, build: app.build },
    system: { os, model, arch, locale },
    context,
    signature,
    title,
    message,
    details,
  };
}
