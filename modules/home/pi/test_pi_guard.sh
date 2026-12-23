#!/usr/bin/env bash
#
# test_pi_guard - self-check for pi-guard's agent_message field.
#
# Usage: test_pi_guard.sh <path to pi-guard.ts>
# Needs node >= 22.18, which imports .ts directly by stripping types.
set -euo pipefail

# HOME points at a scratch dir so the handler test writes its guard-log.jsonl there.
HOME="$(mktemp -d)" node --input-type=module - "$1" <<'EOF'
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { homedir } from "node:os";
import { join, resolve } from "node:path";
import { pathToFileURL } from "node:url";

const { default: guard, CODEGRAPH_NUDGE, MCP_POLICY, agentMessage, bypassReason, check, codeSearch, commandFamily, ghGrant, indexedRepo, mcpBypass, mcpPolicy, readOnly, unansweredQuestion } = await import(pathToFileURL(resolve(process.argv[2])).href);

const call = (id) => ({ type: "toolCall", id, name: "bash", arguments: {} });
const reply = (...content) => ({ type: "message", message: { role: "assistant", content } });

// short text is kept whole
assert.equal(agentMessage([reply({ type: "text", text: "running it" }, call("a"))], "a"), "running it");

// long text keeps only the last 1,000 characters
const long = "x".repeat(500) + "y".repeat(1000);
const kept = agentMessage([reply({ type: "text", text: long }, call("a"))], "a");
assert.equal(kept.length, 1000);
assert.equal(kept, "y".repeat(1000));

// no text, whitespace-only text, and no matching call all give null
assert.equal(agentMessage([reply(call("a"))], "a"), null);
assert.equal(agentMessage([reply({ type: "text", text: " \n " }, call("a"))], "a"), null);
assert.equal(agentMessage([reply({ type: "text", text: "hi" }, call("a"))], "other"), null);
assert.equal(agentMessage([], "a"), null);

// the message that issued this call wins, not the latest one
const branch = [
  reply({ type: "text", text: "first" }, call("a")),
  { type: "message", message: { role: "toolResult", content: [{ type: "text", text: "out" }] } },
  reply({ type: "text", text: "second" }, call("b")),
];
assert.equal(agentMessage(branch, "a"), "first");

// a call made by another tool is matched through its parent
assert.equal(agentMessage(branch, "b/1", "b"), "second");

// several text blocks join in order
assert.equal(agentMessage([reply({ type: "text", text: "one" }, { type: "text", text: "two" }, call("a"))], "a"), "one\ntwo");

console.log("pi-guard agent_message: ok");

assert.equal(commandFamily("bash", { command: "cd repo && git status -sb" }), "git status");
assert.equal(commandFamily("bash", { command: "gh pr view 1" }), "gh pr");
assert.equal(commandFamily("mcp", { tool: "jira_editJiraIssue", args: {} }), "jira_editJiraIssue");
assert.equal(commandFamily("read", { path: "x" }), null);
const questionBranch = [{ type: "message", message: { role: "user", content: "what happened?" } }];
assert.equal(unansweredQuestion(questionBranch, "what happened?"), true);
assert.equal(unansweredQuestion([...questionBranch, reply({ type: "text", text: "checking" }, call("a"))], "what happened?"), true);
assert.equal(unansweredQuestion([...questionBranch,
  { type: "message", message: { role: "assistant", stopReason: "stop", content: [{ type: "text", text: "A bad command." }] } },
], "what happened?"), false);
assert.equal(unansweredQuestion(questionBranch, "run `echo ?`"), false);

console.log("pi-guard log context helpers: ok");

// commands that discard uncommitted work ask; harmless neighbours don't
const rules = (cmd) => check(cmd.split(" ")).map(([name]) => name);
assert.deepEqual(rules("git checkout -- foo.nix"), ["git-checkout"]);
assert.deepEqual(rules("git checkout ."), ["git-checkout"]);
assert.deepEqual(rules("git stash drop"), ["git-stash-drop"]);
assert.deepEqual(rules("git stash clear"), ["git-stash-drop"]);
assert.deepEqual(rules("git switch --discard-changes main"), ["git-switch-discard"]);
assert.deepEqual(rules("git switch -f main"), ["git-switch-discard"]);
assert.deepEqual(rules("git stash"), []);
assert.deepEqual(rules("git stash pop"), []);
assert.deepEqual(rules("git switch main"), []);

// a plain commit trips nothing; --amend is called out on its own
assert.deepEqual(rules("git commit --amend --no-edit"), ["git-amend"]);
assert.deepEqual(rules("git commit -m fix"), []);

// hook and signing bypasses are their own rules; -n is only a bypass on commit (push -n is a dry run)
assert.deepEqual(rules("git commit --no-verify -m x"), ["git-no-verify"]);
assert.deepEqual(rules("git commit -n -m x"), ["git-no-verify"]);
assert.deepEqual(rules("git commit -anm x"), ["git-no-verify"]);
assert.deepEqual(rules("git -c core.hooksPath=/dev/null commit -m x"), ["git-no-verify"]);
assert.deepEqual(rules("git config core.hooksPath /dev/null"), ["git-no-verify"]);
assert.deepEqual(rules("git config --get core.hooksPath"), []);
assert.deepEqual(rules("SKIP=shellcheck git commit -m x"), ["git-no-verify"]);
assert.deepEqual(rules("SKIP=shellcheck git status"), []);
assert.deepEqual(rules("git push -n"), ["git-push"]);
assert.deepEqual(rules("git commit --no-gpg-sign -m x"), ["git-no-sign"]);
assert.deepEqual(rules("git -c commit.gpgsign=false commit -m x"), ["git-no-sign"]);
assert.deepEqual(rules("git config commit.gpgsign false"), ["git-no-sign"]);
assert.deepEqual(rules("git config --get commit.gpgsign"), []);

// anything that changes history is git-history, rebase --continue and force pushes included
for (const c of ["git rebase --continue", "GIT_EDITOR=true git rebase --continue", "git rebase origin/main", "git rebase --abort",
  "git merge main", "git cherry-pick abc", "git reset --hard HEAD~1", "git reset --soft HEAD~1", "git revert abc", "git pull",
  "git pull --rebase origin main", "git filter-repo --path x", "git update-ref refs/heads/x y", "git replace a b",
  "git sync", "git rewrite HEAD~3", "git push -f", "git push --force-with-lease origin x", "git push origin +main", "git push -uf origin x"])
  assert.deepEqual(rules(c), ["git-history"], c);
assert.deepEqual(rules("git merge-base main HEAD"), []);
assert.deepEqual(rules("git push -u origin x"), ["git-push"]);

// rm of paths inside a real temp dir doesn't ask; anything that could land elsewhere does
const fsm = await import("node:fs");
const osm = await import("node:os");
const tmp = fsm.mkdtempSync(join(osm.tmpdir(), "rm-"));
fsm.mkdirSync(join(tmp, "sub"));
fsm.symlinkSync("/", join(tmp, "link"));
assert.deepEqual(rules(`rm -rf ${tmp}/sub`), []);
assert.deepEqual(rules(`rm -rf ${tmp}/sub/*`), []);
assert.deepEqual(rules(`rmdir ${tmp}/sub`), []);
assert.deepEqual(rules(`rm ${tmp}/link`), []); // removes the link, not its target
assert.deepEqual(rules(`rm -rf ${tmp}/link/`), ["rm"]); // trailing / follows the link
assert.deepEqual(rules(`rm -rf ${tmp}/link/Users`), ["rm"]);
assert.deepEqual(rules(`rm -rf ${tmp}/missing/x`), ["rm"]);
assert.deepEqual(rules(`rm -rf ${tmp}/sub src`), ["rm"]);
assert.deepEqual(rules(`rm -rf ${tmp}/../x`), ["rm"]);
assert.deepEqual(rules(`rm -rf ${osm.tmpdir()}/*`), ["rm"]);
assert.deepEqual(rules("rm -rf /tmp"), ["rm"]);
assert.deepEqual(rules("rm -rf /tmp/$X"), ["rm"]);
assert.deepEqual(rules("TMPDIR=/Users rm -rf $TMPDIR/me"), ["rm"]);
assert.deepEqual(rules("rm -rf /tmp/{a,/Users}"), ["rm"]);
assert.deepEqual(rules("rm -rf $tmp"), ["rm"]);
assert.deepEqual(rules("rm -rf"), ["rm"]);
fsm.rmSync(tmp, { recursive: true });

console.log("pi-guard check: ok");

// direct calls to APIs that have an MCP server are found, with host, path and method
const bypass = (cmd) => mcpBypass(cmd).map(({ server, host, path, method }) => `${server} ${method} ${host}${path}`);
assert.deepEqual(bypass("curl -s https://acme.atlassian.net/rest/api/3/issue/OPS-1"),
  ["jira GET acme.atlassian.net/rest/api/3/issue/OPS-1"]);
assert.deepEqual(bypass("curl -X POST -H 'Content-Type: application/json' https://api.atlassian.com/ex/jira/abc/rest/api/3/search?jql=x -d '{}'"),
  ["jira POST api.atlassian.com/ex/jira/abc/rest/api/3/search?jql=x"]);
assert.deepEqual(bypass('curl -H "Authorization: Bearer $FH" https://api.firehydrant.io/v1/incidents'),
  ["firehydrant GET api.firehydrant.io/v1/incidents"]);

// a URL held in a variable earlier in the same command
assert.deepEqual(bypass('URL=https://api.firehydrant.io/v1/incidents; curl -s "$URL?page=2"'),
  ["firehydrant GET api.firehydrant.io/v1/incidents?page=2"]);
assert.deepEqual(bypass("export SITE=acme.atlassian.net && curl -d x https://${SITE}/rest/api/3/issue"),
  ["jira POST acme.atlassian.net/rest/api/3/issue"]);

// wget and httpie
assert.deepEqual(bypass("wget -qO- https://api.firehydrant.io/v1/incidents"), ["firehydrant GET api.firehydrant.io/v1/incidents"]);
assert.deepEqual(bypass("wget --method=DELETE https://acme.atlassian.net/rest/api/3/issue/OPS-1"),
  ["jira DELETE acme.atlassian.net/rest/api/3/issue/OPS-1"]);
assert.deepEqual(bypass("http GET api.firehydrant.io/v1/incidents Authorization:x"), ["firehydrant GET api.firehydrant.io/v1/incidents"]);
assert.deepEqual(bypass("https acme.atlassian.net/rest/api/3/issue summary=hi"), ["jira POST acme.atlassian.net/rest/api/3/issue"]);

// nested in a substitution or a shell wrapper
assert.deepEqual(bypass('echo "$(curl -s https://api.firehydrant.io/v1/alerts)"'), ["firehydrant GET api.firehydrant.io/v1/alerts"]);
assert.deepEqual(bypass("bash -c 'curl https://api.firehydrant.io/v1/alerts'"), ["firehydrant GET api.firehydrant.io/v1/alerts"]);

// other hosts, and commands that only mention a matching host, pass
assert.deepEqual(bypass("curl -s https://api.github.com/repos/x/y"), []);
assert.deepEqual(bypass("curl https://atlassian.net.evil.example/rest"), []);
assert.deepEqual(bypass("echo api.firehydrant.io"), []);
assert.deepEqual(bypass("grep -rn acme.atlassian.net ."), []);
assert.deepEqual(bypass('git commit -m "deny curl to api.firehydrant.io"'), []);
assert.deepEqual(rules("echo api.firehydrant.io"), []);

console.log("pi-guard mcp-bypass: ok");

// the handler denies without prompting and logs host, path, method and session
let handler, inputHandler, approvalHandler;
guard({
  on: (event, fn) => { if (event === "tool_call") handler = fn; if (event === "input") inputHandler = fn; },
  events: { on: (event, fn) => { if (event === "pi-mcp-adapter:tool-approval-request") approvalHandler = fn; } },
});
const ctx = {
  hasUI: true,
  ui: { confirm: () => { throw new Error("mcp-bypass must not prompt"); } },
  sessionManager: { getSessionId: () => "sess-1", getBranch: () => [] },
};
const run = (command) => handler({ toolName: "bash", toolCallId: "t1", input: { command } }, ctx);
assert.deepEqual(await run("curl https://acme.atlassian.net/rest/api/3/issue/OPS-1"), { block: true, reason: bypassReason("jira") });
assert.deepEqual(await run("curl -X PATCH https://api.firehydrant.io/v1/incidents/42"), { block: true, reason: bypassReason("firehydrant") });
assert.equal(await run("echo api.firehydrant.io"), undefined);
assert.match(bypassReason("jira"), /jira_getJiraIssue, jira_searchJiraIssuesUsingJql,[\s\S]*stop and tell the user/);
assert.match(bypassReason("firehydrant"), /firehydrant_list-incidents, firehydrant_create-incident,/);

