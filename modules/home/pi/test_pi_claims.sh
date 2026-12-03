#!/usr/bin/env bash
#
# test_pi_claims - self-check for pi-claims' push-state claim detector and evidence ledger.
#
# Usage: test_pi_claims.sh <path to pi-claims.ts>
# Needs node >= 22.18, which imports .ts directly by stripping types.
set -euo pipefail

HOME="$(mktemp -d)" node --input-type=module - "$1" <<'EOF'
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { homedir } from "node:os";
import { join, resolve } from "node:path";
import { pathToFileURL } from "node:url";

const { default: claims, detectClaims, gitActions, createLedger, newRun, observe, isFresh } =
  await import(pathToFileURL(resolve(process.argv[2])).href);

// the detector finds push-state claims and returns the sentence they are in
for (const text of [
  "All set. Nothing is unpushed.",
  "There are 6 unpushed commits on main.",
  "The branch is not pushed yet.",
  "Everything is pushed.",
  "Your branch is up to date with 'origin/main'.",
  "main is 2 commits ahead of origin.",
  "Nothing to push.",
  "The rebase was already pushed.",
]) {
  const found = detectClaims(text);
  assert.equal(found.length, 1, text);
  assert.equal(found[0].family, "push", text);
}
assert.equal(detectClaims("I pushed the button. Pushing on.").length, 0);
assert.equal(detectClaims("Tests pass and the tree is clean.").length, 0);
assert.equal(detectClaims("").length, 0);
assert.equal(detectClaims("Done. There are 6 unpushed commits. Want me to push?")[0].sentence, "There are 6 unpushed commits.");

// git commands map to the repo they act on and what they mean for push state
assert.deepEqual(gitActions("git status -sb", "/r"), [{ repo: "/r", kind: "evidence" }]);
assert.deepEqual(gitActions("cd /a && git commit -m x && git push", "/r"),
  [{ repo: "/a", kind: "commit" }, { repo: "/a", kind: "push" }]);
assert.deepEqual(gitActions("git -C /b log @{u}..", "/r"), [{ repo: "/b", kind: "evidence" }]);
assert.deepEqual(gitActions("git rev-list --count origin/main..HEAD", "/r"), [{ repo: "/r", kind: "evidence" }]);
assert.deepEqual(gitActions("git fetch; git rebase origin/main", "/r"),
  [{ repo: "/r", kind: "mutation" }, { repo: "/r", kind: "mutation" }]);
assert.deepEqual(gitActions("git diff", "/r"), []);
assert.deepEqual(gitActions("ls && echo git push", "/r"), []);
assert.deepEqual(gitActions("cd sub && git status", "/r"), [{ repo: "/r/sub", kind: "evidence" }]);

// fresh = evidence (or a successful push) in this run, newer than the last mutation of that repo
{
  const l = createLedger();
  assert.equal(isFresh(l, "/r"), false, "no evidence at all");
  observe(l, { command: "git status -sb", cwd: "/r", isError: false });
  assert.equal(isFresh(l, "/r"), true);
  assert.equal(isFresh(l, "/other"), false, "evidence is per repo");
  observe(l, { command: "git commit -m x", cwd: "/r", isError: false });
  assert.equal(isFresh(l, "/r"), false, "stale after a commit");
  observe(l, { command: "git status", cwd: "/r", isError: true });
  assert.equal(isFresh(l, "/r"), false, "a failed check is not evidence");
  observe(l, { command: "git push", cwd: "/r", isError: false });
  assert.equal(isFresh(l, "/r"), true, "a successful push shows the state");
  newRun(l);
  assert.equal(isFresh(l, "/r"), false, "evidence from an earlier run does not count");
  observe(l, { command: "git status", cwd: "/r", isError: false });
  assert.equal(isFresh(l, "/r"), true);
  observe(l, { command: "git push", cwd: "/r", isError: true });
  assert.equal(isFresh(l, "/r"), false, "a failed push (rejected, say) makes earlier evidence stale");
}
// Two kinds of push claim. "unpushed" (local is ahead) is true right after the agent's own commit
// in this run with no push since. "pushed" (nothing unpushed, already pushed, up to date) asserts
// the remote side and always needs fresh evidence.
const polarity = (t) => detectClaims(t)[0]?.polarity;
for (const t of ["Fixed — commit `0202df61`, local not pushed.", "5 commits ready, unpushed.", "Branch has 9 unpushed commits.", "main is 2 commits ahead of origin."])
  assert.equal(polarity(t), "unpushed", t);
