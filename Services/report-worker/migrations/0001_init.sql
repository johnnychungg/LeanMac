-- SPDX-License-Identifier: GPL-3.0-only
-- Initial schema for LeanMac error reports.

CREATE TABLE reports (
    id TEXT PRIMARY KEY,                      -- ULID, time-sortable
    client_report_id TEXT NOT NULL UNIQUE,    -- idempotency key chosen by the client
    install_id TEXT NOT NULL,                 -- random per install; rate-limit key only
    kind TEXT NOT NULL CHECK (kind IN ('crash', 'error', 'user')),
    status TEXT NOT NULL DEFAULT 'new' CHECK (status IN ('new', 'triaged', 'resolved', 'ignored')),
    created_at INTEGER NOT NULL,              -- server receive time, Unix epoch milliseconds
    occurred_at TEXT NOT NULL,                -- client-reported ISO-8601 time
    app_version TEXT NOT NULL,
    app_build INTEGER NOT NULL,
    os TEXT NOT NULL,
    model TEXT NOT NULL,
    arch TEXT NOT NULL,
    locale TEXT NOT NULL,
    context_json TEXT NOT NULL DEFAULT '{}',
    signature TEXT,
    title TEXT NOT NULL,
    message TEXT NOT NULL,
    details_r2_key TEXT,
    log_r2_key TEXT,
    image_keys_json TEXT NOT NULL DEFAULT '[]',
    github_issue_url TEXT,
    ip_hash TEXT NOT NULL,
    attachments_dropped INTEGER NOT NULL DEFAULT 0  -- 1 when the signature cap kept only metadata
);

CREATE INDEX reports_created ON reports (created_at DESC, id DESC);
CREATE INDEX reports_kind_created ON reports (kind, created_at DESC, id DESC);
CREATE INDEX reports_status_created ON reports (status, created_at DESC, id DESC);
CREATE INDEX reports_signature_created ON reports (signature, created_at DESC, id DESC);
CREATE INDEX reports_version_created ON reports (app_version, created_at DESC, id DESC);
-- Signature cap lookup: full reports still stored per signature, kind and version.
CREATE INDEX reports_signature_cap ON reports (signature, kind, app_version, attachments_dropped);

CREATE TABLE signatures (
    signature TEXT NOT NULL,
    kind TEXT NOT NULL,
    app_version TEXT NOT NULL,
    first_seen INTEGER NOT NULL,              -- epoch milliseconds
    last_seen INTEGER NOT NULL,
    count INTEGER NOT NULL,                   -- every report received, stored in full or not
    last_report_id TEXT NOT NULL,
    PRIMARY KEY (signature, kind, app_version)
);

CREATE INDEX signatures_last_seen ON signatures (last_seen DESC);

CREATE TABLE counters (
    scope TEXT NOT NULL CHECK (scope IN ('install', 'ip', 'global')),
    key TEXT NOT NULL,
    day TEXT NOT NULL,                        -- UTC date, YYYY-MM-DD
    count INTEGER NOT NULL,
    PRIMARY KEY (scope, key, day)
);

CREATE INDEX counters_day ON counters (day);