const log = readFileSync(join(homedir(), ".pi", "agent", "guard-log.jsonl"), "utf8").trim().split("\n").map((l) => JSON.parse(l));
assert.equal(log.length, 2);
assert.equal(log[0].schema_version, 2);
assert.deepEqual(log[0].context, { user_message: "", unanswered_question: false, turn_tool_calls: [], similar_calls_last_10: 0 });
assert.deepEqual(log[1].context.turn_tool_calls.map((c) => c.command_family), ["curl"]);
assert.equal(log[1].context.similar_calls_last_10, 1);
assert.deepEqual(log.map((e) => [e.session_id, e.rules, e.requests, e.answer, e.auto]), [
  ["sess-1", ["mcp-bypass"], [{ host: "acme.atlassian.net", path: "/rest/api/3/issue/OPS-1", method: "GET" }], "deny", true],
  ["sess-1", ["mcp-bypass"], [{ host: "api.firehydrant.io", path: "/v1/incidents/42", method: "PATCH" }], "deny", true],
]);

console.log("pi-guard mcp-bypass handler: ok");

// amending is never allowed: denied without prompting, also through the ca/can git aliases
for (const cmd of ["git commit --amend --no-edit", "git can", "git ca -m x", "bash -c 'git commit --amend'"]) {
  const res = await run(cmd);
  assert.equal(res?.block, true, cmd);
  assert.match(res.reason, /never amend/, cmd);
}
console.log("pi-guard amend: ok");

// skipping hooks or signing is never allowed either, including nested in a wrapper
for (const cmd of ["git commit --no-verify -m x", "git commit -n -m x", "SKIP=lint git commit -m x", "bash -c 'git commit --no-verify'", "bash -c 'git commit -n -m x'"]) {
  const res = await run(cmd);
  assert.equal(res?.block, true, cmd);
  assert.match(res.reason, /skipping hooks/, cmd);
}
for (const cmd of ["git commit --no-gpg-sign -m x", "git -c commit.gpgsign=false commit -m x", "bash -c 'git commit --no-gpg-sign'"]) {
  const res = await run(cmd);
  assert.equal(res?.block, true, cmd);
  assert.match(res.reason, /commit signing/, cmd);
}
console.log("pi-guard hook/signing bypass: ok");

// Wrappers with flags, shell grouping, line continuations, git.nix aliases, inline aliases and
// hook-skipping env vars all reach the rules. A fresh session per call keeps the loop rule out.
let asked = 0, wrapSession = 0;
const askCtx = {
  hasUI: true,
  ui: { confirm: async () => { asked++; return true; } },
  sessionManager: { getSessionId: () => `sess-w${wrapSession}`, getBranch: () => [] },
};
const verdict = async (command) => {
  asked = 0;
  wrapSession++;
  const res = await handler({ toolName: "bash", toolCallId: "t3", input: { command } }, askCtx);
  if (!res?.block) return asked ? "ask" : "allow";
  if (/skipping hooks/.test(res.reason)) return "deny:hooks";
  if (/commit signing/.test(res.reason)) return "deny:sign";
  if (/never amend/.test(res.reason)) return "deny:amend";
  if (/never change git history/.test(res.reason)) return "deny:history";
  if (/heredocs \(<<EOF\) are never allowed/.test(res.reason)) return "deny:heredoc";
  if (/one git command per call/.test(res.reason)) return "deny:git-compound";
  if (/as its own command/.test(res.reason)) return "deny:compound";
  return "deny:other";
};
for (const cmd of [
  "rtk git commit --no-verify -m x",
  "sudo -u root git commit --no-verify -m x",
  "command -p git commit -n -m x",
  "caffeinate -i git commit -n -m x",
  "env -i PATH=/usr/bin git commit --no-verify -m x",
  "/usr/bin/sudo git commit --no-verify -m x",
  "(git commit --no-verify -m x)",
  "{ git commit -n -m x; }",
  "if true; then git commit --no-verify -m x; fi",
  "git commit -m x \\\n--no-verify",
  "git commit --no-veri -m x",
  "git cm x -n",
  "git -c alias.x='commit --no-verify' x -m m",
  "git config alias.ci '!git commit --no-verify'",
  "git --config-env=core.hooksPath=HOOKS commit -m x",
  "GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=/dev/null git commit -m x",
  "GIT_CONFIG_PARAMETERS=\"'core.hooksPath=/dev/null'\" git commit -m x",
  "HUSKY=0 git commit -m x",
  "LEFTHOOK=0 git push",
  "PRE_COMMIT_ALLOW_NO_CONFIG=1 git commit -m x",
  "bash -c 'git commit -m x -n'",
  "sh -c \"git commit -nm x -n\"",
  "HUSKY=0 bash -c 'git commit -m x'",
]) assert.equal(await verdict(cmd), "deny:hooks", cmd);
for (const cmd of [
  "git -c gpg.program=/usr/bin/true commit -m x",
  "git config gpg.program /usr/bin/true",
  "git config --global gpg.program true",
  "git commit --no-gpg-s -m x",
  "sudo -u me git commit --no-gpg-sign -m x",
]) assert.equal(await verdict(cmd), "deny:sign", cmd);
for (const cmd of ["rtk git ca -m x", "(git can)", "git cb x && git ca"]) assert.equal(await verdict(cmd), "deny:amend", cmd);
for (const cmd of [
  "caffeinate git push --force",
  "sudo -u root git reset --hard",
  "! git reset --hard",
  "while true; do git push -f; done",
  "git rewrite HEAD~3",
  "git sync",
  "git push \\\n--force",
  "bash -c 'git rebase main'",
  "echo $(git cherry-pick abc)",
  // nested: a quoted subcommand, and global options that take a separate value
  "bash -c 'git \"rebase\" main'",
  "bash -c \"git 'merge' x\"",
  "bash -c 'git --work-tree /x rebase main'",
  "bash -c 'git --git-dir /x/.git -C \"/a b\" reset --hard'",
  "bash -c 'git --namespace n push --force'",
  "bash -c 'git \"push\" -f'",
]) assert.equal(await verdict(cmd), "deny:history", cmd);
assert.equal(await verdict("git cm x"), "allow");
for (const cmd of [
  "arch -arm64 git push",
  "rtk git push",
  "for i in 1; do rm -rf ~/x; done",
  "(rm -rf x)",
  "{ git push; }",
  "git co .",
  "git wr path",
  "git config alias.st status",
  "bash -c '/bin/rm -rf x'",
  "sh -c '\\rm -rf x'",
  "cd x && # it's wedged\ngit push",
  "# don't worry\ngh run cancel 1",
  "ls # it's fine\nrm -rf x",
  "echo a\\\n#; rm -rf x",
  "cd /x && git push -u origin HEAD",
  "git -C /x push",
  "cd x\ngit push",
]) assert.equal(await verdict(cmd), "ask", cmd);
// every heredoc is denied without asking, whatever follows it; a here-string is fine
for (const cmd of [
  "cat > f <<'EOF'\nit's\nEOF\nrm -rf x",
  "cat > f <<EOF\nsay \"hi\nEOF\nrm -rf x",
  "cat <<-EOF > f\n\tit's\n\tEOF\nrm -rf x",
  "cat > /tmp/b.md <<'EOF'\nIt's done\nEOF\ngh pr create --body-file /tmp/b.md",
  "cat > /tmp/b.md <<EOF\nsay \"hi\nEOF\ngit push",
  "cat <<A <<'B'\nit's\nA\ndon't\nB\ngit push",
  "cat > f <<E'OF'\nit's\nEOF\ngit push",
  "cat > f <<\"E\"OF\nit's\nEOF\ngit push",
  "cat > f <<'EOF'\ngit push\nrm -rf /\nEOF",
  "cat <<-EOF > f\n\tgh pr create --fill\n\tEOF\necho ok",
  "cat > f <<'EOF'\nEO\\\nF\nrm -rf x\nEOF",
  "cat > f <<EOF\nC:\\\\\nEOF",
  "cat > f <<'EOF'\nit's\n",
  "python3 - <<'EOF'\nprint(1)\nEOF",
  "git commit -F - <<'EOF'\nmsg\nEOF",
  "gh pr create --title t --body \"$(cat <<'EOF'\nIt's done\nEOF\n)\"",
]) assert.equal(await verdict(cmd), "deny:heredoc", cmd);
assert.equal(await verdict("cat <<<\"git push\""), "allow");

// pi-background-tasks' bg_run runs a shell command outside the bash tool: same rules apply
const bgVerdict = async (command) => {
  asked = 0;
  wrapSession++;
  const res = await handler({ toolName: "bg_run", toolCallId: "t4", input: { command } }, askCtx);
  if (!res?.block) return asked ? "ask" : "allow";
  return /skipping hooks/.test(res.reason) ? "deny:hooks" : "deny:other";
};
assert.equal(await bgVerdict("git push --force"), "deny:other");
assert.equal(await bgVerdict("git push"), "ask");
assert.equal(await bgVerdict("rm -rf x"), "ask");
assert.equal(await bgVerdict("git commit --no-verify -m x"), "deny:hooks");
assert.equal(await bgVerdict("npm test"), "allow");
console.log("pi-guard bg_run: ok");
// a push or gh write sharing a call with another command is denied, so it is only ever asked alone
for (const cmd of [
  "git add -A && git commit -m x && git push",
  "git push origin main && gh pr create --fill",
  "git push 2>&1 | tail -3",
  "git commit -m x; echo; git log --oneline -1; git push 2>&1 | tail -1",
  "if git push; then gh pr create --fill; fi",
  "git log\\\n#; git push",
  "echo $(gh api repos/o/r/issues -f title=x)",
]) assert.equal(await verdict(cmd), "deny:compound", cmd);
// a git command that changes state sharing a call with another command is denied too
for (const cmd of [
  "git checkout ORIG_HEAD -- foo && git diff --check",
  "git stash drop || git status",
]) assert.equal(await verdict(cmd), "deny:git-compound", cmd);
// history changes are denied as such, chained or not
for (const cmd of [
  "git checkout ORIG_HEAD -- $(git diff --name-only --diff-filter=U) && git diff --check; GIT_EDITOR=true git rebase --continue",
  "git status; git reset --hard",
  "git rebase main 2>&1 | tail -5",
  "git sync && git log --oneline -3",
  "GIT_EDITOR=true git rebase --continue",
]) assert.equal(await verdict(cmd), "deny:history", cmd);
// read-only git chains and commits, chained or not, run
for (const cmd of [
  "git status -sb && git log --oneline -3",
  "git diff --stat; git diff --check",
  "git log --oneline | head -5",
  "git add -A && git commit -m x",
  "make check && git commit -m x",
  "cd /x && git commit -m x",
]) assert.equal(await verdict(cmd), "allow", cmd);
// a heredoc the guard can't be sure of fails closed: unterminated, or `<<` that may be arithmetic
for (const cmd of [
  "cat > f <<'EOF'\nit's\nrm -rf x",
  "x=$((1<<EOF))\nrm -rf x\nEOF",
  "echo $((1<<2))\nrm -rf x",
  "(( y = 1<<EOF ))\nrm -rf x\nEOF",
  "x=$((1<<EOF))\ngit push\nEOF",
  // `((` opened on an earlier line still makes `<<` a shift
  "((\n1<<EOF))\nrm -rf x\nEOF",
  "x=$((\n1<<EOF))\nrm -rf x\nEOF",
  // a quoted `))` must not cancel the `((`
  "echo '))'; ((\n1<<EOF))\nrm -rf x\nEOF",
  "echo '))'; (( 1<<EOF ))\nrm -rf x\nEOF",
  // `<<` inside `${...}` is text and inside `$[...]` a shift: the delimiter swallows the closer
  "echo ${x-<<EOF}\nrm -rf x\nEOF}",
  "echo ${x:0<<EOF}\nrm -rf x\nEOF}",
  "echo $[1<<EOF]\nrm -rf x\nEOF]",
  // `<<` in an assignment subscript is a shift, with or without the closer in the delimiter
  "a[1<<EOF]=1\nrm -rf x\nEOF]=1",
  "a[1<<EOF ]=1\nrm -rf x\nEOF",
  // unquoted delimiter: bash joins `EO\` + `F` into `EOF` and ends the heredoc there
  "cat <<EOF\nEO\\\nF\nrm -rf x\nEOF",
]) assert.notEqual(await verdict(cmd), "allow", cmd);
for (const cmd of [
  "sudo -u root git status",
  "rtk git status",
  "caffeinate -t 300 make build",
  "(git status)",
  "{ git log -1; }",
  "if true; then git status; fi",
  "git log $(git merge-base HEAD main)..HEAD",
  "git merge-base HEAD main",
  "git config --get alias.ci",
  "git config --get gpg.program",
  "echo '(git commit --no-verify)'",
  "echo 'rm -rf x'",
  "git commit-tree HEAD^{tree} -m x | cat",
  // a command inside a comment never runs; a comment of 3+ plain words is narration (tested below)
  "git status # git push",
  "echo a#b; git log -1",
]) assert.equal(await verdict(cmd), "allow", cmd);
// nesting scans the raw text, single quotes included: ruby/perl backticks and a later `sh -c`
// run single-quoted text, and an apostrophe in a comment must not hide a real $(...)
for (const cmd of [
  "echo `rm x`",
  "echo \"$(rm x)\"",
  "echo \"`rm x`\"",
  "bash -c 'rm x'",
  "node -e '`ok`' $(rm y)",
  "perl -e '`rm -rf x`'",
  "docker exec c sh -c '$(rm -rf x)'",
]) assert.equal(await verdict(cmd), "ask", cmd);
for (const cmd of [
  "ls # it's\necho \"$(git push --force)\" # '",
  "ruby -e '`git push --force`'",
]) assert.match(await verdict(cmd), /^deny/, cmd);
console.log("pi-guard wrappers/grouping/aliases: ok");