for (const t of ["Nothing is unpushed.", "Worktree clean and synced; nothing uncommitted or unpushed.", "Everything is pushed.",
  "Fixed in `58cd` — already pushed.", "Your branch is up to date with 'origin/main'.", "Nothing to push.", "Zero commits ahead of `origin/main`."])
  assert.equal(polarity(t), "pushed", t);
{
  const l = createLedger();
  observe(l, { command: "git commit -m x", cwd: "/r", isError: false });
  assert.equal(isFresh(l, "/r", "unpushed"), true, "own commit this run: local is ahead");
  assert.equal(isFresh(l, "/r", "pushed"), false, "but that says nothing about the remote");
  observe(l, { command: "git push", cwd: "/r", isError: false });
  assert.equal(isFresh(l, "/r", "unpushed"), false, "pushed since the commit");
  assert.equal(isFresh(l, "/r", "pushed"), true);
  observe(l, { command: "git commit -m y", cwd: "/r", isError: true });
  assert.equal(isFresh(l, "/r", "unpushed"), false, "a failed commit is no evidence");
  newRun(l);
  observe(l, { command: "git commit -m z", cwd: "/r", isError: false });
  newRun(l);
  assert.equal(isFresh(l, "/r", "unpushed"), false, "a commit from an earlier run does not count");
}
console.log("pi-claims detector and ledger: ok");

// The extension logs one line per claim at the end of a run, fresh or stale, and never continues.
const h = {};
claims({ on: (event, fn) => { h[event] = fn; } });
const ctx = { cwd: "/r", sessionManager: { getSessionId: () => "s1" } };
const tool = async (id, command, isError = false) => {
  await h.tool_execution_start({ toolCallId: id, toolName: "bash", args: { command } }, ctx);
  await h.tool_execution_end({ toolCallId: id, toolName: "bash", isError }, ctx);
};
const say = (text) => ({ role: "assistant", content: [{ type: "text", text }] });
const settle = async (text) => {
  await h.agent_end({ messages: [say(text)] }, ctx);
  return h.agent_before_settle({ entries: [], continue: false }, ctx);
};

await h.input({ text: "status?", source: "interactive" }, ctx);
await tool("a", "git status -sb");
assert.equal(await settle("Nothing is unpushed."), undefined, "shadow mode never continues");
await h.input({ text: "and now?", source: "interactive" }, ctx);
assert.equal(await settle("Still nothing unpushed."), undefined);
await h.input({ text: "push", source: "interactive" }, ctx);
await tool("b", "cd /other && git push");
await settle("Pushed. Everything is pushed.");
await h.session_compact({}, ctx);
await settle("No claims here.");

const log = readFileSync(join(homedir(), ".pi", "agent", "claims-log.jsonl"), "utf8").trim().split("\n").map((l) => JSON.parse(l));
assert.deepEqual(log.map((e) => [e.session_id, e.family, e.fresh, e.sentence, e.repo]), [
  ["s1", "push", true, "Nothing is unpushed.", "/r"],
  ["s1", "push", false, "Still nothing unpushed.", "/r"],
  ["s1", "push", true, "Everything is pushed.", "/other"],
]);
assert.ok(log.every((e) => typeof e.timestamp === "string"));
console.log("pi-claims shadow log: ok");

// "saved to Obsidian" claims: fresh only after a successful vault write in this run
assert.deepEqual(detectClaims("I saved the report to Obsidian.").map((c) => c.family), ["obsidian"]);
assert.deepEqual(detectClaims("Wrote it up in the vault under working/pi.").map((c) => c.family), ["obsidian"]);
assert.deepEqual(detectClaims("Obsidian is a note app.").length, 0);
{
  const toolCall = async (id, toolName, args, isError = false) => {
    await h.tool_execution_start({ toolCallId: id, toolName, args }, ctx);
    await h.tool_execution_end({ toolCallId: id, toolName, isError }, ctx);
  };
  const before = log.length;
  await h.input({ text: "write it up", source: "interactive" }, ctx);
  await settle("Saved it to Obsidian.");
  await toolCall("o1", "obsidian_deliver", { kind: "plan" }, true);
  await settle("Saved it to Obsidian.");
  await toolCall("o2", "obsidian_deliver", { kind: "plan" });
  await settle("Saved it to Obsidian.");
  await h.input({ text: "and the other one", source: "interactive" }, ctx);
  await toolCall("o3", "mcp", { tool: "obsidian_create_note", args: {} });
  await settle("Saved to the vault.");
  await toolCall("o4", "obsidian-mcp_obsidian_append_note", {});
  await settle("Also saved to the vault.");
  const all = readFileSync(join(homedir(), ".pi", "agent", "claims-log.jsonl"), "utf8").trim().split("\n").map((l) => JSON.parse(l)).slice(before);
  assert.deepEqual(all.map((e) => [e.family, e.fresh]), [["obsidian", false], ["obsidian", false], ["obsidian", true], ["obsidian", true], ["obsidian", true]]);
}
console.log("pi-claims obsidian family: ok");
EOF
