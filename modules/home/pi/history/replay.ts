// replay - answer questions H6-H11 of the pi extension roadmap
// (vault: working/pi/extension-roadmap-2026-12-03.md) from pi session files, using the same
// functions the extensions run, so the counts match what they would have logged.
//
// Usage: node replay.ts [sessions dir] [--vault <path>] [--samples] [--min-calls N]
//   sessions dir  default ~/.pi/agent/sessions
//   --vault       vault root for H8, default vault_path in ~/.config/obsidian-mcp/config.json
//   --samples     also print session file, entry id and text for each hit (may hold work data)
//   --min-calls   H11 lists models with at least this many bash calls, default 50
//
// Each file is read in line order. Branches in one file are not separated, so a claim on an
// abandoned branch still counts. Behaviour shown is behaviour under the rules of the time.
import { readdirSync, readFileSync, statSync } from "node:fs";
import { homedir } from "node:os";
import { join, relative, resolve, sep } from "node:path";

import { isStop, shadowRules } from "../pi-guard.ts";
import { createLedger, detectClaims, isFresh, isVaultWrite, newRun, observe } from "../pi-claims.ts";

const argv = process.argv.slice(2);
const flag = (name) => { const i = argv.indexOf(name); return i >= 0 ? argv.splice(i, i + 1 < argv.length && !argv[i + 1].startsWith("--") ? 2 : 1)[1] ?? true : undefined; };
const samples = flag("--samples") !== undefined;
const minCalls = Number(flag("--min-calls") ?? 50);
let vault = flag("--vault");
if (typeof vault !== "string") {
  try { vault = JSON.parse(readFileSync(join(homedir(), ".config", "obsidian-mcp", "config.json"), "utf8")).vault_path; } catch { vault = null; }
}
const root = argv[0] ?? join(homedir(), ".pi", "agent", "sessions");

function files(dir) {
  return readdirSync(dir).sort().flatMap((n) => {
    const p = join(dir, n);
    return statSync(p).isDirectory() ? files(p) : n.endsWith(".jsonl") ? [p] : [];
  });
}

const textOf = (content) => (typeof content === "string" ? content : (content ?? []).filter((c) => c.type === "text").map((c) => c.text).join("\n"));
const tally = new Map();
const bump = (key, n = 1) => tally.set(key, (tally.get(key) ?? 0) + n);
const rules = new Map(); // rule -> { hits, sessions:Set, days: Map }
const models = new Map(); // provider/model -> { bash, narration, separator }
const shown = [];
let sessionsRead = 0;