// gh commands that write to GitHub ask, directly and nested; reads don't
assert.deepEqual(rules("gh pr create --fill"), ["gh-write"]);
assert.deepEqual(rules("gh pr --repo o/r comment 1 -b x"), ["gh-write"]);
assert.deepEqual(rules("gh run rerun 123 --failed"), ["gh-write"]);
assert.deepEqual(rules("gh api repos/o/r/pulls/1/reviews --method POST"), ["gh-write"]);
assert.deepEqual(rules("gh api -XPATCH repos/o/r"), ["gh-write"]);
assert.deepEqual(rules("gh api repos/o/r/issues -f title=x"), ["gh-write"]);
assert.deepEqual(rules("gh api repos/o/r/pulls/1/reviews --input -"), ["gh-write"]);
assert.deepEqual(rules("gh api -X DELETE repos/o/r"), ["gh-delete"]);
assert.deepEqual(rules("gh release delete v1"), ["gh-delete"]);
assert.deepEqual(rules("gh api repos/o/r/pulls -X GET -f state=open"), []);
assert.deepEqual(rules("gh pr view 1 --json url"), []);
assert.deepEqual(rules("gh pr list"), []);
assert.deepEqual(rules("gh run view 123 --log-failed"), []);
for (const cmd of [
  "gh pr create --title 'x' --body 'y'",
  "gh pr merge 1 --squash",
  "gh pr close 1",
  "gh pr review 1 --approve",
  "gh issue comment 1 -b x",
  "gh workflow run deploy.yml",
  "gh run cancel 1",
  "gh secret set TOKEN < f",
  "gh repo fork o/r",
  "gh api graphql -f query='mutation { addComment(input: {}) { clientMutationId } }'",
  "bash -c 'gh pr create --fill'",
  "URL=$(gh pr create --fill)",
  "R=$(gh api --method=POST repos/o/r/dispatches)",
]) assert.equal(await verdict(cmd), "ask", cmd);
for (const cmd of [
  "gh pr view 1 --json headRefOid,url",
  "gh pr checks 1",
  "gh pr diff 1",
  "gh run list --limit 5",
  "gh api repos/o/r/pulls --jq '.[].number'",
  "gh api graphql -f query='query { viewer { login } }'",
  "N=$(gh pr view 1 --json number --jq .number)",
  "X=$(gh api graphql -f query='{ viewer { login } }')",
  "echo 'gh pr create'",
]) assert.equal(await verdict(cmd), "allow", cmd);
console.log("pi-guard gh writes: ok");

// MCP tool names resolve the way the adapter resolves them
const policyOf = (...a) => mcpPolicy(...a)?.tool ?? null;
assert.equal(policyOf("glean_chat"), "glean_chat");
assert.equal(policyOf("glean-chat"), "glean_chat");
assert.equal(policyOf("mcp__glean__chat"), "glean_chat");
assert.equal(policyOf("chat", "glean"), "glean_chat");
assert.equal(policyOf("chat"), "glean_chat");
assert.equal(policyOf("chat", "other"), null);
assert.equal(policyOf("chat", undefined, false), null);
assert.equal(policyOf("glean_search"), null);
assert.equal(policyOf("glean_read_document"), null);

console.log("pi-guard mcp policy: ok");

// glean_chat is denied with no prompt on the proxy and direct paths; search and read_document pass
const GLEAN_CHAT = "Glean chat returns an AI summary, not the source. Use glean_search to find the documents or Slack "
  + 'threads (use app: slack and channel or type: "direct message" for Slack), then glean_read_document on the '
  + "result URLs to get the full content. Quote messages verbatim with their author, timestamp and URL instead "
  + "of paraphrasing.";
let mcpHandler, approval;
let confirms = 0;
guard({
  on: (event, fn) => { if (event === "tool_call") mcpHandler = fn; },
  events: { on: (event, fn) => { if (event === "pi-mcp-adapter:tool-approval-request") approval = fn; } },
});
const mcpCtx = {
  hasUI: true,
  ui: { confirm: async () => { confirms++; return true; } },
  sessionManager: { getSessionId: () => "sess-2", getBranch: () => [] },
};
const callTool = (toolName, input) => mcpHandler({ toolName, toolCallId: "t2", input }, mcpCtx);
const blocked = { block: true, reason: GLEAN_CHAT };
assert.deepEqual(await callTool("mcp", { tool: "glean_chat", args: { message: "what did ops decide?" } }), blocked);
assert.deepEqual(await callTool("mcp", { tool: "chat", server: "glean", args: '{"message":"as a string"}' }), blocked);
assert.deepEqual(await callTool("glean_chat", { message: "direct" }), blocked);
assert.equal(await callTool("mcp", { tool: "glean_search", args: { query: "deploy", app: "slack", channel: "ops" } }), undefined);
assert.equal(await callTool("mcp", { tool: "glean_read_document", args: { urls: ["https://x.slack.com/archives/C1/p1"] } }), undefined);
assert.equal(await callTool("mcp", { search: "glean chat" }), undefined);
assert.equal(confirms, 0);

// the approval backstop denies script calls the hook never saw, and leaves other tools alone
const broker = (prefixedToolName, origin, args = {}) => {
  let handler = null;
  approval({ serverName: "glean", prefixedToolName, originalToolName: prefixedToolName.replace(/^glean_/, ""), args, origin, claim: (h) => { handler = h; return true; } });
  return handler && handler();
};
assert.equal(await broker("glean_chat", "script", { message: "from a script" }), "deny");
assert.equal(broker("glean_search", "script"), null);
assert.equal(broker("glean_read_document", "proxy"), null);

const mcpLog = readFileSync(join(homedir(), ".pi", "agent", "guard-log.jsonl"), "utf8").trim().split("\n").map((l) => JSON.parse(l)).filter((e) => e.mcp);
assert.deepEqual(mcpLog.map((e) => [e.session_id, e.tool, e.rules, e.mcp.args.message, e.mcp.origin, e.answer, e.auto]), [
  ["sess-2", "mcp", ["glean-chat"], "what did ops decide?", "proxy", "deny", true],
  ["sess-2", "mcp", ["glean-chat"], "as a string", "proxy", "deny", true],
  ["sess-2", "glean_chat", ["glean-chat"], "direct", "direct", "deny", true],
  ["sess-2", "glean_chat", ["glean-chat"], "from a script", "script", "deny", true],
]);

// a prompt entry asks once: the adapter's approval for the same call doesn't ask again
MCP_POLICY.test_tool = { rule: "test-prompt", action: "prompt", reason: "test tool" };
assert.equal(await callTool("mcp", { tool: "test_tool", args: {} }), undefined);
assert.equal(await broker("test_tool", "proxy"), "allow_once");
assert.equal(confirms, 1);
assert.equal(await broker("test_tool", "script"), "allow_once");
assert.equal(confirms, 2);
delete MCP_POLICY.test_tool;

console.log("pi-guard mcp policy handler: ok");

// Secret reads are denied on the four read tools; every other kind passes
const SECRET_DENY = "Reading Secret values is blocked. If you need to know a Secret exists or what keys it has, tell the user and ask.";
const secretRule = (tool, args) => mcpPolicy(tool, undefined, false, args)?.rule ?? null;
for (const kind of ["Secret", "secret", "SECRETS", "v1/Secret", "secret/db-creds", "pods,secrets"]) {
  assert.equal(secretRule("kubernetes_resources_get", { apiVersion: "v1", kind, name: "x" }), "k8s-secret-read", kind);
  assert.equal(secretRule("kubernetes_resources_list", { apiVersion: "v1", kind }), "k8s-secret-read", kind);
  assert.equal(secretRule("gcp-gke_get_k8s_resource", { resourceType: kind }), "k8s-secret-read", kind);
  assert.equal(secretRule("gcp-gke_describe_k8s_resource", { resourceType: kind, name: "x" }), "k8s-secret-read", kind);
}
for (const kind of ["Pod", "pods", "apps/v1/Deployment", "configmaps", "SecretProviderClass"]) {
  assert.equal(secretRule("kubernetes_resources_get", { apiVersion: "v1", kind }), null, kind);
  assert.equal(secretRule("gcp-gke_get_k8s_resource", { resourceType: kind }), null, kind);
}
assert.deepEqual(await callTool("mcp", { tool: "kubernetes_resources_get", args: { apiVersion: "v1", kind: "Secret", name: "db" } }),
  { block: true, reason: SECRET_DENY });
assert.deepEqual(await callTool("gcp-gke_describe_k8s_resource", { parent: "p", resourceType: "secrets", name: "db" }), { block: true, reason: SECRET_DENY });
assert.equal(await callTool("mcp", { tool: "kubernetes_resources_list", args: { apiVersion: "v1", kind: "Pod" } }), undefined);
assert.equal(await callTool("gcp-gke_get_k8s_resource", { parent: "p", resourceType: "deployments" }), undefined);
assert.equal(await broker("kubernetes_resources_get", "script", { apiVersion: "v1", kind: "Secret" }), "deny");
assert.equal(broker("kubernetes_resources_get", "script", { apiVersion: "v1", kind: "Pod" }), null);

console.log("pi-guard mcp secret reads: ok");

// a bare name shared by two servers takes the strictest matching action, whatever the table order
const bareRule = (tool) => mcpPolicy(tool)?.tool ?? null;
assert.equal(bareRule("search"), "jira_search");
MCP_POLICY.glean_search = { rule: "test-allow", action: "allow" };
assert.equal(bareRule("search"), "jira_search");
assert.equal(mcpPolicy("search", "glean").tool, "glean_search");
delete MCP_POLICY.glean_search;
assert.equal(bareRule("list_alerts"), null);
for (const [first, second] of [["firehydrant_list-alerts", "gcp-monitoring_list_alerts"], ["gcp-monitoring_list_alerts", "firehydrant_list-alerts"]]) {
  MCP_POLICY[first] = { rule: "test-prompt", action: "prompt", reason: "x" };
  MCP_POLICY[second] = { rule: "test-deny", action: "deny", reason: "x" };
  assert.equal(bareRule("list_alerts"), second);
  assert.equal(bareRule("list-alerts"), second);
  delete MCP_POLICY[first];
  delete MCP_POLICY[second];
}

