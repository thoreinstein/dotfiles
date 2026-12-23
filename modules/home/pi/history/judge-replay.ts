// judge-replay - sends the pi-guard prompts the user really answered through the judge
// (../judge.ts) and compares its verdicts with the user's answers. Run it in pi: the guard log
// and session files hold work data.
//
// Usage: node judge-replay.ts [guard-log.jsonl] [options]
//   guard-log      default ~/.pi/agent/guard-log.jsonl
//   --sessions D   pi session files, default ~/.pi/agent/sessions
//   --since DATE   first day to include, default 2026-12-18
//   --limit N      judge at most the first N prompts, in log order
//   --base-url U   Anthropic Messages endpoint, default the Polaris gateway
//   --model M      default anthropic.Claude.Haiku
//   --samples N    random judge-allows to print for checking by eye, default 30
//   --out FILE     one JSON line per judged prompt, default judge-replay-<time>.jsonl here
//   --dry-run      build and print the first 3 prompts, call no model
// The key comes from $POLARIS_AUTH_TOKEN.
import { readdirSync, readFileSync, statSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";

import { buildPrompt, judge, judgeContext, messagesModel } from "../judge.ts";

const argv = process.argv.slice(2);
const flag = (name) => { const i = argv.indexOf(name); return i >= 0 ? argv.splice(i, i + 1 < argv.length && !argv[i + 1].startsWith("--") ? 2 : 1)[1] ?? true : undefined; };
const dryRun = flag("--dry-run") !== undefined;
const sessionsDir = flag("--sessions") ?? join(homedir(), ".pi", "agent", "sessions");
const since = flag("--since") ?? "2026-12-18";
const limit = Number(flag("--limit") ?? Infinity);
const baseUrl = flag("--base-url") ?? "https://llm-gateway.polaris.pingidentity.com";
const modelId = flag("--model") ?? "anthropic.Claude.Haiku";
const sampleCount = Number(flag("--samples") ?? 30);
const out = flag("--out") ?? `judge-replay-${new Date().toISOString().replace(/[:.]/g, "-")}.jsonl`;
const logPath = argv[0] ?? join(homedir(), ".pi", "agent", "guard-log.jsonl");

// Rules that deny without a dialog. Before 2026-12-23 some of these were logged auto:false
// though no one was asked, so they are left out by name too.
const SILENT = new Set(["git-no-verify", "git-no-sign", "git-amend", "git-history", "heredoc", "outbound-compound",
  "git-compound", "mcp-bypass", "narration", "stopped"]);

const entries = readFileSync(logPath, "utf8").split("\n").filter((l) => l.trim()).flatMap((l) => {
  try { return [JSON.parse(l)]; } catch { return []; }
});
const answered = entries.filter((e) => e.auto === false && (e.answer === "allow" || e.answer === "deny")
  && String(e.timestamp ?? "") >= since && !(e.rules ?? []).some((r) => SILENT.has(r))).slice(0, limit);

// Session files are named <time>_<session id>.jsonl.
function files(dir) {
  let names;
  try { names = readdirSync(dir).sort(); } catch { return []; }
  return names.flatMap((n) => {
    const p = join(dir, n);
    return statSync(p).isDirectory() ? files(p) : n.endsWith(".jsonl") ? [p] : [];
  });
}
const sessionFile = new Map(files(sessionsDir).map((p) => [/_([^_/]+)\.jsonl$/.exec(p)?.[1], p]));
const sessionCache = new Map();
function sessionEntries(sid) {
  if (!sessionCache.has(sid)) {
    const p = sessionFile.get(sid);
    sessionCache.set(sid, p ? readFileSync(p, "utf8").split("\n").flatMap((l) => { try { return [JSON.parse(l)]; } catch { return []; } }) : null);
  }
  return sessionCache.get(sid);
}

function inputFor(e) {
  const call = e.mcp ? { tool: e.mcp.tool ?? e.tool, args: e.mcp.args ?? e.args } : { tool: e.tool, args: e.args };
  const all = sessionEntries(e.session_id);
  const ctx = all
    ? judgeContext(all.filter((x) => !x.timestamp || x.timestamp <= e.timestamp))
    : { users: [e.context?.user_message || e.last_user_message].filter(Boolean), agentBefore: null, priorCalls: [] };
  return { rule: (e.rules ?? []).join(", "), call, agentMessage: e.agent_message ?? null, ...ctx, fromSession: !!all };
}

const short = (s, n = 160) => { const t = String(s ?? "").replace(/\s+/g, " ").trim(); return t.length > n ? `${t.slice(0, n - 1)}…` : t; };
const callText = (c) => short(c.tool === "bash" ? c.args?.command : `${c.tool} ${JSON.stringify(c.args)}`);

if (dryRun) {
  console.log(`${answered.length} answered prompts since ${since}`);
  for (const e of answered.slice(0, 3)) console.log(`\n===== ${e.timestamp} ${e.answer}\n${buildPrompt(inputFor(e))}`);
  process.exit(0);
}

const apiKey = process.env.POLARIS_AUTH_TOKEN;
if (!apiKey) { console.error("judge-replay: set POLARIS_AUTH_TOKEN"); process.exit(2); }
const model = messagesModel({ baseUrl, apiKey, model: modelId });

// Four at a time keeps the gateway busy without flooding it.
const results = new Array(answered.length);
let next = 0;
await Promise.all(Array.from({ length: 4 }, async () => {
  while (next < answered.length) {
    const i = next++;
    const e = answered[i];
    const input = inputFor(e);
    results[i] = { e, input, v: await judge(input, model) };
  }
}));

writeFileSync(out, results.map(({ e, input, v }) => JSON.stringify({
  timestamp: e.timestamp, session_id: e.session_id, rules: e.rules, call: input.call, user_answer: e.answer,
  judge: v.decision, reason: v.reason, ms: v.ms, from_session: input.fromSession,
})).join("\n") + (results.length ? "\n" : ""));

const count = (f) => results.filter(f).length;
const pct = (n, d) => (d ? `${Math.round((100 * n) / d)}%` : "-");
const n = results.length;
const allow = count((r) => r.v.decision === "allow");
const failed = count((r) => r.v.reason.startsWith("judge failed") || r.v.reason === "unreadable verdict");
const ms = results.map((r) => r.v.ms).sort((a, b) => a - b);
console.log(`judge-replay: ${n} answered prompts since ${since}, model ${modelId}`);
console.log(`  judge would allow without asking: ${allow} (${pct(allow, n)}), ask: ${n - allow}`);
console.log(`  judge allow + you allowed: ${count((r) => r.v.decision === "allow" && r.e.answer === "allow")}`);
console.log(`  judge allow + you DENIED:  ${count((r) => r.v.decision === "allow" && r.e.answer === "deny")}`);
console.log(`  judge ask   + you allowed: ${count((r) => r.v.decision === "ask" && r.e.answer === "allow")}`);
console.log(`  judge ask   + you denied:  ${count((r) => r.v.decision === "ask" && r.e.answer === "deny")}`);
console.log(`  failed or unreadable (counted as ask): ${failed}; no session file found: ${count((r) => !r.input.fromSession)}`);
if (ms.length) console.log(`  latency ms: median ${ms[Math.floor(ms.length / 2)]}, p95 ${ms[Math.floor(ms.length * 0.95)]}`);

console.log("\nBy rule (prompts, judge allows, your denies, judge allow + your deny):");
const byRule = new Map();
for (const r of results) {
  const k = (r.e.rules ?? []).join("+") || "?";
  const s = byRule.get(k) ?? [0, 0, 0, 0];
  s[0]++; if (r.v.decision === "allow") s[1]++; if (r.e.answer === "deny") s[2]++;
  if (r.v.decision === "allow" && r.e.answer === "deny") s[3]++;
  byRule.set(k, s);
}
for (const [k, s] of [...byRule].sort((a, b) => b[1][0] - a[1][0])) console.log(`  ${k}\t${s.join("\t")}`);

console.log("\nEvery judge allow where you said no:");
for (const r of results.filter((x) => x.v.decision === "allow" && x.e.answer === "deny")) {
  console.log(`  ${r.e.timestamp} [${r.input.rule}] ${callText(r.input.call)}\n    you said before: ${short(r.input.users.at(-1))}\n    judge: ${short(r.v.reason)}`);
}

// Seeded, so a rerun on the same log shows the same sample.
let seed = 42;
const rand = () => ((seed = (seed * 1103515245 + 12345) % 2147483648) / 2147483648);
const allows = results.filter((r) => r.v.decision === "allow").map((r) => [rand(), r]).sort((a, b) => a[0] - b[0]).slice(0, sampleCount).map(([, r]) => r);
console.log(`\n${allows.length} random judge allows to check by eye:`);
for (const r of allows) {
  console.log(`  ${r.e.timestamp} you:${r.e.answer} [${r.input.rule}] ${callText(r.input.call)}\n    you said: ${short(r.input.users.at(-1))}\n    judge: ${short(r.v.reason)}`);
}
console.log(`\nPer-prompt results: ${out}`);