for (const file of files(root)) {
  sessionsRead++;
  const rel = relative(root, file);
  let cwd = "/", ledger = createLedger(), lastRepo = null;
  const pending = new Map();
  const readPaths = new Set();
  for (const line of readFileSync(file, "utf8").split("\n")) {
    if (!line.trim()) continue;
    let e;
    try { e = JSON.parse(line); } catch { bump("unreadable lines"); continue; }
    if (e.type === "session") { cwd = e.cwd ?? cwd; continue; }
    if (e.type === "compaction") { ledger = createLedger(); continue; }
    if (e.type !== "message") continue;
    const m = e.message ?? {};
    if (m.role === "user") {
      // A skill run puts the skill's own text first; only what the user typed after it counts.
      const text = textOf(m.content).replace(/^\s*<skill [\s\S]*?<\/skill>/, "").trim();
      bump("H9 user messages");
      if (isStop(text)) { bump("H9 stop"); if (samples) shown.push(`H9 stop\t${rel}\t${e.id}\t${text.slice(0, 120)}`); }
      else if (/\b(stop|halt)\b/i.test(text)) { bump("H9 mentions stop later, not a stop"); if (samples) shown.push(`H9 mention\t${rel}\t${e.id}\t${text.slice(0, 120)}`); }
      newRun(ledger);
    } else if (m.role === "assistant") {
      const blocks = Array.isArray(m.content) ? m.content : [];
      const calls = blocks.filter((b) => b.type === "toolCall");
      for (const c of calls) pending.set(c.id, c);
      // H11: narration and separators per model, from the commands each model wrote.
      const model = `${m.provider ?? "?"}/${m.model ?? "?"}`;
      for (const c of calls.filter((x) => x.name === "bash")) {
        const s = models.get(model) ?? { bash: 0, narration: 0, separator: 0 };
        s.bash++;
        for (const [rule] of shadowRules(String(c.arguments?.command ?? ""))) if (rule in s) s[rule]++;
        models.set(model, s);
      }
      if (calls.length) continue;
      // A message with no tool calls is a reply to the user: check its claims.
      for (const { family, sentence, polarity } of detectClaims(textOf(blocks))) {
        const kind = family === "push" ? `push-${polarity}` : family;
        const fresh = family === "push" ? isFresh(ledger, lastRepo ?? cwd, polarity) : ledger.vaultRun === ledger.run;
        bump(`H7 ${kind} claims`);
        bump(`H7 ${kind} ${fresh ? "fresh" : "stale"}`);
        if (samples && !fresh) shown.push(`H7 stale ${kind}\t${rel}\t${e.id}\t${sentence.slice(0, 160)}`);
      }
    } else if (m.role === "toolResult") {
      const call = pending.get(m.toolCallId);
      pending.delete(m.toolCallId);
      if (!call) continue;
      const args = call.arguments ?? {};
      // H10: an edit of a file this session never read (read-before-edit gate, rank 13).
      const target = resolve(cwd, String(args.path ?? args.file_path ?? ""));
      if (call.name === "read" && !m.isError) readPaths.add(target);
      if (call.name === "edit") {
        bump("H10 edits");
        if (!readPaths.has(target)) {
          bump("H10 edits with no earlier read");
          if (samples) shown.push(`H10 unread edit\t${rel}\t${e.id}\t${target}`);
        }
      }
      if (call.name === "write" && !m.isError) readPaths.add(target);
      if (call.name === "bash") {
        const command = String(args.command ?? "");
        bump("H6 bash calls");
        for (const [rule] of shadowRules(command)) {
          const r = rules.get(rule) ?? { hits: 0, sessions: new Set(), days: new Map() };
          const day = String(e.timestamp ?? "").slice(0, 10);
          r.hits++; r.sessions.add(file); r.days.set(day, (r.days.get(day) ?? 0) + 1);
          rules.set(rule, r);
          if (samples) shown.push(`H6 ${rule}\t${rel}\t${e.id}\t${command.replace(/\s+/g, " ").slice(0, 160)}`);
        }
        const actions = observe(ledger, { command, cwd, isError: Boolean(m.isError) });
        if (actions.length) lastRepo = actions.at(-1).repo;
      } else if ((call.name === "write" || call.name === "edit") && vault) {
        if (target.startsWith(resolve(vault) + sep)) {
          bump(`H8 direct ${call.name} into the vault`);
          if (samples) shown.push(`H8 ${call.name}\t${rel}\t${e.id}\t${relative(vault, target)}`);
        }
      } else if (isVaultWrite(call.name, args) && !m.isError) {
        ledger.vaultRun = ledger.run;
      }
    }
  }
}

console.log(`# sessions: ${root} (${sessionsRead} files)`);
console.log(`# vault: ${vault ?? "(none: H8 skipped)"}`);
console.log("\n## H6 logged-only rules (hits, sessions, busiest day)");
console.log(`bash calls\t${tally.get("H6 bash calls") ?? 0}`);
for (const [rule, r] of [...rules].sort((a, b) => b[1].hits - a[1].hits || a[0].localeCompare(b[0]))) {
  const busiest = [...r.days].sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0]))[0];
  console.log(`${rule}\t${r.hits}\t${r.sessions.size}\t${busiest[0]} (${busiest[1]})`);
}
console.log("\n## H7 claims in replies (claims, fresh, stale)");
console.log("# push-pushed: about the remote (nothing unpushed, already pushed); push-unpushed: local is ahead");
for (const family of ["push-pushed", "push-unpushed", "obsidian"]) {
  console.log(`${family}\t${tally.get(`H7 ${family} claims`) ?? 0}\t${tally.get(`H7 ${family} fresh`) ?? 0}\t${tally.get(`H7 ${family} stale`) ?? 0}`);
}
console.log("\n## H8 direct file writes into the vault");
for (const tool of ["write", "edit"]) console.log(`${tool}\t${tally.get(`H8 direct ${tool} into the vault`) ?? 0}`);
console.log("\n## H9 stop phrases in user messages");
for (const k of ["H9 user messages", "H9 stop", "H9 mentions stop later, not a stop"]) console.log(`${k.slice(3)}\t${tally.get(k) ?? 0}`);
console.log("\n## H10 edits of a file the session never read or wrote first");
for (const k of ["H10 edits", "H10 edits with no earlier read"]) console.log(`${k.slice(4)}\t${tally.get(k) ?? 0}`);
console.log(`\n## H11 narration by model (bash calls, narration, separator; models with ${minCalls}+ calls)`);
const pct = (a, b) => `${Math.round((100 * a) / b)}%`;
for (const [model, s] of [...models].filter(([, s]) => s.bash >= minCalls).sort((a, b) => b[1].bash - a[1].bash)) {
  console.log(`${model}\t${s.bash}\t${s.narration} (${pct(s.narration, s.bash)})\t${s.separator} (${pct(s.separator, s.bash)})`);
}
if (tally.get("unreadable lines")) console.log(`\nunreadable lines\t${tally.get("unreadable lines")}`);
if (samples) console.log(`\n## samples\n${shown.join("\n")}`);