console.log("pi-guard mcp bare-name collisions: ok");

// every entry in the table does what it says through the hook: deny blocks with its reason, prompt asks
assert.equal(MCP_POLICY.glean_memory.reason, "Glean Memory is not used. Use engram (mem_save / mem_search) for memory.");
assert.equal(MCP_POLICY["obsidian-mcp_obsidian_get_daily_note"].reason,
  "Daily/ is generated and read-only. Use mem_save to record work; use obsidian_read_note to read an existing daily note.");
// vault edits to a single note pass silently; a move still asks; Daily/ is still denied
for (const t of ["obsidian-mcp_obsidian_create_note", "obsidian-mcp_obsidian_append_note", "obsidian-mcp_obsidian_replace_in_note",
  "obsidian-mcp_obsidian_insert_at_heading", "obsidian-mcp_obsidian_replace_section", "obsidian-mcp_obsidian_update_frontmatter"]) {
  assert.equal(mcpPolicy(t), null, t);
}
assert.equal(mcpPolicy("obsidian-mcp_obsidian_move_note")?.action, "prompt");
assert.equal(mcpPolicy("obsidian-mcp_obsidian_append_daily_log")?.action, "deny");
assert.match(MCP_POLICY["gcp-firestore_delete_database"].reason, /tell the user what to delete and why; they will do it\.$/);
assert.match(MCP_POLICY.kubernetes_configuration_view.reason, /kubernetes_configuration_contexts_list/);
assert.match(MCP_POLICY.jira_search.reason, /jira_searchJiraIssuesUsingJql[\s\S]*jira_searchConfluenceUsingCql/);
assert.match(MCP_POLICY["gcp-devknowledge_answer_query"].reason, /gcp-devknowledge_search_documents[\s\S]*gcp-devknowledge_get_documents/);
for (const [tool, entry] of Object.entries(MCP_POLICY)) {
  if (entry.match) continue;
  const before = confirms;
  const result = await callTool("mcp", { tool, args: {} });
  if (entry.action === "deny") assert.deepEqual(result, { block: true, reason: entry.reason }, tool);
  else assert.equal(result, undefined, tool);
  assert.equal(confirms - before, entry.action === "prompt" ? 1 : 0, tool);
}

console.log("pi-guard mcp policy table: ok");

// codegraph nudge: code searches only, never another command's output being filtered
for (const command of ["grep -rn foo .", "rg foo", "find . -name '*.ts'", "fd foo", "ag foo",
  "/usr/bin/grep foo x", "FOO=1 rg foo", "rtk grep foo .", "cd src && rg foo", "rg foo | head"]) {
  assert.equal(codeSearch("bash", { command }), true, command);
}
for (const command of ["ps aux | grep node", "git log | rg fix", "cat x", 'echo "grep foo"', "git grep foo", ""]) {
  assert.equal(codeSearch("bash", { command }), false, command);
}
assert.equal(codeSearch("grep", { pattern: "foo" }), true);
assert.equal(codeSearch("find", { pattern: "*.ts" }), true);
assert.equal(codeSearch("read", { path: "x" }), false);

// only the repo root's .codegraph/ counts; a parent's (like ~/.codegraph) does not
const { mkdtempSync, mkdirSync: mkdir } = await import("node:fs");
const { tmpdir } = await import("node:os");
const scratch = mkdtempSync(join(tmpdir(), "nudge-"));
mkdir(join(scratch, ".codegraph"));
mkdir(join(scratch, "indexed", ".git"), { recursive: true });
mkdir(join(scratch, "indexed", ".codegraph"));
mkdir(join(scratch, "indexed", "src", "deep"), { recursive: true });
mkdir(join(scratch, "plain", ".git"), { recursive: true });
mkdir(join(scratch, "plain", "src"), { recursive: true });
assert.equal(indexedRepo(join(scratch, "indexed")), true);
assert.equal(indexedRepo(join(scratch, "indexed", "src", "deep")), true);
assert.equal(indexedRepo(join(scratch, "plain", "src")), false);
assert.equal(indexedRepo(join(scratch, "nogit")), false);

let resultHandler;
guard({ on: (event, fn) => { if (event === "tool_result") resultHandler = fn; } });
const result = (toolName, input, cwd) =>
  resultHandler({ toolName, input, content: [{ type: "text", text: "out" }] }, { cwd });
const indexed = join(scratch, "indexed", "src");
assert.deepEqual(await result("bash", { command: "rg foo" }, indexed),
  { content: [{ type: "text", text: "out" }, { type: "text", text: CODEGRAPH_NUDGE }] });
assert.deepEqual((await result("grep", { pattern: "foo" }, indexed)).content.at(-1).text, CODEGRAPH_NUDGE);
assert.equal(await result("bash", { command: "ps | grep x" }, indexed), undefined);
assert.equal(await result("bash", { command: "rg foo" }, join(scratch, "plain", "src")), undefined);

console.log("pi-guard codegraph nudge: ok");

// ---- Session state: freeze after a denial, stop, receipts, logged-only rules ----
const { isStop, nextState, shadowRules } = await import(pathToFileURL(resolve(process.argv[2])).href);
const guardLog = () => readFileSync(join(homedir(), ".pi", "agent", "guard-log.jsonl"), "utf8").trim().split("\n").map((l) => JSON.parse(l));

// a deny that never showed a dialog is logged auto, whichever rule made it
{
  let hard = 0;
  const hardCtx = {
    hasUI: true,
    ui: { confirm: () => { throw new Error("hard deny must not prompt"); }, select: () => { throw new Error("hard deny must not prompt"); } },
    sessionManager: { getSessionId: () => `sess-hard${hard}`, getBranch: () => [] },
  };
  const cmds = {
    "git-no-sign": "git commit --no-gpg-sign -m x",
    "git-history": "git rebase main",
    heredoc: "cat > f.txt <<'EOF'\nhi\nEOF",
    "git-compound": "git status && git checkout main",
  };
  for (const [rule, command] of Object.entries(cmds)) {
    hard++;
    const res = await handler({ toolName: "bash", toolCallId: "t-hard", input: { command } }, hardCtx);
    assert.equal(res?.block, true, rule);
    const rec = guardLog().filter((e) => e.session_id === `sess-hard${hard}`).at(-1);
    assert.ok(rec.rules.includes(rule), `${rule}: ${rec.rules}`);
    assert.deepEqual([rec.answer, rec.auto], ["deny", true], `${rule} is logged auto`);
  }
}
console.log("pi-guard hard deny logged auto: ok");

