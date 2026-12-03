#!/usr/bin/env bash
#
# test_pi_doctor - self-check for pi-doctor's report, start-up warning and error classes.
#
# Usage: test_pi_doctor.sh <path to pi-doctor.ts>
# Needs node >= 22.18, which imports .ts directly by stripping types.
set -euo pipefail

node --input-type=module - "$1" <<'EOF'
import assert from "node:assert/strict";
import { resolve } from "node:path";
import { pathToFileURL } from "node:url";

const { default: doctor, classifyProviderError, diagnose, READ_ONLY } = await import(pathToFileURL(resolve(process.argv[2])).href);

// error classes: one safe next check each, and a rate limit is never called an overflow
const kind = (status, message) => classifyProviderError(status, message).kind;
assert.equal(kind(401, "invalid x-api-key"), "auth");
assert.equal(kind(403, "forbidden"), "auth");
assert.equal(kind(429, "rate limit exceeded: prompt is too long for this tier"), "rate-limit");
assert.equal(kind(529, "overloaded"), "rate-limit");
assert.equal(kind(400, "prompt is too long: 210000 tokens > 200000 maximum"), "context-overflow");
assert.equal(kind(undefined, "This model's maximum context length is 131072 tokens"), "context-overflow");
assert.equal(kind(400, "tool_use ids must be unique; invalid grammar for tool schema"), "tool-contract");
assert.equal(kind(500, "internal server error"), "server");
assert.equal(kind(undefined, "fetch failed: ECONNRESET"), "connection");
assert.equal(kind(undefined, "socket hang up"), "connection");
assert.equal(kind(undefined, "Request timed out after 600000ms"), "timeout");
assert.equal(kind(418, "teapot"), "unknown");
for (const status of [401, 429, 400, 500, undefined]) assert.match(classifyProviderError(status, "x").next, /\S/);
console.log("pi-doctor error classes: ok");

// A fake environment. exec records every command so the test can prove the doctor only reads.
function env(over = {}) {
  const ran = [];
  const files = {
    "/home/.pi/agent/settings.json": JSON.stringify({ packages: ["npm:a", "npm:b", "npm:a"], compaction: { reserveTokens: 60000, keepRecentTokens: 40000 } }),
    ...over.files,
  };
  return {
    ran,
    home: "/home",
    cwd: "/proj",
    path: ["/bin"],
    executable: (p) => (over.missing ?? ["/bin/rtk"]).indexOf(p) < 0 && p.startsWith("/bin/"),
    exists: (p) => p in files || (over.exists ?? []).includes(p),
    readFile: (p) => { if (!(p in files)) throw new Error("ENOENT"); return files[p]; },
    lstat: (p) => ({ isSymbolicLink: () => (over.symlinks ?? []).includes(p), mtimeMs: (over.mtimes ?? {})[p] ?? 0 }),
    exec: (cmd, args) => { ran.push([cmd, ...args].join(" ")); return over.exec?.(cmd, args) ?? ""; },
    model: "model" in over ? over.model : { provider: "p", id: "m", contextWindow: 131072, maxTokens: 32000 },
    sessionStart: 1000,
  };
}

{
  const e = env({
    symlinks: ["/home/.pi/agent/settings.json"],
    exists: ["/proj/.envrc", "/proj/mise.toml", "/home/.pi/agent/mcp-auth.json"],
    mtimes: { "/home/.pi/agent/mcp-auth.json": 5000 },
    exec: (cmd) => (cmd === "direnv" ? "Found RC path /proj/.envrc\nFound RC allowed 1\n" : cmd === "mise" ? "node  22.1.0 (missing)\n" : ""),
  });
  const { lines, warnings } = diagnose(e, { full: true });
  const text = lines.join("\n");
  assert.match(text, /rtk\s+missing/);
  assert.match(text, /git\s+\/bin\/git/);
  assert.match(text, /\.envrc is not allowed/);
  assert.match(text, /mise: node {2}22\.1\.0 \(missing\)/);
  assert.match(text, /context window 131072/);
  assert.match(text, /reserve 60000 \+ keep-recent 40000 is 76% of the window/);
  assert.match(text, /duplicate package: npm:a/);
  assert.match(text, /settings\.json is a Nix link/);
  assert.match(text, /MCP auth changed after this session started: restart pi/);
  assert.ok(warnings.length >= 4);
  for (const cmd of e.ran) assert.ok(READ_ONLY.some((ok) => cmd === ok), `not read-only: ${cmd}`);
  assert.deepEqual(e.ran.sort(), ["direnv status", "mise ls --missing"]);
}
// no mise config: mise is never run, and its absence is not a fault
{
  const e = env({ exec: () => "" });
  const { lines } = diagnose(e, { full: true });
  assert.ok(!e.ran.includes("mise ls --missing"));
  assert.ok(!lines.join("\n").includes("mise"));
  assert.ok(!e.ran.includes("direnv status"), "no .envrc: direnv is not run");
}
// the quick start-up check runs nothing and warns only on a fault
{
  const e = env({ missing: [] });
  const quick = diagnose(e, { full: false });
  assert.deepEqual(e.ran, []);
  assert.deepEqual(quick.warnings, ["compaction reserve 60000 + keep-recent 40000 is 76% of the window", "duplicate package: npm:a"]);
  const ok = env({ missing: [], files: { "/home/.pi/agent/settings.json": "{}" } });
  assert.deepEqual(diagnose(ok, { full: false }).warnings, []);
  const unknown = env({ missing: [], files: { "/home/.pi/agent/settings.json": "{}" }, model: { provider: "p", id: "custom" } });
  assert.deepEqual(diagnose(unknown, { full: false }).warnings, ["model p/custom has no declared context window"]);
}
console.log("pi-doctor diagnose: ok");

// Wiring: /doctor prints the report; start-up warns once in one line; an errored run gets a hint.
const h = {}, cmds = {};
doctor({ on: (e, fn) => { h[e] = fn; }, registerCommand: (n, o) => { cmds[n] = o; } }, env({ missing: [], files: { "/home/.pi/agent/settings.json": "{}" } }));
const notes = [];
const ctx = { hasUI: true, cwd: "/proj", model: { provider: "p", id: "m", contextWindow: 1000, maxTokens: 10 }, ui: { notify: (m, level) => notes.push([level, m]) } };
await h.session_start({ reason: "startup" }, ctx);
assert.deepEqual(notes, [], "healthy start is silent");
await cmds.doctor.handler("", ctx);
assert.match(notes.at(-1)[1], /pi-doctor/);
notes.length = 0;
await h.after_provider_response({ status: 429, headers: {} }, ctx);
await h.agent_end({ messages: [{ role: "assistant", stopReason: "error", errorMessage: "too many requests" }] }, ctx);
await h.agent_settled({ aborted: false }, ctx);
assert.equal(notes.length, 1);
assert.match(notes[0][1], /rate-limit/);
await h.agent_end({ messages: [{ role: "assistant", stopReason: "stop", content: [] }] }, ctx);
await h.agent_settled({ aborted: false }, ctx);
assert.equal(notes.length, 1, "a clean run adds nothing");
await h.agent_end({ messages: [{ role: "assistant", stopReason: "error", errorMessage: "fetch failed" }] }, ctx);
await h.agent_settled({ aborted: true }, ctx);
assert.equal(notes.length, 1, "an aborted run adds nothing");
console.log("pi-doctor wiring: ok");
EOF
