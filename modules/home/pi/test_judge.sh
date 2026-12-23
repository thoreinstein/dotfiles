#!/usr/bin/env bash
#
# test_judge - self-check for judge.ts and history/judge-replay.ts. No real model: the replay
# talks to a fake Messages endpoint started here.
#
# Usage: test_judge.sh <dir holding judge.ts and history/>
# Needs node >= 22.18, which imports .ts directly by stripping types.
set -euo pipefail

dir="$(cd "$1" && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

node --input-type=module - "$dir" "$tmp" <<'EOF'
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { createServer } from "node:http";
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { pathToFileURL } from "node:url";

const [dir, tmp] = process.argv.slice(2);
const { buildPrompt, judge, judgeContext, messagesModel, parseVerdict, SYSTEM_PROMPT } = await import(pathToFileURL(join(dir, "judge.ts")).href);

// ---- parseVerdict: only a clean allow is allow ----
assert.deepEqual(parseVerdict('{"decision":"allow","reason":"user approved the list"}'), { decision: "allow", reason: "user approved the list" });
assert.deepEqual(parseVerdict('Sure.\n{"decision":"allow","reason":"ok"}\nDone'), { decision: "allow", reason: "ok" });
assert.deepEqual(parseVerdict('{"decision":"ask","reason":"not requested"}'), { decision: "ask", reason: "not requested" });
assert.deepEqual(parseVerdict('{"decision":"ask"}'), { decision: "ask", reason: "model said ask" });
assert.equal(parseVerdict('{"decision":"deny","reason":"x"}').decision, "ask");
assert.equal(parseVerdict('{"decision":"ALLOW"}').decision, "ask");
assert.deepEqual(parseVerdict("allow"), { decision: "ask", reason: "unreadable verdict" });
assert.deepEqual(parseVerdict("{not json}"), { decision: "ask", reason: "unreadable verdict" });
assert.deepEqual(parseVerdict(undefined), { decision: "ask", reason: "unreadable verdict" });
console.log("judge parseVerdict: ok");

// ---- judgeContext: the plan before the user's yes, the last two user messages, prior calls ----
const user = (text) => ({ type: "message", message: { role: "user", content: text } });
const say = (text, ...calls) => ({ type: "message", message: { role: "assistant", content: [
  ...(text ? [{ type: "text", text }] : []),
  ...calls.map(([name, args]) => ({ type: "toolCall", id: name, name, arguments: args })),
] } });
const result = () => ({ type: "message", message: { role: "toolResult", content: [] } });
const branch = [
  user("plan the epic"),
  say("Here are 3 stories: A, B, C. Create them?"),
  user("<skill name=x>skill text</skill> yes, create all three"),
  say("Creating A.", ["jira_createJiraIssue", { summary: "A" }]),
  result(),
  say("Creating B.", ["jira_createJiraIssue", { summary: "B" }]),
];
const ctx = judgeContext(branch);
assert.deepEqual(ctx.users, ["plan the epic", "yes, create all three"]);
assert.equal(ctx.agentBefore, "Here are 3 stories: A, B, C. Create them?");
assert.deepEqual(ctx.priorCalls, [{ tool: "jira_createJiraIssue", args: { summary: "A" } }], "the call's own message is not a prior call");
// a user message right after another: no agent message between them
assert.equal(judgeContext([say("old plan"), user("a"), user("b"), say("", ["bash", { command: "ls" }])]).agentBefore, null);
// an empty session
assert.deepEqual(judgeContext([]), { users: [], agentBefore: null, priorCalls: [] });
console.log("judge context: ok");

// ---- buildPrompt: every piece is there, long text keeps its ends ----
const prompt = buildPrompt({ rule: "jira-create-issue", call: { tool: "jira_createJiraIssue", args: { summary: "B" } }, agentMessage: "Creating B.", ...ctx });
for (const want of ["Here are 3 stories", "User, the message before:\nplan the epic", "User's last message:\nyes, create all three",
  "already made since the user's last message (1)", '- jira_createJiraIssue {"summary":"A"}', "Agent, with this call:\nCreating B.",
  'pi-guard rule jira-create-issue', 'jira_createJiraIssue {"summary":"B"}']) assert.ok(prompt.includes(want), want);
assert.ok(buildPrompt({ rule: "rm", call: { tool: "bash", args: { command: "rm x" } } }).includes("User's last message: (none)"));
const long = buildPrompt({ rule: "r", call: { tool: "t", args: {} }, users: ["START" + "x".repeat(9000) + "END"] });
assert.ok(long.includes("START") && long.includes("END") && long.includes("characters cut"));
assert.ok(SYSTEM_PROMPT.includes('"decision":"allow"|"ask"'));
console.log("judge prompt: ok");