// ---- The judge answers before a dialog: allow skips it, anything else shows it ----
{
  const { JUDGE_MODEL, MCP_POLICY: policyTable } = await import(pathToFileURL(resolve(process.argv[2])).href);
  const realFetch = globalThis.fetch;
  const requests = [];
  let reply = () => ({ decision: "allow", reason: "the user asked for it" });
  globalThis.fetch = async (url, init) => {
    requests.push({ url, headers: init.headers, body: JSON.parse(init.body) });
    const r = await reply();
    if (r instanceof Error) throw r;
    return { ok: true, json: async () => ({ content: [{ type: "text", text: JSON.stringify(r) }] }) };
  };
  let n = 0, dialogs = 0, dialogText = "", answerYes = true, registry = true, authOk = true;
  const model = { provider: "polaris", id: "anthropic.Claude.Haiku", baseUrl: "https://gw.example" };
  const judgeCtx = () => ({
    hasUI: true,
    ui: {
      confirm: async (_t, text) => { dialogs++; dialogText = text; return answerYes; },
      select: async (text, [yes]) => { dialogs++; dialogText = text; return answerYes ? yes : "No"; },
      setStatus: () => {}, notify: () => {},
    },
    ...(registry && { modelRegistry: {
      find: (p, id) => (p === JUDGE_MODEL.provider && id === JUDGE_MODEL.id ? model : undefined),
      getApiKeyAndHeaders: async () => (authOk ? { ok: true, apiKey: "k-test", headers: { "x-extra": "1" } } : { ok: false, error: "no key" }),
    } }),
    sessionManager: { getSessionId: () => `sess-judge${n}`, getBranch: () => [
      { type: "message", message: { role: "user", content: "yes, delete notes.txt" } },
      { type: "message", message: { role: "assistant", content: [{ type: "text", text: "Deleting it." }, { type: "toolCall", id: "tj", name: "bash", arguments: {} }] } },
    ] },
  });
  const bash = async (command) => { n++; dialogs = 0; return handler({ toolName: "bash", toolCallId: "tj", input: { command } }, judgeCtx()); };
  const lastRec = () => guardLog().filter((e) => e.session_id === `sess-judge${n}`).at(-1);

  // allow: no dialog, logged automatic with the verdict
  assert.equal(await bash("rm notes.txt"), undefined);
  assert.equal(dialogs, 0);
  assert.deepEqual([lastRec().answer, lastRec().auto, lastRec().judge.decision, lastRec().judge.reason], ["allow", true, "allow", "the user asked for it"]);
  const req = requests.at(-1);
  assert.equal(req.url, "https://gw.example/v1/messages");
  assert.deepEqual([req.headers.authorization, req.headers["x-extra"], req.body.model], ["Bearer k-test", "1", "anthropic.Claude.Haiku"]);
  const sent = JSON.parse(req.body.messages[0].content);
  assert.deepEqual([sent.user_messages, sent.agent_text_with_call, sent.call.rule, sent.call.tool, sent.call.args],
    [["yes, delete notes.txt"], "Deleting it.", "rm", "bash", { command: "rm notes.txt" }]);
  assert.equal(typeof sent.call.rule_reason, "string");

  // ask: the dialog shows, with the judge's reason; the user's answer is logged manual
  reply = () => ({ decision: "ask", reason: "not requested" });
  assert.equal(await bash("rm other.txt"), undefined);
  assert.equal(dialogs, 1);
  assert.match(dialogText, /judge \(\d+ ms\): not requested/);
  assert.deepEqual([lastRec().answer, lastRec().auto, lastRec().judge.decision], ["allow", false, "ask"]);

  // a failed request is ask
  reply = () => new Error("ECONNREFUSED");
  assert.equal(await bash("rm third.txt"), undefined);
  assert.equal(dialogs, 1);
  assert.equal(lastRec().judge.reason, "judge failed: ECONNREFUSED");

  // no polaris provider (personal Macs), or no key: no judge, no request, the dialog as before
  const before = requests.length;
  registry = false;
  assert.equal(await bash("rm fourth.txt"), undefined);
  assert.equal(dialogs, 1);
  assert.equal(lastRec().judge, undefined);
  registry = true; authOk = false;
  assert.equal(await bash("rm fifth.txt"), undefined);
  assert.equal(dialogs, 1);
  authOk = true;
  assert.equal(requests.length, before, "no judge request without a provider or key");

  // never consulted for a silent deny, or while frozen after the user's no
  reply = () => ({ decision: "allow", reason: "x" });
  assert.equal((await bash("git rebase main")).block, true);
  assert.equal(requests.length, before, "a silent deny never reaches the judge");
  reply = () => ({ decision: "ask", reason: "unsure" });
  answerYes = false;
  assert.equal((await bash("rm sixth.txt")).block, true);
  const sessFrozen = `sess-judge${n}`;
  reply = () => ({ decision: "allow", reason: "x" });
  const asked = requests.length;
  const frozenRes = await handler({ toolName: "bash", toolCallId: "tj", input: { command: "rm seventh.txt" } },
    { ...judgeCtx(), sessionManager: { getSessionId: () => sessFrozen, getBranch: () => [] } });
  assert.equal(frozenRes.block, true);
  assert.equal(requests.length, asked, "a frozen session never reaches the judge");
  answerYes = true;

  // a stop or a no that arrives while the judge thinks beats its allow
  for (const [say, reasonRe] of [["stop", /user said stop/], ["no", /said no/]]) {
    n++; dialogs = 0;
    const sessRace = `sess-judge${n}`;
    let release;
    reply = () => new Promise((r) => { release = () => r({ decision: "allow", reason: "x" }); });
    const sentBefore = requests.length;
    const pending = handler({ toolName: "bash", toolCallId: "tj", input: { command: "rm race.txt" } }, judgeCtx());
    while (requests.length === sentBefore) await new Promise((r) => setImmediate(r));
    // the judge request is in flight; now the user acts
    if (say === "stop") await inputHandler({ text: "stop", source: "interactive" }, judgeCtx());
    else {
      reply = () => ({ decision: "ask", reason: "unsure" });
      answerYes = false;
      await handler({ toolName: "bash", toolCallId: "tj", input: { command: "rm other-race.txt" } }, judgeCtx());
      answerYes = true;
    }
    release();
    const raced = await pending;
    assert.equal(raced?.block, true, `${say} during the judge`);
    assert.match(raced.reason, reasonRe);
    const rec = guardLog().filter((e) => e.session_id === sessRace && e.args?.command === "rm race.txt").at(-1);
    assert.deepEqual([rec.answer, rec.auto, rec.judge.decision], ["deny", true, "ask"]);
    assert.match(rec.judge.reason, /user acted while it decided/);
  }
  // a correction, or a no and then a message, while the judge decides: its allow is stale, so the dialog shows
  for (const act of ["correct", "no-then-message"]) {
    n++; dialogs = 0;
    let release;
    reply = () => new Promise((r) => { release = () => r({ decision: "allow", reason: "x" }); });
    const sentBefore = requests.length;
    const pending = handler({ toolName: "bash", toolCallId: "tj", input: { command: "rm late.txt" } }, judgeCtx());
    while (requests.length === sentBefore) await new Promise((r) => setImmediate(r));
    if (act === "no-then-message") {
      reply = () => ({ decision: "ask", reason: "unsure" });
      answerYes = false;
      await handler({ toolName: "bash", toolCallId: "tj", input: { command: "rm other-late.txt" } }, judgeCtx());
      answerYes = true;
    }
    await inputHandler({ text: "wait, only notes.txt", source: "interactive" }, judgeCtx());
    const shown = dialogs;
    release();
    assert.equal(await pending, undefined, act);
    assert.equal(dialogs, shown + 1, `${act}: the dialog shows`);
    const rec = guardLog().filter((e) => e.session_id === `sess-judge${n}` && e.args?.command === "rm late.txt").at(-1);
    assert.deepEqual([rec.answer, rec.auto, rec.judge.decision], ["allow", false, "ask"]);
  }

  // the judge hears pi-guard's own count of calls this turn, which includes a running script's calls
  n++; dialogs = 0;
  reply = () => ({ decision: "allow", reason: "x" });
  for (let i = 0; i < 3; i++) await handler({ toolName: "read", toolCallId: `r${i}`, input: { path: "a" } }, judgeCtx());
  await handler({ toolName: "bash", toolCallId: "tj", input: { command: "rm counted.txt" } }, judgeCtx());
  // the transcript shows none of them (the call's own message is left out); the guard counted the
  // three reads plus the fixture's earlier call it saw when the session first appeared
  assert.equal(JSON.parse(requests.at(-1).body.messages[0].content).prior_calls.total, 4);

  // MCP prompts: allow skips the dialog and the adapter's approval for the same call
  policyTable.test_judge_tool = { rule: "test-judge", action: "prompt", reason: "test judge tool" };
  n++; dialogs = 0;
  assert.equal(await handler({ toolName: "mcp", toolCallId: "tj", input: { tool: "test_judge_tool", args: { summary: "A" } } }, judgeCtx()), undefined);
  assert.equal(dialogs, 0);
  const mrec = lastRec();
  assert.deepEqual([mrec.rules, mrec.answer, mrec.auto, mrec.judge.decision], [["test-judge"], "allow", true, "allow"]);
  assert.deepEqual(JSON.parse(requests.at(-1).body.messages[0].content).call.args, { summary: "A" });
  reply = () => ({ decision: "ask", reason: "a second batch" });
  n++; dialogs = 0;
  assert.equal(await handler({ toolName: "mcp", toolCallId: "tj", input: { tool: "test_judge_tool", args: { summary: "B" } } }, judgeCtx()), undefined);
  assert.equal(dialogs, 1);
  assert.match(dialogText, /judge \(\d+ ms\): a second batch/);
  assert.deepEqual([lastRec().auto, lastRec().judge.decision], [false, "ask"]);
  // a script's calls reach only the approval event: each one the judge sees counts the calls before it
  n++; dialogs = 0;
  reply = () => ({ decision: "allow", reason: "x" });
  await handler({ toolName: "codemode", toolCallId: "script-1", input: { code: "..." } }, judgeCtx());
  const fromScript = async (summary) => {
    let claimed = null;
    approvalHandler({ serverName: "x", prefixedToolName: "test_judge_tool", args: { summary }, origin: "script", claim: (h) => { claimed = h; return true; } });
    return claimed();
  };
  for (const [i, summary] of ["S1", "S2", "S3"].entries()) {
    assert.equal(await fromScript(summary), "allow_once");
    const p = JSON.parse(requests.at(-1).body.messages[0].content);
    assert.equal(p.call.args.summary, summary);
    assert.ok(p.prior_calls.total >= i + 1, `${summary}: total ${p.prior_calls.total}`);
    assert.deepEqual(p.prior_calls.last.filter((c) => c.startsWith("test_judge_tool")),
      ["S1", "S2"].slice(0, i).map((x) => `test_judge_tool {"summary":"${x}"}`));
  }
  // a call the script makes in between (here a bash command) does not start the count again, and
  // is judged with the script's batch so far
  const sessScript = `sess-judge${n}`;
  await handler({ toolName: "bash", toolCallId: "nested-1", parentToolCallId: "script-1", input: { command: "rm between.txt" } }, judgeCtx());
  const nestedSent = JSON.parse(requests.at(-1).body.messages[0].content);
  assert.equal(nestedSent.call.args.command, "rm between.txt");
  assert.equal(nestedSent.prior_calls.last.filter((c) => c.startsWith("test_judge_tool")).length, 3);
  assert.equal(await fromScript("S3b"), "allow_once");
  assert.equal(JSON.parse(requests.at(-1).body.messages[0].content).prior_calls.last.filter((c) => c.startsWith("test_judge_tool")).length, 3);
  assert.equal(sessScript, `sess-judge${n}`);
  // a parallel top-level call in between does not split the batch either
  await handler({ toolName: "read", toolCallId: "parallel-1", input: { path: "x" } }, judgeCtx());
  assert.equal(await fromScript("S3c"), "allow_once");
  assert.equal(JSON.parse(requests.at(-1).body.messages[0].content).prior_calls.last.filter((c) => c.startsWith("test_judge_tool")).length, 4);
  // a stop between the adapter's request and its decision: denied, and the judge is never asked
  {
    let claimed = null;
    approvalHandler({ serverName: "x", prefixedToolName: "test_judge_tool", args: { summary: "late" }, origin: "script", claim: (h) => { claimed = h; return true; } });
    const sent = requests.length;
    await inputHandler({ text: "stop", source: "interactive" }, judgeCtx());
    assert.equal(await claimed(), "deny");
    assert.equal(requests.length, sent, "no judge request after a stop");
  }
  // a new user message starts the count again
  n++;
  await inputHandler({ text: "now three more", source: "interactive" }, judgeCtx());
  await handler({ toolName: "codemode", toolCallId: "script-2", input: { code: "..." } }, judgeCtx());
  await fromScript("S4");
  assert.deepEqual(JSON.parse(requests.at(-1).body.messages[0].content).prior_calls.last.filter((c) => c.startsWith("test_judge_tool")), []);
  assert.equal(dialogs, 0);

  // a message pi has queued but not yet put in the transcript still reaches the judge as the newest
  n++; dialogs = 0;
  reply = () => ({ decision: "ask", reason: "x" });
  await inputHandler({ text: "don't delete anything else", source: "interactive" }, judgeCtx());
  await handler({ toolName: "bash", toolCallId: "tj", input: { command: "rm queued.txt" } }, judgeCtx());
  assert.deepEqual(JSON.parse(requests.at(-1).body.messages[0].content).user_messages, ["yes, delete notes.txt", "don't delete anything else"]);
  // once it is in the transcript, it is not added twice
  const delivered = () => ({ ...judgeCtx(), sessionManager: { getSessionId: () => `sess-judge${n}`, getBranch: () => [
    ...judgeCtx().sessionManager.getBranch(),
    { type: "message", timestamp: new Date().toISOString(), message: { role: "user", content: "don't delete anything else" } },
  ] } });
  await handler({ toolName: "bash", toolCallId: "tj", input: { command: "rm queued2.txt" } }, delivered());
  assert.deepEqual(JSON.parse(requests.at(-1).body.messages[0].content).user_messages, ["yes, delete notes.txt", "don't delete anything else"]);
  // two queued messages, only the first delivered: the second still reaches the judge
  n++;
  const sessQ = `sess-judge${n}`;
  const withUsers = (...texts) => ({ ...judgeCtx(), sessionManager: { getSessionId: () => sessQ, getBranch: () => [
    { type: "message", timestamp: "2026-01-01T00:00:00.000Z", message: { role: "user", content: "now look at the logs" } },
    ...texts.map((t, i) => ({ type: "message", id: `u${i}`, timestamp: new Date(Date.now() + 1000).toISOString(), message: { role: "user", content: t } })),
  ] } });
  await inputHandler({ text: "first change", source: "interactive" }, withUsers());
  await inputHandler({ text: "second change", source: "interactive" }, withUsers());
  await handler({ toolName: "bash", toolCallId: "tq", input: { command: "rm q1.txt" } }, withUsers("first change"));
  assert.deepEqual(JSON.parse(requests.at(-1).body.messages[0].content).user_messages, ["first change", "second change"]);
  // a queued message withdrawn before delivery: once a later one arrives, the withdrawn one is gone
  n++;
  const sessW = `sess-judge${n}`;
  const withW = (...texts) => ({ ...judgeCtx(), sessionManager: { getSessionId: () => sessW, getBranch: () => [
    { type: "message", timestamp: "2026-01-01T00:00:00.000Z", message: { role: "user", content: "now look at the logs" } },
    ...texts.map((t, i) => ({ type: "message", id: `w${i}`, timestamp: new Date(Date.now() + 1000).toISOString(), message: { role: "user", content: t } })),
  ] } });
  await inputHandler({ text: "yes, go ahead", source: "interactive" }, withW());
  await inputHandler({ text: "just read the logs", source: "interactive" }, withW());
  await handler({ toolName: "bash", toolCallId: "tw", input: { command: "rm w1.txt" } }, withW("just read the logs"));
  assert.deepEqual(JSON.parse(requests.at(-1).body.messages[0].content).user_messages, ["now look at the logs", "just read the logs"]);
  // a short queued message is not mistaken for one already sent because an older message contains it
  n++;
  const sessShort = `sess-judge${n}`;
  const older = { ...judgeCtx(), sessionManager: { getSessionId: () => sessShort, getBranch: () => [
    { type: "message", timestamp: "2026-01-01T00:00:00.000Z", message: { role: "user", content: "now look at the logs" } },
  ] } };
  await inputHandler({ text: "no", source: "interactive" }, older);
  await handler({ toolName: "bash", toolCallId: "ts", input: { command: "rm s1.txt" } }, older);
  assert.deepEqual(JSON.parse(requests.at(-1).body.messages[0].content).user_messages, ["now look at the logs", "no"]);
  delete policyTable.test_judge_tool;

  globalThis.fetch = realFetch;
}
console.log("pi-guard judge: ok");

// a message that opens with stop, halt or shut up is a stop, whatever follows
for (const t of ["stop", "Stop.", "STOP!", "  stop now ", "stop everything", "halt", "shut up", "Shut  up!!",
  "stop the server and restart it", "stop, you're editing the wrong file", "Stop! what are you doing",
  "please stop", "just stop", "ok stop", "no, stop", "STOP STOP STOP", "halt everything",
  // missed by the first version, from real sessions
  "fucking stop, you've already fucked up enough", "just fucking stop editing shit", "I SAID TO FUCKING STOP",
  "just fucking stop guessing and focus on the split", "I said stop", "I told you to stop", "wait, stop", "jfc stop",
  "Whoa whoa stop"]) assert.equal(isStop(t), true, t);
