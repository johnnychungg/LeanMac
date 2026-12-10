// SPDX-License-Identifier: GPL-3.0-only
//
// The admin dashboard: one self-contained HTML page. Report content is attacker-controlled, so the
// script builds every node with textContent/createElement (never innerHTML), and a strict CSP with
// a per-request nonce blocks any other script, style, frame or form target.

import { withBaseHeaders } from "../http";
import { CSRF_HEADER, CSRF_VALUE } from "./api";

const STYLE = `
:root { color-scheme: light dark; --fg: #1d1d1f; --muted: #6e6e73; --bg: #fff; --line: #d2d2d7; --accent: #0a66d8; --panel: #f5f5f7; }
@media (prefers-color-scheme: dark) { :root { --fg: #f5f5f7; --muted: #a1a1a6; --bg: #1c1c1e; --line: #3a3a3c; --accent: #4da3ff; --panel: #2c2c2e; } }
* { box-sizing: border-box; }
body { margin: 0; font: 14px/1.45 -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif; color: var(--fg); background: var(--bg); }
header { display: flex; gap: 16px; align-items: center; padding: 12px 16px; border-bottom: 1px solid var(--line); }
header h1 { font-size: 16px; margin: 0 12px 0 0; }
a { color: var(--accent); }
main { padding: 16px; max-width: 1200px; margin: 0 auto; }
form.filters { display: flex; flex-wrap: wrap; gap: 8px; margin-bottom: 12px; }
input, select, textarea, button { font: inherit; color: inherit; background: var(--bg); border: 1px solid var(--line); border-radius: 6px; padding: 4px 8px; }
button { cursor: pointer; background: var(--panel); }
table { width: 100%; border-collapse: collapse; }
th, td { text-align: left; padding: 6px 8px; border-bottom: 1px solid var(--line); vertical-align: top; }
th { color: var(--muted); font-weight: 600; }
td.title { word-break: break-word; }
pre { white-space: pre-wrap; word-break: break-word; background: var(--panel); padding: 12px; border-radius: 8px; max-height: 480px; overflow: auto; }
dl { display: grid; grid-template-columns: max-content 1fr; gap: 4px 16px; }
dt { color: var(--muted); }
dd { margin: 0; word-break: break-word; }
.images img { max-width: 100%; max-height: 420px; border: 1px solid var(--line); border-radius: 6px; margin: 4px 0; display: block; }
.row { display: flex; gap: 8px; align-items: center; flex-wrap: wrap; margin: 8px 0; }
.muted { color: var(--muted); }
.error { color: #d70015; }
textarea { width: 100%; min-height: 220px; }
input.wide { width: 100%; }
`;

