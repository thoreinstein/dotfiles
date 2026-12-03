// @ts-nocheck -- Pi provides this API only when loading extensions.
import { appendFileSync, mkdirSync } from "node:fs";
import { homedir } from "node:os";
import { basename, dirname, join, resolve } from "node:path";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

// Answer-time check of push-state claims ("nothing is unpushed", "3 commits ahead") and "saved to
// Obsidian" claims, shadow mode. A vault claim is fresh only after a successful vault write
// (obsidian_deliver or an obsidian-mcp write tool) in the same run.
//
// The agent has repeatedly reported push state from evidence it gathered before the world changed.
// A claim counts as fresh only when this run (since the user's last message) holds evidence for
// that repo newer than its last mutation: a successful `git status`, an upstream comparison, or a
// successful push. Shadow mode only logs each claim to claims-log.jsonl, fresh or stale; it never
// asks the agent to correct anything. Enforcement comes after the log has been reviewed.
//
// It has its own small command splitter rather than importing pi-guard's parser: home-manager
// links each extension file from its own store path, so a relative import between them breaks.

const LOG = join(homedir(), ".pi", "agent", "claims-log.jsonl");

const PUSH_CLAIM = /\b(un-?pushed|not (?:yet )?pushed|nothing to push|(?:all|everything(?: is)?|already) pushed|ahead of ['"`]?origin|\d+ commits? ahead|up to date with ['"`]?origin)\b/i;

const VAULT_CLAIM = /\b(saved|wrote|written|put|created|added)\b[^.!?\n]{0,60}\b(obsidian|vault)\b/i;
// Tools whose success means a note really was written: obsidian_deliver and the server's write tools.
const VAULT_WRITE = /^obsidian_deliver$|obsidian[-_]?(mcp_)?obsidian_(create_note|append_note|replace_section|replace_in_note|insert_at_heading|update_frontmatter|move_note)$|^obsidian_(create_note|append_note|replace_section|replace_in_note|insert_at_heading|update_frontmatter|move_note)$/;

// A push claim about the remote side ("nothing unpushed", "already pushed", "up to date with origin").
// Every other push claim says the local branch is ahead ("unpushed", "not pushed", "3 commits ahead").
const PUSHED = /\bnothing\b[^.!?]{0,30}\b(unpushed|to push)\b|\bno unpushed\b|\b(all|everything)(?: is)? pushed\b|\balready pushed\b|\bup to date with\b|\b(zero|0|no) commits? ahead\b/i;

// Claims in text: [{ family, sentence, polarity? }], one per sentence that makes one.
export function detectClaims(text) {
  const sentences = String(text ?? "").split(/(?<=[.!?])\s+|\n+/).map((s) => s.trim()).filter(Boolean);
  return sentences.flatMap((sentence) => (PUSH_CLAIM.test(sentence) ? [{ family: "push", sentence, polarity: PUSHED.test(sentence) ? "pushed" : "unpushed" }]
    : VAULT_CLAIM.test(sentence) ? [{ family: "obsidian", sentence }] : []));
}

// True when a finished tool call wrote a vault note; `mcp` proxy calls name the tool in their args.
export function isVaultWrite(toolName, args) {
  return VAULT_WRITE.test(toolName === "mcp" ? String(args?.tool ?? "") : String(toolName ?? ""));
}

const MUTATIONS = new Set(["commit", "fetch", "pull", "rebase", "reset", "merge", "checkout", "switch", "cherry-pick", "revert", "am"]);
const GIT_VALUE_OPTS = new Set(["-c", "--git-dir", "--work-tree", "--namespace"]);
const UPSTREAM = /@\{u(pstream)?\}|origin\//;

function words(segment) {
  return (segment.match(/'[^']*'|"[^"]*"|\S+/g) ?? []).map((w) => w.replace(/^(['"])(.*)\1$/, "$2"));
}

// What each git command in a shell line does to push state: [{ repo, kind }], kind being
// "commit", "mutation", "evidence" or "push". `cd` and `git -C` move the repo.
export function gitActions(command, cwd) {
  const out = [];
  let dir = cwd;
  for (const segment of String(command ?? "").split(/&&|\|\||[;|\n]/)) {
    let t = words(segment);
    while (t.length && (/^\w+=/.test(t[0]) || t[0] === "rtk")) t = t.slice(1);
    if (!t.length) continue;
    if (t[0] === "cd") { if (t[1]) dir = resolve(dir, t[1]); continue; }
    if (basename(t[0]) !== "git") continue;
    let repo = dir, i = 1;
    for (; i < t.length && t[i].startsWith("-"); i++) {
      if (t[i] === "-C") repo = resolve(dir, t[++i] ?? ".");
      else if (GIT_VALUE_OPTS.has(t[i])) i++;
    }
    const sub = t[i], args = t.slice(i + 1);
    let kind = null;
    if (sub === "push") kind = "push";
    else if (sub === "commit") kind = "commit";
    else if (MUTATIONS.has(sub)) kind = "mutation";
    else if (sub === "status"
      || ((sub === "log" || sub === "rev-list") && args.some((a) => a.includes("..") && UPSTREAM.test(a)))
      || (sub === "rev-parse" && args.some((a) => UPSTREAM.test(a)))
      || (sub === "branch" && args.includes("-vv"))) kind = "evidence";
    if (kind) out.push({ repo, kind });
  }
  return out;
}

export function createLedger() {
  return { seq: 0, run: 0, repos: new Map(), vaultRun: -1 };
}

// A new run starts at each user message: evidence from earlier runs no longer counts.
export function newRun(ledger) {
  ledger.run++;
}

// Records one finished bash command. Returns its git actions.
export function observe(ledger, { command, cwd, isError }) {
  const actions = gitActions(command, cwd);
  for (const { repo, kind } of actions) {
    const r = ledger.repos.get(repo) ?? {};
    ledger.seq++;
    if (kind === "commit") {
      r.mutated = ledger.seq;
      if (!isError) r.committed = { seq: ledger.seq, run: ledger.run };
    } else if (kind === "mutation" || (kind === "push" && isError)) r.mutated = ledger.seq;
    else if (!isError) {
      r.evidence = { seq: ledger.seq, run: ledger.run };
      if (kind === "push") r.pushed = ledger.seq;
    }
    ledger.repos.set(repo, r);
  }
  return actions;
}

// polarity "pushed" (a claim about the remote) needs fresh evidence. "unpushed" (local is ahead)
// is also true right after the agent's own successful commit in this run, with no push since.
// A successful push backs only "pushed" claims: right after one, "unpushed" is contradicted.
export function isFresh(ledger, repo, polarity = "pushed") {
  const r = ledger.repos.get(repo);
  const evidence = r?.evidence && r.evidence.run === ledger.run && r.evidence.seq > (r.mutated ?? 0);
  if (polarity === "pushed") return Boolean(evidence);
  if (evidence && r.evidence.seq !== r.pushed) return true;
  return Boolean(r?.committed && r.committed.run === ledger.run && r.committed.seq > (r.pushed ?? 0));
}

function lastAssistantText(messages) {
  const last = [...messages].reverse().find((m) => m.role === "assistant");
  return (last?.content ?? []).filter((c) => c.type === "text").map((c) => c.text).join("\n");
}

export default function (pi: ExtensionAPI) {
  let ledger = createLedger();
  let lastRepo = null;
  let messages = [];
  const commands = new Map();

  pi.on("input", async (event) => {
    if (event.source !== "extension") newRun(ledger);
  });

  // tool_execution_end carries no arguments, so they are kept from the start event.
  pi.on("tool_execution_start", async (event) => {
    if (event.toolName === "bash" || isVaultWrite(event.toolName, event.args)) commands.set(event.toolCallId, event.args ?? {});
  });

  pi.on("tool_execution_end", async (event, ctx) => {
    const args = commands.get(event.toolCallId);
    commands.delete(event.toolCallId);
    if (args === undefined) return;
    if (event.toolName !== "bash") {
      if (!event.isError) ledger.vaultRun = ledger.run;
      return;
    }
    const actions = observe(ledger, { command: String(args.command ?? ""), cwd: ctx.cwd, isError: Boolean(event.isError) });
    if (actions.length) lastRepo = actions.at(-1).repo;
  });

  // Compaction drops the evidence from the agent's view, so it no longer counts.
  pi.on("session_compact", async () => {
    ledger = createLedger();
  });

  pi.on("agent_end", async (event) => {
    messages = event.messages ?? [];
  });

  pi.on("agent_before_settle", async (_event, ctx) => {
    const found = detectClaims(lastAssistantText(messages));
    messages = [];
    if (!found.length) return;
    const repo = lastRepo ?? ctx.cwd;
    try {
      mkdirSync(dirname(LOG), { recursive: true });
      for (const { family, sentence, polarity } of found) {
        const push = family === "push";
        appendFileSync(LOG, JSON.stringify({
          timestamp: new Date().toISOString(),
          session_id: ctx.sessionManager.getSessionId(),
          family, ...(push && { polarity }),
          fresh: push ? isFresh(ledger, repo, polarity) : ledger.vaultRun === ledger.run, sentence, repo: push ? repo : null,
        }) + "\n");
      }
    } catch { /* measurement only */ }
  });
}