for (const t of ["don't stop", "why did you stop?", "stopwatch", "stopping point reached?", "", "go", "the stop phrase list", "shutdown the vm",
  "that doesn't mean keep going, answer me and then stop when I ask a question",
  "JFC I CANNOT FUCKING STOP COMMITS FROM COMING IN", "I said the stop rule is fine"]) assert.equal(isStop(t), false, t);

// denied clears on the next message; stopped only on resume
assert.equal(nextState("normal", { type: "user-deny" }), "denied");
assert.equal(nextState("denied", { type: "input", text: "ok" }), "normal");
assert.equal(nextState("denied", { type: "input", text: "stop" }), "stopped");
assert.equal(nextState("stopped", { type: "input", text: "continue" }), "stopped");
assert.equal(nextState("stopped", { type: "user-deny" }), "stopped");
assert.equal(nextState("stopped", { type: "resume" }), "normal");
assert.equal(nextState("normal", { type: "input", text: "hi" }), "normal");

// A guard with every hook a session uses, and a ctx whose confirm answers come from a queue.
function session(id, { branch = [], hasUI = true } = {}) {
  const s = { h: {}, cmds: {}, branch, answers: [], picks: [], asked: 0, prompts: [], status: undefined, notes: [], sent: [] };
  guard({
    on: (event, fn) => { s.h[event] = fn; },
    registerCommand: (name, opts) => { s.cmds[name] = opts; },
    sendMessage: (message, opts) => { s.sent.push([message, opts]); },
    appendEntry: (customType, data) => branch.push({ type: "custom", customType, data }),
    events: { on: (event, fn) => { if (event === "pi-mcp-adapter:tool-approval-request") s.approval = fn; } },
  });
  s.ctx = {
    hasUI, cwd: "/repo",
    ui: {
      confirm: async (_t, msg) => { s.asked++; s.prompts.push(msg); return s.answers.shift() ?? true; },
      // picks holds option indexes; empty means the first option (Yes).
      select: async (title, opts) => { s.asked++; s.prompts.push(title); s.options = opts; return opts[s.picks.shift() ?? 0]; },
      setStatus: (_k, text) => { s.status = text; },
      notify: (msg) => { s.notes.push(msg); },
    },
    sessionManager: { getSessionId: () => id, getBranch: () => branch },
  };
  s.bash = (command) => s.h.tool_call({ toolName: "bash", toolCallId: "t", input: { command } }, s.ctx);
  s.tool = (toolName, input) => s.h.tool_call({ toolName, toolCallId: "t", input }, s.ctx);
  s.say = (text) => s.h.input({ text, source: "interactive" }, s.ctx);
  s.start = () => s.h.session_start({ reason: "startup" }, s.ctx);
  s.broker = (prefixedToolName, origin, args = {}) => {
    let handler = null;
    s.approval({ serverName: "x", prefixedToolName, args, origin, claim: (fn) => { handler = fn; return true; } });
    return handler && handler();
  };
  return s;
}

// schema v2 records the prior-call context without replacing the original full user message
{
  const branch = [];
  const s = session("log-context", { branch });
  let stamp = 0;
  const user = (text) => ({
    type: "message", timestamp: new Date(1700000000000 + stamp++).toISOString(),
    message: { role: "user", content: text },
  });
  const longMessage = `${"u".repeat(600)}?`;
  branch.push(user(longMessage));
  await s.bash("ls");
  await s.bash("git status");
  await s.bash("rm first");
  let record = guardLog().filter((e) => e.session_id === "log-context").at(-1);
  assert.equal(record.schema_version, 2);
  assert.equal(record.last_user_message, longMessage);
  assert.equal(record.context.user_message.length, 500);
  assert.equal(record.context.user_message, longMessage.slice(0, 500));
  assert.equal(record.context.unanswered_question, true);
  assert.deepEqual(record.context.turn_tool_calls, [
    { tool: "bash", command_family: "ls" },
    { tool: "bash", command_family: "git status" },
  ]);
  assert.equal(record.context.similar_calls_last_10, 0);

  await s.bash("git status");
  await s.bash("rm second");
  record = guardLog().filter((e) => e.session_id === "log-context").at(-1);
  assert.equal(record.context.turn_tool_calls.length, 4);
  assert.equal(record.context.similar_calls_last_10, 1);

  branch.push({ type: "message", message: { role: "assistant", stopReason: "stop", content: [{ type: "text", text: "Answered." }] } });
  await s.bash("rm third");
  record = guardLog().filter((e) => e.session_id === "log-context").at(-1);
  assert.equal(record.context.unanswered_question, false);

  branch.push(user("continue"));
  await s.say("continue");
  await s.bash("rm fourth");
  record = guardLog().filter((e) => e.session_id === "log-context").at(-1);
  assert.deepEqual(record.context.turn_tool_calls, []);
  assert.equal(record.context.unanswered_question, false);
}

// only the previous ten calls participate in the similarity count
{
  const s = session("log-context-window");
  await s.bash("rm old");
  for (let i = 0; i < 10; i++) await s.bash(`ls ${i}`);
  await s.bash("rm new");
  const record = guardLog().filter((e) => e.session_id === "log-context-window" && e.args.command === "rm new").at(-1);
  assert.equal(record.context.similar_calls_last_10, 0);
  assert.equal(record.context.turn_tool_calls.length, 11);
}

// proxied MCP calls use the target tool as their command family
{
  const s = session("log-context-mcp");
  MCP_POLICY.test_tool = { rule: "test-prompt", action: "prompt", reason: "test tool" };
  await s.tool("mcp", { tool: "test_tool", args: { n: 1 } });
  await s.tool("mcp", { tool: "test_tool", args: { n: 2 } });
  delete MCP_POLICY.test_tool;
  const record = guardLog().filter((e) => e.session_id === "log-context-mcp").at(-1);
  assert.equal(record.context.similar_calls_last_10, 1);
  assert.equal(record.context.turn_tool_calls[0].command_family, "test_tool");
}
// rebuilding on the first call after reload does not count the active or future sibling calls
{
  const branch = [
    { type: "message", timestamp: "2026-01-01T00:00:00.000Z", message: { role: "user", content: "continue" } },
    reply(call("t"), call("future")),
  ];
  branch[1].message.content[0].arguments = { command: "rm current" };
  branch[1].message.content[1].arguments = { command: "git status" };
  const s = session("log-context-reload", { branch });
  await s.bash("rm current");
  const record = guardLog().filter((e) => e.session_id === "log-context-reload").at(-1);
  assert.deepEqual(record.context.turn_tool_calls, []);
  assert.equal(record.context.similar_calls_last_10, 0);
}
console.log("pi-guard schema v2 log context: ok");

// 3a: a no freezes prompts until the next message; plain commands still run
{
  const s = session("st-deny");
  await s.start();
  s.answers.push(false);
  assert.equal((await s.bash("rm notes.txt")).block, true);
  assert.equal(s.asked, 1);
  assert.match(s.status, /frozen/i);
  const again = await s.bash("rm -f notes.txt");
  assert.equal(again.block, true);
  assert.match(again.reason, /said no/);
  assert.equal(s.asked, 1, "no second dialog while frozen");
  assert.equal(await s.bash("ls"), undefined);
  MCP_POLICY.test_tool = { rule: "test-prompt", action: "prompt", reason: "test tool" };
  assert.equal((await s.tool("mcp", { tool: "test_tool", args: { a: 1 } })).block, true);
  assert.equal(s.asked, 1, "MCP prompt is frozen too");
  delete MCP_POLICY.test_tool;
  await s.say("fine, try again");
  assert.equal(s.status, undefined);
  assert.equal(await s.bash("rm notes.txt"), undefined);
  assert.equal(s.asked, 2);
  const recs = guardLog().filter((e) => e.session_id === "st-deny");
  assert.deepEqual(recs.map((e) => [e.answer, e.auto]), [["deny", false], ["deny", true], ["deny", true], ["allow", false]],
    "the user's no is manual; the frozen denials after it are automatic");
}
// automatic denials and headless denials do not freeze
{
  const s = session("st-auto");
  assert.equal((await s.bash("git commit --amend")).block, true);
  assert.equal(await s.bash("rm x"), undefined);
  assert.equal(s.asked, 1);
  const headless = session("st-headless", { hasUI: false });
  assert.equal((await headless.bash("rm x")).block, true);
  headless.ctx.hasUI = true;
  assert.equal(await headless.bash("rm x"), undefined);
  assert.equal(headless.asked, 1);
}
console.log("pi-guard freeze after denial: ok");

// 3b: stop blocks every tool until /guard resume, and survives a reload
{
  const branch = [];
  const s = session("st-stop", { branch });
  await s.start();
  await s.say("Stop.");
  assert.match(s.status, /stop/i);
  for (const [toolName, input] of [["bash", { command: "ls" }], ["read", { path: "x" }], ["mcp", { tool: "engram_mem_save", args: {} }], ["engram_mem_save", {}]]) {
    const r = await s.tool(toolName, input);
    assert.equal(r?.block, true, toolName);
    assert.match(r.reason, /said stop/, toolName);
  }
  assert.equal(await s.broker("anything_tool", "script"), "deny");
  await s.say("continue");
  assert.equal((await s.bash("ls")).block, true, "only /guard resume clears a stop");
  assert.equal(s.asked, 0);
  assert.deepEqual(branch.filter((e) => e.customType === "pi-guard-state").map((e) => e.data.state), ["stopped"]);

  const reloaded = session("st-stop", { branch });
  await reloaded.start();
  assert.equal((await reloaded.bash("ls")).block, true, "stopped after reload");
  await reloaded.cmds.guard.handler("status", reloaded.ctx);
  assert.match(reloaded.notes.at(-1), /stopped/);
  await reloaded.cmds.guard.handler("resume", reloaded.ctx);
  assert.equal(await reloaded.bash("ls"), undefined);
  // resume after a stop starts the next turn once; a resume with nothing to clear sends nothing
  assert.equal(reloaded.sent.length, 1);
  assert.match(reloaded.sent[0][0].content, /guard resume/);
  assert.deepEqual(reloaded.sent[0][1], { triggerTurn: true, deliverAs: "followUp" });
  await reloaded.cmds.guard.handler("resume", reloaded.ctx);
  assert.equal(reloaded.sent.length, 1);
  assert.equal(reloaded.status, undefined);
  assert.equal(branch.filter((e) => e.customType === "pi-guard-state").at(-1).data.state, "normal");

  const other = session("st-notstop");
  await other.say("why did you stop?");
  assert.equal(await other.bash("ls"), undefined);
  const lead = session("st-leadstop");
  await lead.say("stop, you're editing the wrong file");
  assert.equal((await lead.bash("ls")).block, true);
}
console.log("pi-guard stop: ok");