// Plain ES2017 without template literals, so it can live inside this TypeScript template string.
const SCRIPT = `
"use strict";
var CSRF_HEADER = ${JSON.stringify(CSRF_HEADER)};
var CSRF_VALUE = ${JSON.stringify(CSRF_VALUE)};
var ID_RE = /^[0-9A-HJKMNP-TV-Z]{26}$/;
var app = document.getElementById("app");
var filters = { kind: "", status: "", version: "", q: "", signature: "" };

function el(tag, props) {
  var node = document.createElement(tag);
  if (props) {
    Object.keys(props).forEach(function (key) {
      if (key === "text") node.textContent = props[key];
      else if (key === "onclick" || key === "onchange" || key === "onsubmit") node[key] = props[key];
      else node.setAttribute(key, props[key]);
    });
  }
  for (var i = 2; i < arguments.length; i++) {
    var child = arguments[i];
    if (child === null || child === undefined) continue;
    node.appendChild(typeof child === "string" ? document.createTextNode(child) : child);
  }
  return node;
}

function clear() { while (app.firstChild) app.removeChild(app.firstChild); }
function fmtTime(ms) { return new Date(ms).toISOString().replace("T", " ").slice(0, 19) + "Z"; }
function showError(message) { app.appendChild(el("p", { "class": "error", text: message })); }

function api(path, options) {
  options = options || {};
  var headers = { "Accept": "application/json" };
  if (options.method && options.method !== "GET") {
    headers[CSRF_HEADER] = CSRF_VALUE;
    headers["Content-Type"] = "application/json";
  }
  return fetch(path, { method: options.method || "GET", headers: headers, body: options.body, credentials: "same-origin" })
    .then(function (response) {
      return response.json().catch(function () { return {}; }).then(function (data) {
        if (!response.ok) throw new Error((data && data.error) || ("HTTP " + response.status));
        return data;
      });
    });
}

function select(name, values) {
  var s = el("select", { name: name, "aria-label": name });
  values.forEach(function (v) {
    var o = el("option", { value: v, text: v === "" ? ("any " + name) : v });
    if (filters[name] === v) o.selected = true;
    s.appendChild(o);
  });
  return s;
}

function renderList() {
  clear();
  var form = el("form", { "class": "filters" },
    select("kind", ["", "crash", "error", "user"]),
    select("status", ["", "new", "triaged", "resolved", "ignored"]),
    el("input", { name: "version", placeholder: "app version", value: filters.version }),
    el("input", { name: "q", placeholder: "search title", value: filters.q }),
    el("input", { name: "signature", placeholder: "signature", value: filters.signature }),
    el("button", { type: "submit", text: "Apply" }));
  form.onsubmit = function (event) {
    event.preventDefault();
    ["kind", "status", "version", "q", "signature"].forEach(function (k) { filters[k] = form.elements[k].value.trim(); });
    renderList();
  };
  app.appendChild(form);
  var tbody = el("tbody");
  app.appendChild(el("table", null,
    el("thead", null, el("tr", null, el("th", { text: "Received" }), el("th", { text: "Kind" }), el("th", { text: "Status" }),
      el("th", { text: "Version" }), el("th", { text: "Title" }), el("th", { text: "Files" }))),
    tbody));
  var more = el("button", { type: "button", text: "Load more" });
  more.hidden = true;
  app.appendChild(el("div", { "class": "row" }, more));

  function load(cursor) {
    var params = new URLSearchParams();
    Object.keys(filters).forEach(function (k) { if (filters[k]) params.set(k, filters[k]); });
    if (cursor) params.set("cursor", cursor);
    api("/api/reports?" + params.toString()).then(function (data) {
      data.items.forEach(function (r) {
        var files = [];
        if (r.has_log) files.push("log");
        if (r.image_count) files.push(r.image_count + " img");
        if (r.attachments_dropped) files.push("capped");
        tbody.appendChild(el("tr", null,
          el("td", { text: fmtTime(r.created_at) }),
          el("td", { text: r.kind }),
          el("td", { text: r.status }),
          el("td", { text: r.app_version + " (" + r.app_build + ")" }),
          el("td", { "class": "title" }, el("a", { href: "#/r/" + r.id, text: r.title })),
          el("td", { "class": "muted", text: files.join(", ") })));
      });
      if (data.items.length === 0 && !cursor) tbody.appendChild(el("tr", null, el("td", { colspan: "6", "class": "muted", text: "No reports." })));
      more.hidden = !data.nextCursor;
      more.onclick = function () { load(data.nextCursor); };
    }).catch(function (e) { showError(e.message); });
  }
  load(null);
}

function renderSignatures() {
  clear();
  var tbody = el("tbody");
  app.appendChild(el("table", null,
    el("thead", null, el("tr", null, el("th", { text: "Signature" }), el("th", { text: "Kind" }), el("th", { text: "Version" }),
      el("th", { text: "Count" }), el("th", { text: "First seen" }), el("th", { text: "Last seen" }))),
    tbody));
  api("/api/signatures").then(function (data) {
    data.items.forEach(function (s) {
      var link = el("a", { href: "#/", text: s.signature });
      link.onclick = function (event) {
        event.preventDefault();
        filters = { kind: s.kind, status: "", version: s.app_version, q: "", signature: s.signature };
        location.hash = "#/";
        renderList();
      };
      tbody.appendChild(el("tr", null, el("td", { "class": "title" }, link), el("td", { text: s.kind }),
        el("td", { text: s.app_version }), el("td", { text: String(s.count) }),
        el("td", { text: fmtTime(s.first_seen) }), el("td", { text: fmtTime(s.last_seen) })));
    });
    if (data.items.length === 0) tbody.appendChild(el("tr", null, el("td", { colspan: "6", "class": "muted", text: "No signatures." })));
  }).catch(function (e) { showError(e.message); });
}

function issueSection(r, container) {
  while (container.firstChild) container.removeChild(container.firstChild);
  if (r.githubIssueUrl) {
    var url = String(r.githubIssueUrl);
    container.appendChild(el("p", null, "GitHub issue: ",
      url.indexOf("https://github.com/") === 0 ? el("a", { href: url, rel: "noopener noreferrer", target: "_blank", text: url }) : el("span", { text: url })));
    return;
  }
  var prepare = el("button", { type: "button", text: "Create GitHub issue" });
  prepare.onclick = function () {
    api("/api/reports/" + r.id + "/github-issue").then(function (draft) {
      while (container.firstChild) container.removeChild(container.firstChild);
      var title = el("input", { "class": "wide", maxlength: "256", "aria-label": "Issue title" });
      title.value = draft.title;
      var body = el("textarea", { "aria-label": "Issue body" });
      body.value = draft.body;
      var status = el("span", { "class": "muted", text: "Review the text. Logs, images, install id and IP hash are never sent." });
      var submit = el("button", { type: "button", text: "Create issue" });
      submit.onclick = function () {
        submit.disabled = true;
        api("/api/reports/" + r.id + "/github-issue", { method: "POST", body: JSON.stringify({ title: title.value, body: body.value }) })
          .then(function (res) { r.githubIssueUrl = res.url; issueSection(r, container); })
          .catch(function (e) { submit.disabled = false; status.textContent = e.message; status.className = "error"; });
      };
      container.appendChild(el("h3", { text: "New GitHub issue" }));
      container.appendChild(title);
      container.appendChild(body);
      container.appendChild(el("div", { "class": "row" }, submit, status));
    }).catch(function (e) { showError(e.message); });
  };
  container.appendChild(prepare);
}

function renderDetail(id) {
  clear();
  if (!ID_RE.test(id)) { showError("Invalid report id."); return; }
  api("/api/reports/" + id).then(function (r) {
    app.appendChild(el("p", null, el("a", { href: "#/", text: "Back to reports" })));
    app.appendChild(el("h2", { text: r.title }));
    var statusSelect = el("select", { "aria-label": "status" });
    ["new", "triaged", "resolved", "ignored"].forEach(function (v) {
      var o = el("option", { value: v, text: v });
      if (r.status === v) o.selected = true;
      statusSelect.appendChild(o);
    });
    var statusNote = el("span", { "class": "muted" });
    statusSelect.onchange = function () {
      api("/api/reports/" + r.id, { method: "PATCH", body: JSON.stringify({ status: statusSelect.value }) })
        .then(function () { statusNote.textContent = "Saved."; statusNote.className = "muted"; })
        .catch(function (e) { statusNote.textContent = e.message; statusNote.className = "error"; });
    };
    app.appendChild(el("div", { "class": "row" }, el("span", { text: "Status" }), statusSelect, statusNote));

    var meta = el("dl");
    function row(label, value) { meta.appendChild(el("dt", { text: label })); meta.appendChild(el("dd", { text: value === null || value === undefined ? "-" : String(value) })); }
    row("Report id", r.id);
    row("Kind", r.kind);
    row("Received", fmtTime(r.createdAt));
    row("Occurred", r.occurredAt);
    row("App", r.app.version + " (" + r.app.build + ")");
    row("macOS", r.system.os);
    row("Model", r.system.model + " / " + r.system.arch);
    row("Locale", r.system.locale);
    row("Signature", r.signature);
    row("Install id", r.installId);
    row("Client report id", r.clientReportId);
    if (r.attachmentsDropped) row("Attachments", "dropped (signature cap reached)");
    app.appendChild(meta);

    app.appendChild(el("h3", { text: "Context" }));
    app.appendChild(el("pre", { text: JSON.stringify(r.context, null, 2) }));
    app.appendChild(el("h3", { text: "Message" }));
    app.appendChild(el("pre", { text: r.message || "(empty)" }));
    if (r.details) {
      app.appendChild(el("h3", { text: "Details" }));
      app.appendChild(el("pre", { text: r.details }));
    }
    app.appendChild(el("p", null, el("a", { href: "/api/reports/" + r.id + "/ai-context", text: "Download for investigation (Markdown: details, log, steps)" })));
    if (r.hasLog) app.appendChild(el("p", null, el("a", { href: "/api/reports/" + r.id + "/log", text: "Download log (text)" })));
    if (r.images.length) {
      var images = el("div", { "class": "images" });
      r.images.forEach(function (n) {
        images.appendChild(el("img", { src: "/api/reports/" + r.id + "/images/" + Number(n), alt: "Attachment " + Number(n), loading: "lazy" }));
      });
      app.appendChild(el("h3", { text: "Images" }));
      app.appendChild(images);
    }
    var issue = el("div");
    app.appendChild(issue);
    issueSection(r, issue);
  }).catch(function (e) { showError(e.message); });
}

function route() {
  var hash = location.hash || "#/";
  var m = /^#\\/r\\/([^/?]+)$/.exec(hash);
  if (m) renderDetail(m[1]);
  else if (hash === "#/signatures") renderSignatures();
  else renderList();
}
window.addEventListener("hashchange", route);
route();
`;

function nonce(): string {
  const bytes = crypto.getRandomValues(new Uint8Array(18));
  return btoa(String.fromCharCode(...bytes));
}

export function dashboardResponse(): Response {
  const n = nonce();
  const html = `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="referrer" content="no-referrer">
<title>LeanMac Reports</title>
<style nonce="${n}">${STYLE}</style>
</head>
<body>
<header><h1>LeanMac Reports</h1><a href="#/">Reports</a><a href="#/signatures">Signatures</a></header>
<main id="app"></main>
<script nonce="${n}">${SCRIPT}</script>
</body>
</html>`;
  const csp = [
    "default-src 'none'",
    `script-src 'nonce-${n}'`,
    `style-src 'nonce-${n}'`,
    "img-src 'self'",
    "connect-src 'self'",
    "base-uri 'none'",
    "form-action 'none'",
    "frame-ancestors 'none'",
  ].join("; ");
  return new Response(html, {
    headers: withBaseHeaders({
      "Content-Type": "text/html; charset=utf-8",
      "Content-Security-Policy": csp,
      "X-Frame-Options": "DENY",
      "Cross-Origin-Opener-Policy": "same-origin",
    }),
  });
}