// ---- judge: never throws; failures and timeouts are ask ----
const input = { rule: "r", call: { tool: "bash", args: { command: "ls" } } };
assert.equal((await judge(input, async () => '{"decision":"allow","reason":"asked"}')).decision, "allow");
const boom = await judge(input, async () => { throw new Error("HTTP 500"); });
assert.deepEqual([boom.decision, boom.reason], ["ask", "judge failed: HTTP 500"]);
let aborted = false;
const slow = await judge(input, (_s, _u, signal) => new Promise((resolve) => {
  signal.addEventListener("abort", () => { aborted = true; });
  setTimeout(() => resolve('{"decision":"allow"}'), 1000);
}), 50);
assert.deepEqual([slow.decision, slow.reason], ["ask", "judge failed: timeout"]);
assert.ok(aborted, "a timeout aborts the request");
console.log("judge failures: ok");

// ---- fake Messages endpoint: allow when the user's last message says yes ----
const seen = [];
const server = createServer((req, res) => {
  let body = "";
  req.on("data", (c) => { body += c; });
  req.on("end", () => {
    const b = JSON.parse(body);
    seen.push({ auth: req.headers.authorization, extra: req.headers["x-extra"], path: req.url, model: b.model, maxTokens: b.max_tokens, system: b.system, user: b.messages[0].content });
    if (b.messages[0].content.includes("HTTP-FAIL")) { res.writeHead(500); res.end(); return; }
    const yes = /User's last message:\n[^\n]*\byes\b/.test(b.messages[0].content);
    res.writeHead(200, { "content-type": "application/json" });
    res.end(JSON.stringify({ content: [{ type: "text", text: JSON.stringify({ decision: yes ? "allow" : "ask", reason: yes ? "user said yes" : "not asked" }) }] }));
  });
});
await new Promise((r) => server.listen(0, "127.0.0.1", r));
const base = `http://127.0.0.1:${server.address().port}`;

// messagesModel sends a bearer token, pi's extra headers, the model and both prompts, with room
// for Haiku's thinking block before the answer (200 tokens left no answer at all)
const reply = await messagesModel({ baseUrl: `${base}/`, apiKey: "k1", model: "m1", headers: { "x-extra": "1" } })("sys", "User's last message:\nyes do it", undefined);
assert.equal(JSON.parse(reply).decision, "allow");
assert.deepEqual([seen[0].auth, seen[0].extra, seen[0].path, seen[0].model, seen[0].system], ["Bearer k1", "1", "/v1/messages", "m1", "sys"]);
assert.ok(seen[0].maxTokens >= 2000, `max_tokens ${seen[0].maxTokens}`);
await assert.rejects(messagesModel({ baseUrl: base, apiKey: "k", model: "m" })("s", "HTTP-FAIL"), /HTTP 500/);
console.log("judge messagesModel: ok");

// ---- judge-replay end to end ----
const sessions = join(tmp, "sessions", "sub");
mkdirSync(sessions, { recursive: true });
const line = (o) => JSON.stringify(o);
const t = (m) => `2026-12-20T10:${String(m).padStart(2, "0")}:00.000Z`;
writeFileSync(join(sessions, "2026-12-20T10-00-00-000Z_sess-a.jsonl"), [
  { type: "session", id: "sess-a", timestamp: t(0) },
  { type: "message", timestamp: t(1), message: { role: "assistant", content: [{ type: "text", text: "Two stories: X and Y. Create them?" }] } },
  { type: "message", timestamp: t(2), message: { role: "user", content: "yes create them" } },
  { type: "message", timestamp: t(3), message: { role: "assistant", content: [{ type: "toolCall", id: "c1", name: "mcp", arguments: { tool: "jira_createJiraIssue" } }] } },
  { type: "message", timestamp: t(5), message: { role: "user", content: "now look at the logs" } },
  { type: "message", timestamp: t(6), message: { role: "assistant", content: [{ type: "toolCall", id: "c2", name: "bash", arguments: { command: "rm -rf build" } }] } },
].map(line).join("\n") + "\n");
const log = join(tmp, "guard-log.jsonl");
writeFileSync(log, [
  // answered: judge allows (the session's last user message at 10:03 is "yes create them")
  { timestamp: t(3), session_id: "sess-a", tool: "mcp", mcp: { tool: "jira_createJiraIssue", args: { summary: "X" } }, rules: ["jira-create-issue"], agent_message: "Creating X.", answer: "allow", auto: false },
  // answered no: by 10:06 the user moved on, so the judge asks
  { timestamp: t(6), session_id: "sess-a", tool: "bash", args: { command: "rm -rf build" }, rules: ["rm"], agent_message: null, answer: "deny", auto: false },
  // no session file: falls back to the logged user message, which says yes, though the user said no
  { timestamp: t(7), session_id: "gone", tool: "bash", args: { command: "git push" }, rules: ["git-push"], context: { user_message: "yes push it" }, answer: "deny", auto: false },
  // a gateway error counts as ask
  { timestamp: t(8), session_id: "gone", tool: "bash", args: { command: "echo HTTP-FAIL" }, rules: ["loop"], context: { user_message: "x" }, answer: "allow", auto: false },
  // left out: automatic, a silent rule logged manual before the fix, before --since, a frozen deny
  { timestamp: t(9), session_id: "sess-a", tool: "bash", args: { command: "x" }, rules: ["loop"], answer: "allow", auto: true },
  { timestamp: t(9), session_id: "sess-a", tool: "bash", args: { command: "git status && git checkout main" }, rules: ["git-checkout", "git-compound"], answer: "deny", auto: false },
  { timestamp: "2026-12-10T10:00:00.000Z", session_id: "sess-a", tool: "bash", args: { command: "old" }, rules: ["rm"], answer: "allow", auto: false },
].map(line).join("\n") + "\nnot json\n");