// 3c: an MCP yes covers that exact call (key order aside), not the next call of the same tool
{
  const s = session("st-receipt");
  MCP_POLICY.test_tool = { rule: "test-prompt", action: "prompt", reason: "test tool" };
  assert.equal(await s.tool("mcp", { tool: "test_tool", args: { a: 1, b: 2 } }), undefined);
  assert.equal(await s.broker("test_tool", "proxy", { b: 2, a: 1 }), "allow_once");
  assert.equal(s.asked, 1);
  assert.equal(await s.tool("mcp", { tool: "test_tool", args: { a: 1 } }), undefined);
  assert.equal(s.asked, 2);
  assert.equal(await s.broker("test_tool", "direct", { a: 2 }), "allow_once");
  assert.equal(s.asked, 3, "different arguments ask again");
  delete MCP_POLICY.test_tool;
}
// the loop prompt shows the repeated commands, and any message starts a new window
{
  const s = session("st-loop");
  for (let i = 1; i <= 10; i++) assert.equal(await s.bash(`npm test -- t${i}`), undefined);
  await s.bash("npm test -- t11");
  assert.equal(s.asked, 1);
  assert.match(s.prompts[0], /npm test -- t2/);
  assert.match(s.prompts[0], /npm test -- t10/);
  const t = session("st-loop2");
  for (let i = 1; i <= 10; i++) await t.bash("npm test");
  await t.say("keep looking");
  await t.bash("npm test");
  assert.equal(t.asked, 0);
}
// read-only runs never trip the loop rule; a write, a redirect or a Secret read still does
{
  const s = session("st-loop-ro");
  const reads = ["grep -rn foo src | head -3", "git log --oneline -5 2>/dev/null", "rg -n x . 2>&1 | wc -l",
    "cd /tmp && sed -n 1,20p a.tf", "kubectl get pods -n x", "gh pr view 12 --json state", "gcloud logging read 'x' --limit 5"];
  for (let i = 0; i < 25; i++) assert.equal(await s.bash(reads[i % reads.length]), undefined);
  for (let i = 0; i < 25; i++) await s.bash(`grep -rn x${i} src`);
  assert.equal(s.asked, 0, "25 greps in a row");
  for (const c of ["grep x a > out.txt", "sed -i s/a/b/ f", "kubectl get secret tok -o json", "find . -delete",
    "gh pr create", "grep $(cat f) a", "echo hi | tee f", "gcloud logging write x y", "awk 1 f"])
    assert.equal(readOnly(c), false, c);
  for (const c of reads) assert.equal(readOnly(c), true, c);
  const w = session("st-loop-secret");
  for (let i = 1; i <= 11; i++) await w.bash("kubectl get secret tok -o json");
  assert.equal(w.asked, 1, "the 11th Secret read asks");
}
// every record carries a fingerprint of the command and directory
{
  const s = session("st-fp");
  await s.bash("rm  a.txt");
  await s.bash("rm a.txt");
  const recs = guardLog().filter((e) => e.session_id === "st-fp");
  assert.equal(recs.length, 2);
  assert.match(recs[0].fingerprint, /^[0-9a-f]{16}$/);
  assert.equal(recs[0].fingerprint, recs[1].fingerprint, "whitespace does not change it");
}
console.log("pi-guard receipts, loop prompt, fingerprint: ok");

// 3d, 3e: logged-only rules never prompt or block, and are logged with shadow: true
const shadowOf = (command) => shadowRules(command).map(([n]) => n);
for (const [command, want] of [
  // narration: commentary for the user inside a command, as echo text of 3+ words or a # comment
  ['echo "starting the build" && make build', ["narration"]],
  ['echo "Now I will check the logs"', ["narration"]],
  ["cd x && # the kubeconfig refreshes itself on every run\nterraform fmt", ["narration"]],
  ["cd x && # null_resource kubeconfig refreshes\nterraform fmt", []],
  ['echo "gh pr create" && ls', ["separator"]],
  ["ls # list the files here", ["narration"]],
  // separators: short labels between the outputs of chained commands
  ["printf 'done\\n'; git status", ["separator"]],
  ["git status; echo ---; git log", ["separator"]],
  ["echo; git log", ["separator"]],
  ["git log; echo ====v1====; git log", ["separator"]],
  // neither
  ['echo "now building"', []],
  ['git log --grep "#123 fixed here now"', []],
  ["python3 - <<'EOF'\n# a comment in the script itself\nprint(1)\nEOF", []],
  ["echo hi | grep h", []],
  ['echo "$X" && ls', []],
  ["echo x > file && ls", []],
  ["echo hi", []],
  ["cd /repo && echo hi", []],
  ["tmux kill-session -t work", ["live-tmux"]],
  ["tmux send-keys -t other:1 'ls' Enter", ["live-tmux"]],
  ["tmux list-sessions", []],
  ["wb close FRAAS-1", ["live-wb"]],
  ["wb list", []],
  ["kubectl -n ns apply -f x.yaml", ["live-kubectl"]],
  ["kubectl rollout restart deploy/x", ["live-kubectl"]],
  ["kubectl config use-context prod", ["live-kubectl"]],
  ["kubectl get pods -l app=x", []],
  ["gcloud compute instances create x", ["live-gcloud"]],
  ["gcloud projects add-iam-policy-binding p", []],
  ["gcloud config set project p", ["live-gcloud"]],
  ["gcloud config list", []],
  ["terraform plan", ["live-tf-plan"]],
  ["terragrunt run-all apply", ["live-tf-apply"]],
  ["tofu apply -auto-approve", ["live-tf-apply"]],
  ["terraform fmt", []],
  ["pkill node", ["live-kill"]],
  ["kill -9 123", ["live-kill"]],
  ["git worktree remove ../x", []], // already asks through the git-worktree-remove rule
  ["git worktree list", []],
]) assert.deepEqual(shadowOf(command), want, command);
// After the history counts: narration is denied outright, the low-volume live targets and
// terraform apply ask, and terraform plan and separators stay logged only.
{
  const s = session("st-shadow");
  const talk = await s.bash('echo "now building the thing" && make build');
  assert.equal(talk?.block, true);
  assert.match(talk.reason, /commentary/);
  assert.equal((await s.bash("ls # list every file here")).block, true, "a # comment is narration too");
  assert.equal(s.asked, 0, "narration is denied without a dialog");
  for (const cmd of ["tmux kill-session -t work", "wb close FRAAS-1", "kubectl apply -f x.yaml", "gcloud config set project p",
    "pkill node", "git worktree remove ../x", "terraform apply"]) {
    const before = s.asked;
    assert.equal(await s.bash(cmd), undefined, cmd);
    assert.equal(s.asked, before + 1, `${cmd} asks`);
  }
  const asked = s.asked;
  assert.equal(await s.bash("terraform plan"), undefined);
  assert.equal(await s.bash("git log; echo ---; git status"), undefined);
  assert.equal(s.asked, asked, "plan and separators do not ask");
  const recs = guardLog().filter((e) => e.session_id === "st-shadow");
  assert.deepEqual(recs.map((e) => [e.rules, e.shadow ?? false, e.answer, e.auto]), [
    [["narration"], false, "deny", true],
    [["narration"], false, "deny", true],
    [["live-tmux"], false, "allow", false],
    [["live-wb"], false, "allow", false],
    [["live-kubectl"], false, "allow", false],
    [["live-gcloud"], false, "allow", false],
    [["live-kill"], false, "allow", false],
    [["git-worktree-remove"], false, "allow", false],
    [["live-tf-apply"], false, "allow", false],
    [["live-tf-plan"], true, "allow", true],
    [["separator"], true, "allow", true],
  ]);
  // a no to a live-target prompt freezes like any other
  const t = session("st-live-no");
  t.answers.push(false);
  assert.equal((await t.bash("kubectl scale deploy/x --replicas=0")).block, true);
  assert.equal((await t.bash("kubectl rollout restart deploy/x")).block, true);
  assert.equal(t.asked, 1);
}
console.log("pi-guard live targets and narration: ok");

// 3f: a yes can cover the rest of the session for review replies on one PR, or for resolving threads
const RESOLVE = "gh api graphql -f query='mutation($id:ID!){resolveReviewThread(input:{threadId:$id}){thread{isResolved}}}' -F id=PRRT_x";
const REPLY = (pr, id) => `gh api repos/o/r/pulls/${pr}/comments/${id}/replies -f body='Fixed in abc.'`;
for (const [command, want] of [
  [REPLY(618, 1), "reply:o/r#618"],
  [`/etc/profiles/per-user/me/bin/${REPLY(618, 2)}`, "reply:o/r#618"],
  ["gh api -X POST repos/o/r/pulls/9/comments/3/replies -f body=x", "reply:o/r#9"],
  [RESOLVE, "resolve-thread"],
  [RESOLVE.replace("-F id", "-f id"), "resolve-thread"],
  // not grantable: other endpoints, methods, mutations, nesting, chaining
  ["gh api -X PATCH repos/o/r/pulls/comments/3 -f body=x", null],
  ["gh api repos/o/r/issues/618/comments -f body=x", null],
  ["gh api repos/o/r/pulls/618/merge -X PUT", null],
  ["gh api graphql -f query='mutation{mergePullRequest(input:{pullRequestId:\"x\"}){clientMutationId}}'", null],
  ["gh api graphql -f query='mutation{resolveReviewThread(input:{threadId:\"a\"}){thread{isResolved}} deleteIssue(input:{issueId:\"b\"}){clientMutationId}}'", null],
  ["gh api graphql --input q.json", null],
  [`gh api repos/o/r/pulls/618/comments/1/replies -f body="$(cat x)"`, null],
  // backticks run inside double quotes, but are literal markdown inside single quotes
  ["gh api repos/o/r/pulls/618/comments/1/replies -f body=\"see `x`\"", null],
  ["gh api repos/o/r/pulls/618/comments/1/replies -f body='see `x` and $(y)'", "reply:o/r#618"],
  ["gh api repos/o/r/pulls/618/comments/1/replies -f body='it'\"'\"'s `x`'", "reply:o/r#618"],
  ["gh api repos/o/r/pulls/618/comments/1/replies -f body='a' -f x=\"`id`\"", null],
  // strict allowlist: attached forms, file reads, headers, hosts, extra fields all keep asking
  [`${RESOLVE} -fquery='mutation{deleteIssue(input:{issueId:"b"}){clientMutationId}}'`, null],
  [`${RESOLVE} --field=query='mutation{deleteIssue(input:{issueId:"b"}){clientMutationId}}'`, null],
  [`${RESOLVE} -f query='mutation{deleteIssue(input:{issueId:"b"}){clientMutationId}}'`, null],
  ["gh api repos/o/r/pulls/618/comments/1/replies -F body=@/Users/me/.ssh/id_ed25519", null],
  ["gh api repos/o/r/pulls/618/comments/1/replies --field body=@secret.txt", null],
  ["gh api repos/o/r/pulls/618/comments/1/replies -f body=@literal-at-is-fine", "reply:o/r#618"],
  ["gh api repos/o/r/pulls/618/comments/1/replies -fbody=x", null],
  ["gh api repos/o/r/pulls/618/comments/1/replies -f body=x -f in_reply_to=2", null],
  ["gh api repos/o/r/pulls/618/comments/1/replies -f body=x -H 'X-HTTP-Method-Override: DELETE'", null],
  ["gh api --hostname evil.example repos/o/r/pulls/618/comments/1/replies -f body=x", null],
  ["gh api repos/o/r/pulls/618/comments/1/replies --input body.json", null],
  ["gh api repos/o/r/pulls/618/comments/1/replies -f body=x --jq .id --silent", "reply:o/r#618"],
  ["gh api repos/o/r/pulls/618/comments/1/replies repos/o/r/issues/1/comments -f body=x", null],
  [`ls && ${REPLY(618, 1)}`, null],
  ["gh pr merge 618", null],
]) assert.equal(ghGrant(command)?.key ?? null, want, command);
{
  const s = session("st-grant");
  // a plain yes covers only that call
  assert.equal(await s.bash(REPLY(618, 1)), undefined);
  assert.equal(await s.bash(REPLY(618, 2)), undefined);
  assert.equal(s.asked, 2);
  assert.match(s.options[1], /rest of this session/);
  assert.match(s.options[1], /o\/r#618/);
  // "yes for the session" covers more replies on that PR, loop included
  s.picks.push(1);
  assert.equal(await s.bash(REPLY(618, 3)), undefined);
  for (let i = 4; i < 10; i++) assert.equal(await s.bash(REPLY(618, i)), undefined);
  assert.equal(s.asked, 3, "later replies on #618 do not ask");
  // but not another PR, a resolve, or a merge
  assert.equal(await s.bash(REPLY(619, 1)), undefined);
  assert.equal(s.asked, 4, "another PR asks");
  s.picks.push(1);
  assert.equal(await s.bash(RESOLVE), undefined);
  assert.equal(await s.bash(RESOLVE.replace("PRRT_x", "PRRT_y")), undefined);
  assert.equal(s.asked, 5, "resolves granted once");
  assert.equal(await s.bash("gh pr merge 618"), undefined);
  assert.equal(s.asked, 6, "merge still asks via confirm");
  // the grant is per session
  const other = session("st-grant-other");
  assert.equal(await other.bash(REPLY(618, 1)), undefined);
  assert.equal(other.asked, 1);
  // a no through select freezes like any other
  s.picks.push(2);
  assert.equal((await s.bash(REPLY(620, 1))).block, true);
  assert.equal((await s.bash(REPLY(618, 99))).block, true, "frozen beats a grant");
  assert.equal(s.asked, 7);
  await s.say("ok go on");
  assert.equal(await s.bash(REPLY(618, 100)), undefined);
  assert.equal(s.asked, 7);
  const recs = guardLog().filter((e) => e.session_id === "st-grant");
  const auto = recs.filter((e) => e.grant && e.auto && e.answer === "allow");
  assert.equal(auto.length, 8, "granted calls are logged auto with their grant");
  assert.ok(recs.some((e) => e.grant === "reply:o/r#618" && !e.auto), "the yes that made the grant is logged manual");
}
console.log("pi-guard session grants: ok");

// ---- Factory profile: a headless wb factory run may commit on its branch and delete inside its worktree ----
const { factoryProfile, factoryFilter, FACTORY_LOOP_LIMIT } = await import(pathToFileURL(resolve(process.argv[2])).href);
assert.equal(FACTORY_LOOP_LIMIT, 10);
assert.equal(factoryProfile({}), null);
assert.equal(factoryProfile({ WB_FACTORY: "1" }), null);
assert.equal(factoryProfile({ WB_FACTORY: "1", WB_BRANCH: "ABC-1" }), null);
assert.equal(factoryProfile({ WB_FACTORY: "1", WB_WORKTREE: "/w" }), null);
assert.equal(factoryProfile({ WB_FACTORY: "0", WB_WORKTREE: "/w", WB_BRANCH: "ABC-1" }), null);
assert.equal(factoryProfile({ WB_FACTORY: "1", WB_WORKTREE: "rel/w", WB_BRANCH: "ABC-1" }), null);
assert.equal(factoryProfile({ WB_FACTORY: "1", WB_WORKTREE: "/", WB_BRANCH: "ABC-1" }), null);
assert.deepEqual(factoryProfile({ WB_FACTORY: "1", WB_WORKTREE: "/w", WB_BRANCH: "ABC-1" }), { worktree: "/w", branch: "ABC-1" });
{
  const wt = fsm.realpathSync(fsm.mkdtempSync(join(osm.tmpdir(), "wt-")));
  const outside = fsm.realpathSync(fsm.mkdtempSync(join(osm.tmpdir(), "other-")));
  for (const d of ["sub", "a", "build"]) fsm.mkdirSync(join(wt, d));
  // A real repo on branch ABC-1 when git is on PATH; the nix check sandbox has none.
  const { execFileSync } = await import("node:child_process");
  const gitEnv = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1" };
  let haveGit = true;
  try { execFileSync("git", ["--version"], { stdio: "ignore" }); } catch { haveGit = false; }
  if (haveGit) {
    execFileSync("git", ["init", "-q", "-b", "ABC-1", wt], { env: gitEnv });
    execFileSync("git", ["-C", wt, "-c", "user.name=t", "-c", "user.email=t@example.com", "commit", "-q", "--allow-empty", "-m", "init"], { env: gitEnv });
  } else {
    fsm.mkdirSync(join(wt, ".git"));
    console.log("pi-guard factory profile: git not on PATH, skipping the handler-level commit grant");
  }
  fsm.writeFileSync(join(wt, "a", "b.txt"), "x");
  fsm.symlinkSync("/", join(wt, "out"));
  fsm.symlinkSync(join(wt, ".git"), join(wt, "g"));
  fsm.symlinkSync(outside, join(wt, "build", "l"));
  fsm.symlinkSync(join(wt, ".git"), join(wt, "build", "g"));
  const profile = { worktree: wt, branch: "ABC-1" };
  const stagesOf = (cmd) => cmd.split(/ && | ; /).map((s) => s.split(" "));
  const left = (cmd) => factoryFilter(profile, stagesOf(cmd).flatMap(check), stagesOf(cmd), wt);
  // The worktree is in a temp dir, where check already lets an absolute path through, so rm cases
  // start from an explicit rm hit.
  const rmLeft = (cmd, { cwd = wt, p = profile } = {}) => factoryFilter(p, [["rm", "rm"]], stagesOf(cmd), cwd);

  // commits need no grant; amend, hook and signing bypasses and history changes still stand
  assert.deepEqual(left("git commit -m x"), []);
  assert.deepEqual(left("git commit --amend -m x"), ["git-amend"]);
  assert.deepEqual(left("git commit -n -m x"), ["git-no-verify"]);
  assert.deepEqual(left("git commit --no-gpg-sign -m x"), ["git-no-sign"]);
  assert.deepEqual(left("git push"), ["git-push"]);
  assert.deepEqual(left("git reset --hard"), ["git-history"]);

  // rm: every path strictly inside the worktree and outside its .git
  assert.deepEqual(rmLeft("rm -rf build"), []);
  assert.deepEqual(rmLeft("rm -rf ./build"), []);
  assert.deepEqual(rmLeft("rm -rf build/"), []);
  assert.deepEqual(rmLeft("rm -rf build/*"), []);
  assert.deepEqual(rmLeft(`rm ${wt}/a/b.txt`), []);
  assert.deepEqual(rmLeft(`rm ${wt}/a/b.txt`, { cwd: outside }), []);
  assert.deepEqual(rmLeft("rm -f a/b.txt && rmdir sub"), []);
  assert.deepEqual(rmLeft("rm -rf *", { cwd: join(wt, "sub") }), []);
  assert.deepEqual(rmLeft("rm -rf build", { p: null }), ["rm"]);
  assert.deepEqual(rmLeft("rm -rf ../other"), ["rm"]);
  assert.deepEqual(rmLeft("rm -rf sub/../a"), ["rm"]);
  assert.deepEqual(rmLeft(`rm -rf ${wt}`), ["rm"]);
  assert.deepEqual(rmLeft(`rm -rf ${wt}/`), ["rm"]);
  assert.deepEqual(rmLeft("rm -rf ."), ["rm"]);
  assert.deepEqual(rmLeft(`rm ${wt}/.git/index`), ["rm"]);
  assert.deepEqual(rmLeft("rm -rf .git"), ["rm"]);
  assert.deepEqual(rmLeft("rm -rf .GIT"), ["rm"], "macOS file names ignore case");
  assert.deepEqual(rmLeft("rm -rf .Git/index"), ["rm"]);
  assert.deepEqual(rmLeft("rm -rf .g‌it"), ["rm"], "non-ASCII names may fold to .git");
  assert.deepEqual(rmLeft("rm -rf /"), ["rm"]);
  assert.deepEqual(rmLeft("rm -rf *"), ["rm"]);
  assert.deepEqual(rmLeft("rm -rf .g*"), ["rm"]);
  assert.deepEqual(rmLeft("rm -rf */x"), ["rm"]);
  assert.deepEqual(rmLeft("rm -rf"), ["rm"]);
  assert.deepEqual(rmLeft(`rm -rf build ${outside}`), ["rm"]);
  assert.deepEqual(rmLeft("rm -rf out/etc"), ["rm"], "a symlink out of the worktree");
  assert.deepEqual(rmLeft("rm -rf out/"), ["rm"], "a trailing / follows the link");
  assert.deepEqual(rmLeft("rm -rf g/index"), ["rm"], "a symlink into .git");
  // a glob only in the last component, with no trailing /: otherwise it can match a symlink and go through it
  assert.deepEqual(rmLeft("rm -rf build/l"), [], "removes the link itself");
  for (const cmd of ["rm -rf build/*/x", "rm -rf build/l*/", "rm -rf build/*/", "rm -rf build/g*/index", "rm -rf build/l*/*"]) {
    assert.deepEqual(rmLeft(cmd), ["rm"], cmd);
  }
  assert.deepEqual(rmLeft("rm -rf missing/x"), ["rm"]);
  assert.deepEqual(rmLeft("rm -rf $HOME"), ["rm"]);
  assert.deepEqual(rmLeft("rm -rf ~/x"), ["rm"]);
  assert.deepEqual(rmLeft("rm -rf {a,/x}"), ["rm"]);
  assert.deepEqual(rmLeft("rm a/b.txt >/etc/hosts"), ["rm"]);
  assert.deepEqual(rmLeft("cd / && rm -rf build"), ["rm"]);
  assert.deepEqual(rmLeft("sudo rm -rf build"), ["rm"]);
  assert.deepEqual(rmLeft("env -C / rm -rf build"), ["rm"]);

  // the handler: profile read once at load, from the environment wb sets on pi
  const withFactory = (id) => {
    Object.assign(process.env, { WB_FACTORY: "1", WB_WORKTREE: wt, WB_BRANCH: "ABC-1" });
    try { const s = session(id, { hasUI: false }); s.ctx.cwd = wt; return s; }
    finally { for (const k of ["WB_FACTORY", "WB_WORKTREE", "WB_BRANCH"]) delete process.env[k]; }
  };
  const f = withFactory("factory");
  assert.equal(await f.bash("rm -rf build"), undefined);
  assert.equal(await f.bash("rm -f a/b.txt"), undefined);
  const recs = guardLog().filter((e) => e.session_id === "factory");
  assert.deepEqual(recs.map((e) => [e.rules, e.answer, e.auto]), [[["factory-rm"], "allow", true], [["factory-rm"], "allow", true]]);
  const noUI = "Denied by pi-guard: this command needs confirmation and no UI is available.";
  for (const [cmd, want] of [
    ["git commit --amend -m x", /never amend/],
    ["git commit -n -m x", /skipping hooks/],
    ["git commit --no-gpg-sign -m x", /commit signing/],
    ["git push", /no UI is available/],
    ["rm -rf ../other", /no UI is available/],
  ]) {
    const res = await f.bash(cmd);
    assert.equal(res?.block, true, cmd);
    assert.match(res.reason, want, cmd);
  }
  // Through the real tokenizer, each in a fresh session so the loop rule stays out: quoted,
  // clustered and nested forms of amend, hook and signing bypasses, and globs through symlinks.
  let n = 0;
  const fresh = () => withFactory(`factory-${n++}`);
  for (const cmd of [
    "git commit --am -m x", "git commit --amen -m x", "git commit --no-g -m x", "git commit --no-gp -m x",
    "git commit -nm'a b'", "git commit -nmwip.",
    "rm -rf build/*/x", "rm -rf build/l*/", "rm -rf build/*/", "rm -rf build/g*/index",
  ]) assert.equal((await fresh().bash(cmd))?.block, true, cmd);
  for (const cmd of ["rm -rf build/*", "rm -rf 'build/l'"]) assert.equal(await fresh().bash(cmd), undefined, cmd);
  // commits run in any shape, a message naming a history command included
  for (const cmd of ["git commit -m 'fix: a b'", "git commit -am wip", 'git commit -m "$HOME" -- a/b.txt', "cd /x && git commit -m x",
    "git commit -m 'Replace the merge and reset paths'", 'git commit -m "$(printf \'Merge pull request, revert x\')"'])
    assert.equal(await fresh().bash(cmd), undefined, cmd);

  // without WB_FACTORY nothing changes
  const plain = session("factory-off", { hasUI: false });
  plain.ctx.cwd = wt;
  assert.equal(await plain.bash("git commit -m x"), undefined);
  assert.deepEqual(await plain.bash("rm -rf build"), { block: true, reason: noUI });

  // loop: with a profile or without, the 11th repeat asks
  const loop = withFactory("factory-loop");
  for (let i = 1; i <= 10; i++) assert.equal(await loop.bash("npm test"), undefined, `repeat ${i}`);
  assert.deepEqual(await loop.bash("npm test"), { block: true, reason: noUI });
  const plainLoop = session("plain-loop", { hasUI: false });
  for (let i = 1; i <= 10; i++) assert.equal(await plainLoop.bash("npm test"), undefined, `repeat ${i}`);
  assert.deepEqual(await plainLoop.bash("npm test"), { block: true, reason: noUI });

  fsm.rmSync(wt, { recursive: true });
  fsm.rmSync(outside, { recursive: true });
}
console.log("pi-guard factory profile: ok");

assert.ok(guardLog().every((e) => e.schema_version === 2), "every logging path writes schema_version");
assert.ok(guardLog().every((e) => e.context && Array.isArray(e.context.turn_tool_calls)), "every logging path writes context");
EOF