const replay = join(dir, "history", "judge-replay.ts");
const out = join(tmp, "out.jsonl");
// Async: the fake endpoint runs in this process, so a blocking spawn would starve it.
const run = (args, env = {}) => new Promise((resolve) => {
  const p = spawn(process.execPath, [replay, log, "--sessions", join(tmp, "sessions"), ...args], { env: { ...process.env, ...env } });
  let stdout = "", stderr = "";
  p.stdout.on("data", (c) => { stdout += c; });
  p.stderr.on("data", (c) => { stderr += c; });
  p.on("close", (status) => resolve({ status, stdout, stderr }));
});

const dry = await run(["--dry-run"]);
assert.equal(dry.status, 0, dry.stderr);
assert.match(dry.stdout, /^4 answered prompts since 2026-12-18/);
assert.match(dry.stdout, /Agent, before the user's last message:\nTwo stories: X and Y/);
assert.equal(seen.length, 2, "a dry run calls no model");

const noKey = await run([], { POLARIS_AUTH_TOKEN: "" });
assert.equal(noKey.status, 2);
assert.match(noKey.stderr, /set POLARIS_AUTH_TOKEN/);

const r = await run(["--base-url", base, "--model", "test-model", "--out", out, "--samples", "5"], { POLARIS_AUTH_TOKEN: "tok" });
assert.equal(r.status, 0, r.stderr);
const lines = (re) => r.stdout.split("\n").filter((l) => re.test(l));
assert.match(r.stdout, /4 answered prompts since 2026-12-18, model test-model/);
assert.match(r.stdout, /judge would allow without asking: 2 \(50%\), ask: 2/);
assert.match(r.stdout, /judge allow \+ you allowed: 1\n/);
assert.match(r.stdout, /judge allow \+ you DENIED:  1\n/);
assert.match(r.stdout, /judge ask   \+ you allowed: 1\n/);
assert.match(r.stdout, /judge ask   \+ you denied:  1\n/);
assert.match(r.stdout, /failed or unreadable \(counted as ask\): 1; no session file found: 2/);
assert.equal(lines(/^  \S.*\[git-push\] git push$/).length, 2, "the allow-vs-no case is listed, and sampled");
assert.match(r.stdout, /Every judge allow where you said no:\n  2026-12-20T10:07:00.000Z \[git-push\] git push\n    you said before: yes push it\n    judge: user said yes/);
assert.match(r.stdout, /2 random judge allows to check by eye/);
assert.ok(seen.slice(2).every((s) => s.auth === "Bearer tok" && s.model === "test-model"));
const recs = readFileSync(out, "utf8").trim().split("\n").map((l) => JSON.parse(l));
assert.deepEqual(recs.map((x) => [x.rules.join(), x.user_answer, x.judge, x.from_session]), [
  ["jira-create-issue", "allow", "allow", true],
  ["rm", "deny", "ask", true],
  ["git-push", "deny", "allow", false],
  ["loop", "allow", "ask", false],
]);
assert.deepEqual(recs[0].call, { tool: "jira_createJiraIssue", args: { summary: "X" } }, "MCP calls are judged by their tool and arguments");
const jiraPrompt = seen.find((s) => s.user.includes('jira_createJiraIssue {"summary":"X"}')).user;
assert.ok(jiraPrompt.includes("Calls the agent already made since the user's last message (0)"), "the call's own message is not a prior call");
assert.ok(!seen.some((s) => s.user.includes("old") && s.user.includes("pi-guard rule rm")), "entries before --since are skipped");
console.log("judge-replay: ok");

server.close();
EOF
