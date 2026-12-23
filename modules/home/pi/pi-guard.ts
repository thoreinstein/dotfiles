// @ts-nocheck -- Pi provides this API only when loading extensions.
import { createHash } from "node:crypto";
import { appendFileSync, existsSync, mkdirSync, realpathSync } from "node:fs";
import { homedir, tmpdir } from "node:os";
import { basename, dirname, join, resolve } from "node:path";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import { judge, judgeContext, messagesModel } from "./judge.ts";

const LOG = join(homedir(), ".pi", "agent", "guard-log.jsonl");
const LOOP_LIMIT = 10;
export const FACTORY_LOOP_LIMIT = 10;

// Git subcommands that need a yes: push, plus those that discard work. Commits run freely: local
// commits are throwaway.
const GIT_ASK = new Set([
  "push", "restore", "clean",
  // `git checkout <file>` discards edits and can't be told apart from a branch switch here.
  "checkout",
]);
// Git subcommands that change history. Models never run them, nor a force push: the user does.
// `git pull` rebases (pull.rebase in git.nix).
const GIT_HISTORY = new Set([
  "rebase", "merge", "cherry-pick", "reset", "revert", "pull", "filter-branch", "filter-repo",
  "update-ref", "replace",
]);
const GIT_HISTORY_DENY = "Denied by pi-guard: models never change git history (rebase, merge, cherry-pick, reset, "
  + "revert, pull, force push, filter-branch/filter-repo, update-ref, replace). Stop and tell the user the exact "
  + "command so they can run it themselves.";
// Heredocs are denied outright: every use has a plainer form, and a body hides what the call does.
const HEREDOC_DENY = "Denied by pi-guard: heredocs (<<EOF) are never allowed. To write a file, use the write tool. "
  + "To run a script, write it to a file with the write tool, then run that file. For a commit message or PR body, "
  + "write it to a file and pass `git commit -F <file>` or `gh ... --body-file <file>`. Here-strings (<<<) are fine.";
// Global git options that take their value as the next token.
const GIT_OPT_ARG = new Set(["-C", "-c", "--git-dir", "--work-tree", "--namespace"]);
// git's global options in raw text, for the raw rules: one that takes a separate value (quoted or
// not) with that value, or any other option.
const GIT_GLOBALS = String.raw`(?:\s+(?:${[...GIT_OPT_ARG, "--config-env"].join("|")})\s+(?:'[^']*'|"[^"]*"|\S+)|\s+-\S+)*`;
// The git.nix aliases, expanded so `git cm x -n` is seen as the commit it is.
const GIT_ALIASES = {
  cm: ["commit"], co: ["checkout"], cb: ["checkout", "-b"], rewrite: ["rebase", "-i"], sync: ["rebase"],
  wr: ["worktree", "remove"], ca: ["commit", "--amend"], can: ["commit", "--amend", "--no-edit"],
};
// Env vars that make git or a hook manager skip hooks for the command they prefix. GIT_CONFIG_*
// can set anything, core.hooksPath included.
const HOOK_SKIP_ENV = /^(SKIP|HUSKY|LEFTHOOK|PRE_COMMIT_ALLOW_NO_CONFIG|GIT_CONFIG_COUNT|GIT_CONFIG_KEY_\d+|GIT_CONFIG_PARAMETERS)=/;
// An alias body that itself skips hooks or signing.
const ALIAS_BYPASS = /--no-veri|--no-gpg|\s-[A-Za-z]*n[A-Za-z]*(\s|$)|hookspath|gpg\.program/i;
// Whether a clustered short option sets flag: `-nmwip.` is -n -m wip. Letters after one that
// takes a value (-m, -F, -c, -C, -t, -S) are that value, not flags.
function shortCluster(arg, flag) {
  const m = /^-([A-Za-z][^\s]*)/.exec(arg);
  if (!m) return false;
  for (const ch of m[1]) {
    if (ch === flag) return true;
    if ("mFcCtS".includes(ch) || !/[A-Za-z]/.test(ch)) return false;
  }
  return false;
}
const TF = new Set(["terraform", "tofu", "terragrunt"]);
// gh subcommands that write to GitHub, by group. Deletes have their own rule; `gh api` writes are
// found by method in ghWrite.
const GH_ASK = {
  pr: ["create", "merge", "close", "reopen", "edit", "comment", "review", "ready"],
  issue: ["create", "close", "reopen", "edit", "comment"],
  release: ["create", "edit"],
  repo: ["create", "fork", "edit", "rename", "archive"],
  label: ["create", "edit"],
  gist: ["create", "edit"],
  run: ["rerun", "cancel"],
  workflow: ["run", "enable", "disable"],
  secret: ["set"],
  variable: ["set"],
};
// gh api flags that send a body, which makes the request a POST unless a method is given.
const GH_FIELD = /^(-f|-F|--field|--raw-field|--input)(=|$)|^-[fF]./;
// Binaries whose first non-flag argument names the command family (git status vs git log).
const SUBCOMMANDED = new Set([...TF, "git", "gh", "gcloud", "kubectl", "docker", "nix", "make", "npm"]);
const NOISE = new Set(["cd", "export", "set", "source", ".", "true"]);

// Splits a bash command into pipelines of tokens, honouring quotes, so a quoted "rm" or
// "--no-verify" inside a commit message is not mistaken for a command. `(` and `)` end a
// command like `;` does, so a subshell's contents are stages of their own; a backslash-newline
// is a line continuation, dropped from the word it sits in; a `#` comment is skipped, so its apostrophes don't
// open a quote that hides the lines after it. A heredoc body is skipped the same way: it is data.
// When a heredoc can't be read for sure (no plain-word delimiter, no closing line, or a `((`, `$[`,
// `${` or `a[` that may make `<<` something else), the result carries `unsafe: true` and the caller
// fails closed.
function parse(cmd) {
  const commands = [];
  let pipeline = [], tokens = [], word = "", quote = "", inWord = false, heredocs = [], unsafe = false, heredoc = false;
  const endWord = () => { if (inWord) tokens.push(word); word = ""; inWord = false; };
  const endStage = () => { endWord(); if (tokens.length) pipeline.push(tokens); tokens = []; };
  const endCommand = () => { endStage(); if (pipeline.length) commands.push(pipeline); pipeline = []; };
  for (let i = 0; i < cmd.length; i++) {
    const c = cmd[i];
    if (quote) {
      if (c === quote) quote = "";
      else if (c === "\\" && quote === '"' && i + 1 < cmd.length) word += cmd[++i];
      else word += c;
    } else if (c === "'" || c === '"') { quote = c; inWord = true; }
    // Removed without ending the word, as bash does: `a\<newline>#b` is the word `a#b`, not a comment.
    else if (c === "\\" && cmd[i + 1] === "\n") i++;
    else if (c === "\\" && i + 1 < cmd.length) { word += cmd[++i]; inWord = true; }
    // A `#` that starts a word comments out the rest of the line, quotes included.
    else if (c === "#" && !inWord) { while (i + 1 < cmd.length && cmd[i + 1] !== "\n") i++; }
    // `<<<` is a here-string, its word an ordinary argument.
    else if (cmd.startsWith("<<<", i)) { word += "<<<"; inWord = true; i += 2; }
    // `<<WORD`, `<<'WORD'`, `<<"WORD"`, `<<-WORD`: the body starts on the next line.
    else if (cmd.startsWith("<<", i)) {
      // After any `((`, `$[` or an assignment subscript `a[`, `<<` may be a shift; inside `${...}`
      // it is plain text. Either way it is not a heredoc. They can open on an earlier line, and
      // counting closers is fooled by one in quotes, so any opener before it fails closed.
      if (/\(\(|\$\[|\$\{|\w\[/.test(cmd.slice(0, i))) unsafe = true;
      else heredoc = true;
      endWord();
      i += 2;
      const tabs = cmd[i] === "-";
      if (tabs) i++;
      while (cmd[i] === " " || cmd[i] === "\t") i++;
      // As bash does, the delimiter is the whole word with its quotes and backslashes removed.
      const m = /^(?:'[^']*'|"[^"]*"|\\.|[^\s;&|<>()'"\\])+/.exec(cmd.slice(i));
      if (m) heredocs.push({ delim: m[0].replace(/['"\\]/g, ""), tabs, quoted: /['"\\]/.test(m[0]) });
      // Real delimiters are plain words. One holding `]`, `}`, `=` and the like means `<<` sat
      // in some other construct whose closer was read into it.
      if (!m || !/^[\w.-]+$/.test(heredocs.at(-1).delim)) unsafe = true;
      i += (m ? m[0].length : 0) - 1;
    }
    else if (c === " " || c === "\t") endWord();
    else if (c === "\n" || c === ";" || c === "(" || c === ")") {
      endCommand();
      // Skip each pending heredoc body through its delimiter line.
      if (c === "\n") {
        for (const { delim, tabs, quoted } of heredocs) {
          let closed = false;
          while (!closed && i + 1 < cmd.length) {
            const end = cmd.indexOf("\n", i + 1) < 0 ? cmd.length : cmd.indexOf("\n", i + 1);
            const line = cmd.slice(i + 1, end);
            i = end;
            // With an unquoted delimiter, bash joins a backslash-newline into the next line
            // before looking for the delimiter, so `EO\` + `F` closes the heredoc. Don't model it.
            if (!quoted && /(^|[^\\])(\\\\)*\\$/.test(line)) unsafe = true;
            closed = (tabs ? line.replace(/^\t+/, "") : line) === delim;
          }
          if (!closed) unsafe = true;
        }
        heredocs = [];
      }
    }
    else if (c === "&" || c === "|") {
      if (cmd[i + 1] === c) { i++; endCommand(); }
      else if (c === "|") endStage();
      else endCommand();
    } else { word += c; inWord = true; }
  }
  endCommand();
  commands.unsafe = unsafe || heredocs.length > 0;
  commands.heredoc = heredoc;
  return commands;
}

const base = (s) => s.split("/").pop();

// Prefixes that run the rest of the line as-is, flags included, so `sudo -u root git commit`
// reads as `git commit`. Shells, eval, xargs and the like are WRAPPERS below instead: their
// argument is a string the tokenizer can't see into.
// Each maps to the flags that take their value as the next token (sudo -u root, caffeinate -t 300).
const PASSTHROUGH = {
  sudo: new Set(["-u", "-g", "-C", "-D", "-h", "-p", "-r", "-t", "-T", "-U"]),
  env: new Set(["-u", "-C", "-S"]),
  caffeinate: new Set(["-t", "-w"]),
  command: new Set(), time: new Set(), nohup: new Set(), rtk: new Set(), arch: new Set(), builtin: new Set(),
};
// Shell words that can precede a command inside one stage: `{ cmd; }`, `! cmd`, `then cmd`.
const SHELL_WORDS = new Set(["{", "}", "!", "if", "then", "else", "elif", "fi", "do", "done", "while", "until"]);

// Drops env assignments, shell words and pass-through wrappers with their flags.
function strip(tokens) {
  let t = tokens;
  for (;;) {
    if (!t.length) return t;
    if (/^\w+=/.test(t[0]) || SHELL_WORDS.has(t[0])) { t = t.slice(1); continue; }
    const optArg = PASSTHROUGH[base(t[0])];
    if (!optArg) return t;
    t = t.slice(1);
    while (t.length && t[0].startsWith("-")) t = t.slice(optArg.has(t[0]) ? 2 : 1);
  }
}

function subcommand(args, optWithArg = new Set()) {
  for (let i = 0; i < args.length; i++) {
    if (optWithArg.has(args[i])) i++;
    else if (!args[i].startsWith("-")) return args[i];
  }
}

function family(tokens) {
  const t = strip(tokens);
  if (!t.length) return null;
  const bin = base(t[0]);
  if (NOISE.has(bin)) return null;
  const sub = SUBCOMMANDED.has(bin) ? subcommand(t.slice(1), bin === "git" ? GIT_OPT_ARG : undefined) : undefined;
  return sub ? `${bin} ${sub}` : bin;
}

// Something inside a temp dir, so cleaning it up needs no yes. Fails closed: the parent must
// resolve on disk (following symlinks) to /tmp or pi's own temp dir, and anything the shell
// could expand or a symlink could redirect ($VAR, `..`, ~, braces, a trailing /) asks. A glob is
// fine below a temp dir, never directly in it: `/tmp/*` would take tmux's socket with it.
const TEMP_DIRS = [...new Set(["/tmp", tmpdir()].flatMap((d) => { try { return [realpathSync(d)]; } catch { return []; } }))];
function isTempPath(p) {
  if (!p.startsWith("/") || p.endsWith("/") || /[$`{}\\~]/.test(p)) return false;
  if (p.split("/").some((s) => s === ".." || s === ".")) return false;
  let parent;
  try { parent = realpathSync(dirname(p)); } catch { return false; }
  return TEMP_DIRS.some((d) => parent.startsWith(`${d}/`) || (parent === d && !/[*?[]/.test(basename(p))));
}

// Rules that a single command stage trips: [name, why] pairs.
export function check(tokens) {
  const t = strip(tokens);
  if (!t.length) return [];
  const bin = base(t[0]), args = t.slice(1);
  const hits = [];
  if (bin === "git") {
    let sub = subcommand(args, GIT_OPT_ARG);
    if (GIT_ALIASES[sub]) {
      args.splice(args.indexOf(sub), 1, ...GIT_ALIASES[sub]);
      sub = GIT_ALIASES[sub][0];
    }
    // Ways to skip hooks or signing. `-n` is --no-verify only on commit (on push it is a dry run).
    // Long options match on their shortest unambiguous prefix, as git accepts them. A leading
    // SKIP=<hook> env assignment is stripped from `t`, so read it off the raw tokens.
    const optValues = args.filter((a, i) => args[i - 1] === "-c");
    const skipEnv = tokens.slice(0, tokens.length - t.length).some((e) => HOOK_SKIP_ENV.test(e));
    const configKey = (re) => sub === "config" && args.some((a) => re.test(a)) && !args.some((a) => a === "--get" || a === "--get-all" || a === "--unset");
    const configAlias = configKey(/^alias\./i);
    if (args.some((a) => /^--no-veri/.test(a))
      || (sub === "commit" && args.some((a) => /^-[A-Za-z]*n[A-Za-z]*$/.test(a) || shortCluster(a, "n")))
      || optValues.some((v) => /^core\.hookspath=/i.test(v) || /^alias\./i.test(v))
      || args.some((a) => /^--config-env=core\.hookspath=/i.test(a))
      || configKey(/^core\.hookspath$/i)
      || (configAlias && args.some((a) => ALIAS_BYPASS.test(a)))
      || (skipEnv && ["commit", "push", "merge", "rebase", "cherry-pick"].includes(sub)))
      hits.push(["git-no-verify", "git hook bypass (--no-verify, commit -n, SKIP=, core.hooksPath)"]);
    // git accepts any unambiguous prefix of a long option: --no-g is --no-gpg-sign, --am is --amend.
    if (args.some((a) => /^--no-gp?(g|$)/.test(a))
      || optValues.some((v) => /^(commit|tag)\.gpgsign=(false|0|no|off)$/i.test(v) || /^gpg\.program=/i.test(v))
      || (sub === "config" && args.some((a) => /gpgsign/i.test(a)) && args.some((a) => /^(false|0|no|off)$/i.test(a)))
      || (configKey(/^gpg\.program$/i) && args.indexOf(args.find((a) => /^gpg\.program$/i.test(a))) < args.length - 1))
      hits.push(["git-no-sign", "git signing bypass (--no-gpg-sign, gpgsign=false)"]);
    if (sub === "commit" && args.some((a) => /^--am(e(nd?)?)?$/.test(a))) hits.push(["git-amend", "git commit --amend REWRITES THE LAST COMMIT"]);
    if (configAlias) hits.push(["git-config-alias", "git config alias.* defines a new git command"]);
    const force = sub === "push" && args.some((a) => /^(--force|--force-with-lease|--force-if-includes|--mirror)(=|$)|^-[A-Za-z]*f|^\+/.test(a));
    if (GIT_HISTORY.has(sub) || force) hits.push(["git-history", force ? "git push --force rewrites history" : `git ${sub} changes history`]);
    else if (GIT_ASK.has(sub)) hits.push([`git-${sub}`, `git ${sub}`]);
    else if (sub === "branch" && args.some((a) => /^-[dDmM]$/.test(a))) hits.push(["git-branch-delete", "git branch delete/rename"]);
    else if (sub === "worktree" && args.includes("remove")) hits.push(["git-worktree-remove", "git worktree remove"]);
    else if (sub === "reflog" && args.some((a) => a === "expire" || a === "delete")) hits.push(["git-reflog", "git reflog expire/delete"]);
    else if (sub === "stash" && args.some((a) => a === "drop" || a === "clear")) hits.push(["git-stash-drop", "git stash drop/clear"]);
    else if (sub === "switch" && args.some((a) => a === "--discard-changes" || a === "-f" || a === "--force")) hits.push(["git-switch-discard", "git switch that discards changes"]);
  } else if (bin === "rm" || bin === "rmdir") {
    const paths = args.filter((a) => !a.startsWith("-"));
    if (!paths.length || !paths.every(isTempPath)) hits.push([bin, bin]);
  } else if (TF.has(bin)) {
    if (args.includes("destroy")) hits.push(["terraform-destroy", `${bin} destroy`]);
    const i = args.indexOf("state");
    if (i >= 0 && args[i + 1] === "rm") hits.push(["terraform-state-rm", `${bin} state rm`]);
  } else if (bin === "gcloud" || bin === "gh") {
    const method = args.findIndex((a) => a === "-X" || a === "--method");
    if (args.some((a) => a === "delete" || a === "destroy" || a === "rm")
      || (method >= 0 && String(args[method + 1]).toUpperCase() === "DELETE"))
      hits.push([`${bin}-delete`, `${bin} subcommand that deletes`]);
    else if (bin === "gh" && ghWrite(args)) hits.push(["gh-write", "gh command that writes to GitHub"]);
  }
  return hits;
}

// ---- Factory profile ----
// `wb factory` runs pi headless, where anything that would ask is denied. wb sets WB_FACTORY=1,
// WB_WORKTREE and WB_BRANCH on pi; with all three the run may delete files inside that worktree and
// repeat a command family up to FACTORY_LOOP_LIMIT times. Every other rule stands. (Commits need
// no grant: no rule asks for them.)
export function factoryProfile(env) {
  const { WB_FACTORY, WB_WORKTREE, WB_BRANCH } = env ?? {};
  if (WB_FACTORY !== "1" || !WB_BRANCH || !WB_WORKTREE?.startsWith("/") || resolve(WB_WORKTREE) === "/") return null;
  return { worktree: WB_WORKTREE, branch: WB_BRANCH };
}

// The names of the hits a factory profile leaves standing. The rm exception fails closed: anything
// that could make the command act somewhere else (a nested command, shell expansion) keeps the hit.
export function factoryFilter(profile, hits, stages, cwd) {
  const names = hits.map(([name]) => name);
  if (!profile) return names;
  let wt, here;
  try { wt = realpathSync(profile.worktree); here = realpathSync(cwd); } catch { return names; }
  // Strictly inside the worktree, and not in its .git, whatever the case (macOS file names ignore it).
  const inside = (p) => p.startsWith(`${wt}/`) && !/^\.git(\/|$)/i.test(p.slice(wt.length + 1));
  // rm follows symlinks in a path's parents, and in the path itself when it ends in / or `.`, so the
  // check is repeated on disk. A `..` after a symlink leaves the directory it reads as, so it keeps
  // the hit, as does anything the shell expands or redirects, or a non-ASCII name the file system
  // may fold into another (.git).
  const pathOk = (a) => {
    if (/[$`{}\\~<>]|[^\x20-\x7e]/.test(a) || a.split("/").includes("..")) return false;
    // A glob is judged by the directory it expands in, so it may only be in the last component:
    // `build/*/x` or `build/l*/` could match a symlink and go through it.
    const glob = a.search(/[*?[]/);
    const cut = glob < 0 ? a.length : a.lastIndexOf("/", glob) + 1;
    if (a.slice(cut).includes("/")) return false;
    const p = resolve(here, a.slice(0, cut));
    if (!inside(p)) return false;
    const follows = glob >= 0 || /(^|\/)\.$|\/$/.test(a);
    try { return inside(follows ? realpathSync(p) : join(realpathSync(dirname(p)), basename(p))); } catch { return false; }
  };
  const rmOk = () => stages.every((s) => {
    if (base(s[0]) !== "rm" && base(s[0]) !== "rmdir") return false;
    const end = s.indexOf("--");
    const flagged = (end < 0 ? s.slice(1) : s.slice(1, end)).filter((a) => !a.startsWith("-"));
    const paths = end < 0 ? flagged : [...flagged, ...s.slice(end + 1)];
    return paths.length > 0 && paths.every(pathOk);
  });
  return names.filter((n) => !((n === "rm" || n === "rmdir") && rmOk()));
}

// A gh command that changes something on GitHub: a GH_ASK subcommand, or a `gh api` call with a
// write method, a body and no method (gh sends it as a POST), or a GraphQL mutation.
// ---- Session state ----
// normal: rules apply as usual. denied: the user just said no in a dialog, so anything that would
// ask is denied without asking until their next message. stopped: the user's message opens with
// stop, halt or shut up, so every tool call is blocked until /guard resume. Stop means stop: what
// follows the word doesn't soften it, and a false stop costs one /guard resume. Lead-ins such as
// "just", "wait", "I said to" and swearing don't hide it. "stop" later in a message ("why did you
// stop?", "don't stop") is not a stop.
const STOP_LEAD = "please|just|ok|okay|no|wait|hey|whoa|seriously|dude|now|god|damn|dammit|jfc|wtf|jesus|fuck|fucking|fuckin|i said(?: to)?|i told you(?: to)?";
const STOP = new RegExp(`^(?:(?:${STOP_LEAD})\\b[\\s,.!]*)*(?:stop|halt|shut\\s+up)\\b`);

export function isStop(text) {
  return STOP.test(String(text ?? "").toLowerCase().replace(/^[\s"'*_`>-]+/, ""));
}

export function nextState(state, event) {
  if (event.type === "resume") return "normal";
  if (state === "stopped") return "stopped";
  if (event.type === "input") return isStop(event.text) ? "stopped" : "normal";
  if (event.type === "user-deny") return "denied";
  return state;
}

// ---- Live targets and narration ----
// shadowRules finds them. Since the 2026-12-03 history counts, the low-volume live targets and
// terraform apply ask (LIVE_ASK) and narration is denied; terraform plan and separators stay
// logged only, with `shadow: true` in the guard log.
const LIVE_ASK = new Set(["live-tmux", "live-wb", "live-kubectl", "live-gcloud", "live-kill", "live-tf-apply"]);
const NARRATION = "Denied by pi-guard: this command contains commentary (echo text of 3+ words or a # comment). "
  + "Put explanations in your reply to the user, never inside a command, and run the command again without it. "
  + "Short separators such as `echo ---` are fine.";
const LIVE_KUBECTL = new Set(["apply", "patch", "scale", "rollout", "edit", "annotate", "label", "replace"]);

function liveTarget(tokens) {
  const t = strip(tokens);
  if (!t.length) return null;
  const bin = base(t[0]), args = t.slice(1);
  if (bin === "tmux" && (args.some((a) => a === "kill-session" || a === "kill-server" || a === "kill-window")
    || (args.includes("send-keys") && args.includes("-t")))) return ["live-tmux", "tmux command aimed at a session"];
  if (bin === "wb" && subcommand(args) === "close") return ["live-wb", "wb close"];
  if (bin === "kubectl" && (args.some((a) => LIVE_KUBECTL.has(a))
    || (args.includes("config") && args.some((a) => a === "use-context" || a.startsWith("set"))))) return ["live-kubectl", "kubectl change to a cluster or context"];
  if (bin === "gcloud" && args.some((a) => /^(create|update|set)$/.test(a))) return ["live-gcloud", "gcloud create, update or set"];
  if (TF.has(bin) && args.includes("apply")) return ["live-tf-apply", `${bin} apply`];
  if (TF.has(bin) && args.includes("plan")) return ["live-tf-plan", `${bin} plan`];
  if (bin === "kill" || bin === "pkill" || bin === "killall") return ["live-kill", `${bin}`];
  return null;
}

// Prose: 3+ plain words (letters with ordinary punctuation, not flags, paths or code), at least
// one of them a function word. English commentary nearly always has one; echoed command text
// ("gh pr create") does not.
const FUNCTION_WORDS = new Set(("the a an to of and or but is are was were be been it its this that these those i we you "
  + "my our your now will would should need needs so for in on at by with without not no if then than all what why how "
  + "here there just still also only already done let's lets next first before after because which who into from").split(" "));
const isProse = (text) => {
  const words = String(text).split(/\s+/).filter((w) => /^["'(]?[a-z][a-z'’-]*[.,:;!?)"']*$/i.test(w))
    .map((w) => w.toLowerCase().replace(/^["'(]+|[.,:;!?)"']+$/g, ""));
  return words.length >= 3 && words.some((w) => FUNCTION_WORDS.has(w));
};

// The text of each unquoted shell comment, skipping heredoc bodies (script code, not the agent
// talking). parse() drops comments, so this reads the raw command.
function shellComments(command) {
  const out = [];
  let heredoc = null, quote = "";
  // A backslash-newline joins two lines into one word stream, so a # after it may be mid-word.
  for (const line of command.replace(/\\\n/g, "").split("\n")) {
    if (heredoc) { if (line.trim() === heredoc) heredoc = null; continue; }
    let wordStart = true;
    for (let i = 0; i < line.length; i++) {
      const c = line[i];
      if (quote) { if (c === quote) quote = ""; else if (c === "\\" && quote === '"') i++; continue; }
      if (c === "'" || c === '"') { quote = c; wordStart = false; continue; }
      if (c === "\\") { i++; wordStart = false; continue; }
      if (c === "#" && wordStart) { out.push(line.slice(i + 1)); break; }
      wordStart = /[\s;&|()]/.test(c);
    }
    const start = !quote && /<<-?\s*(['"]?)([A-Za-z_]\w*)\1/.exec(line);
    if (start) heredoc = start[2];
  }
  return out;
}

// narration: commentary for the user inside a command, where it has to be reviewed as part of
// the command: echo/printf of literal prose, or a # comment in prose (see isProse).
// separator: any other literal echo (`echo ---`, `echo "=== v1 ==="`, bare `echo`) between chained commands.
function narration(commands, command) {
  const real = commands.filter((p) => { const t = strip(p[0] ?? []); return t.length && !NOISE.has(base(t[0])); });
  const echoes = real.map((p) => strip(p[0])).filter((t, i) => real[i].length === 1
    && (base(t[0]) === "echo" || base(t[0]) === "printf") && !t.slice(1).some((a) => /[$`<>]/.test(a)));
  if (echoes.some((t) => isProse(t.slice(1).join(" "))) || shellComments(command).some(isProse)) return "narration";
  if (real.length >= 2 && echoes.length) return "separator";
  return null;
}

export function shadowRules(command) {
  command = String(command ?? "");
  const commands = parse(command);
  const hits = [];
  const talk = narration(commands, command);
  if (talk === "narration") hits.push(["narration", "commentary inside a command (echo text or # comment)"]);
  if (talk === "separator") hits.push(["separator", "echo separator between chained commands"]);
  for (const stage of commands.flat()) {
    const hit = liveTarget(stage);
    if (hit && !hits.some(([n]) => n === hit[0])) hits.push(hit);
  }
  return hits;
}

// Same JSON for the same value whatever the key order, so a receipt matches its call.
function canonical(v) {
  if (Array.isArray(v)) return `[${v.map(canonical).join(",")}]`;
  if (v && typeof v === "object") return `{${Object.keys(v).sort().map((k) => `${JSON.stringify(k)}:${canonical(v[k])}`).join(",")}}`;
  return JSON.stringify(v ?? null);
}

const fingerprint = (...parts) => createHash("sha256").update(parts.join("\0")).digest("hex").slice(0, 16);

function ghWrite(args) {
  const pos = [];
  for (let i = 0; i < args.length; i++) {
    if (args[i] === "-R" || args[i] === "--repo") i++;
    else if (!args[i].startsWith("-")) pos.push(args[i]);
  }
  if (pos[0] !== "api") return GH_ASK[pos[0]]?.includes(pos[1]) ?? false;
  let method;
  for (let i = 0; i < args.length; i++) {
    if (args[i] === "-X" || args[i] === "--method") method = args[i + 1];
    else if (args[i].startsWith("--method=")) method = args[i].slice(9);
    else if (/^-X./.test(args[i])) method = args[i].slice(2);
  }
  if (method) return !["GET", "HEAD", "DELETE"].includes(String(method).toUpperCase());
  if (pos[1] === "graphql") return args.some((a) => /\bmutation\b/.test(a) || /^--input(=|$)/.test(a));
  return args.some((a) => GH_FIELD.test(a));
}

// The PR-review chores a session repeats dozens of times: replying to review comments on one PR
// and resolving review threads. A yes can cover the rest of the session for that kind, so only the
// first one asks. Returns { key, label } for a lone, un-nested `gh api` call of one of those
// shapes, else null. Anything else (another endpoint, another mutation, `$(...)`) keeps asking.
// Every argument must be on an allowlist: the endpoint, `-X POST`, `--jq <expr>`, `--silent`, or a
// field given as its own `-f key=value` pair. Attached forms (`-fquery=`, `--field=`), headers,
// hosts, `--input` and `-F key=@file` (gh would post that file's contents) all keep asking.
const GH_GRANT_FIELD = new Set(["-f", "-F", "--field", "--raw-field"]);
const REVIEW_REPLY = /^\/?repos\/([^/]+)\/([^/]+)\/pulls\/(\d+)\/comments\/\d+\/replies$/;
const RESOLVE_THREAD = /^mutation(\s*\([^)]*\))?\s*\{\s*resolveReviewThread\s*\(\s*input\s*:\s*\{[^{}]*\}\s*\)\s*\{\s*thread\s*\{[\w\s]*\}\s*\}\s*\}$/;
// The command with single-quoted text removed. Inside single quotes `` ` `` and `$(` are literal,
// so markdown code in a reply body is not a nested command; inside double quotes they still run.
function dropSingleQuoted(command) {
  let out = "", dq = false;
  for (let i = 0; i < command.length; i++) {
    const c = command[i];
    if (c === "\\") { out += c + (command[i + 1] ?? ""); i++; }
    else if (c === '"') { dq = !dq; out += c; }
    else if (c === "'" && !dq) { const end = command.indexOf("'", i + 1); if (end < 0) return command; i = end; out += "''"; }
    else out += c;
  }
  return out;
}

export function ghGrant(command) {
  command = String(command ?? "");
  const parsed = parse(command);
  if (parsed.unsafe || NESTED.test(dropSingleQuoted(command))) return null;
  const stages = parsed.flat().map(strip).filter((t) => t.length && !NOISE.has(base(t[0])));
  if (stages.length !== 1 || base(stages[0][0]) !== "gh") return null;
  const args = stages[0].slice(1);
  if (args[0] !== "api") return null;
  let endpoint = null;
  const fields = [];
  for (let i = 1; i < args.length; i++) {
    const a = args[i], v = args[i + 1];
    if (a === "-X" || a === "--method") {
      if (String(v).toUpperCase() !== "POST") return null;
      i++;
    } else if (a === "-q" || a === "--jq") {
      if (v === undefined) return null;
      i++;
    } else if (a === "--silent") continue;
    else if (GH_GRANT_FIELD.has(a)) {
      const m = /^(\w+)=([\s\S]*)$/.exec(v ?? "");
      if (!m || ((a === "-F" || a === "--field") && m[2].startsWith("@"))) return null;
      fields.push([m[1], m[2]]);
      i++;
    } else if (!a.startsWith("-") && endpoint === null) endpoint = a;
    else return null;
  }
  const reply = REVIEW_REPLY.exec(endpoint ?? "");
  if (reply && fields.length === 1 && fields[0][0] === "body") {
    return { key: `reply:${reply[1]}/${reply[2]}#${reply[3]}`, label: `replies to review comments on ${reply[1]}/${reply[2]}#${reply[3]}` };
  }
  if (endpoint === "graphql") {
    const queries = fields.filter(([k]) => k === "query");
    if (queries.length === 1 && RESOLVE_THREAD.test(queries[0][1].replace(/\s+/g, " ").trim())) {
      return { key: "resolve-thread", label: "resolving review threads" };
    }
  }
  return null;
}

// The tokenizer cannot see inside another command, so when one is nested (a shell or exec
// wrapper, `find -exec`, `$(...)`, backticks, process substitution) the rules also run as
// regexes over the raw string, quotes included. This over-asks rather than letting one through.
// Single-quoted text counts too: ruby/perl backticks and `sh -c` after another command run it.
const WRAPPERS = new Set([
  "bash", "sh", "zsh", "dash", "ksh", "fish", "eval", "exec", "xargs", "timeout", "nice", "ionice",
  "watch", "env", "ssh", "parallel", "su", "doas", "flock", "stdbuf", "setsid", "script", "busybox",
]);
const NESTED = /\$\(|`|<\(|>\(/;
// A short flag cluster ends at whitespace, a closing quote or a shell operator.
const FLAG_END = String.raw`(\s|$|['")\x60;&|])`;
const RAW_RULES = [
  ["git-no-verify", "git hook bypass (--no-verify, commit -n, SKIP=, core.hooksPath)", new RegExp(String.raw`\bgit\b[\s\S]*(--no-veri|\bcommit\b[\s\S]*\s-[A-Za-z]*n[A-Za-z]*${FLAG_END}|core\.hookspath|\balias\.\w+=)`, "i")],
  ["git-no-verify", "git hook bypass (--no-verify, commit -n, SKIP=, core.hooksPath)", /\b(SKIP|HUSKY|LEFTHOOK|PRE_COMMIT_ALLOW_NO_CONFIG|GIT_CONFIG_(COUNT|KEY_\d+|PARAMETERS))=[\s\S]*\bgit\b[\s\S]*\b(commit|push|merge|rebase|cherry-pick)\b/],
  ["git-no-sign", "git signing bypass (--no-gpg-sign, gpgsign=false)", /\bgit\b[\s\S]*(--no-gp?(g|\b)|gpgsign[=\s]+(false|0|no|off)\b|gpg\.program[=\s])/i],
  ["rm", "rm", /(^|[\s;&|(`"'\\/])rm\b/],
  ["find-delete", "find -delete", /\bfind\b[\s\S]*\s-delete\b/],
  ["rmdir", "rmdir", /(^|[\s;&|(`"'\\/])rmdir\b/],
  ["terraform-destroy", "terraform destroy", /\b(terraform|tofu|terragrunt)\b[\s\S]*\bdestroy\b/],
  ["terraform-state-rm", "terraform state rm", /\b(terraform|tofu|terragrunt)\b[\s\S]*\bstate\s+rm\b/],
  ["gcloud-delete", "gcloud subcommand that deletes", /\bgcloud\b[\s\S]*\b(delete|destroy|rm)\b/],
  ["gh-delete", "gh subcommand that deletes", /\bgh\b[\s\S]*(\b(delete|destroy|rm)\b|(-X|--method)\s*=?\s*DELETE)/i],
  ["gh-write", "gh command that writes to GitHub", new RegExp(String.raw`\bgh\b[\s\S]*\b(${Object.entries(GH_ASK).map(([g, v]) => `${g}\\s+(${v.join("|")})`).join("|")})\b`)],
  ["gh-write", "gh command that writes to GitHub", /\bgh\s+api\b[\s\S]*(-X|--method)\s*=?\s*['"]?(POST|PUT|PATCH)\b/i],
  ["gh-write", "gh command that writes to GitHub", /^(?![\s\S]*\bgh\s+api\s+graphql\b)[\s\S]*\bgh\s+api\b[\s\S]*\s(-f|-F|--field|--raw-field|--input)(\s|=|$)/],
  ["gh-write", "gh command that writes to GitHub", /\bgh\s+api\s+graphql\b[\s\S]*\bmutation\b/],
  ["git-amend", "git commit --amend REWRITES THE LAST COMMIT", /\bgit\b[\s\S]*\bcommit\b[\s\S]*--am(e(nd?)?)?\b/],
  ["git-amend", "git commit --amend REWRITES THE LAST COMMIT", /\bgit\s+can?\b/],
  ["git-alias", "git.nix alias for checkout/worktree remove", /\bgit\s+(co|cb|wr)\b/],
  ["git-history", "git.nix alias for rebase", /\bgit\s+(rewrite|sync)\b/],
  ["git-stash-drop", "git stash drop/clear", /\bgit\b[\s\S]*\bstash\s+(drop|clear)\b/],
  ["git-switch-discard", "git switch that discards changes", /\bgit\b[\s\S]*\bswitch\b[\s\S]*(--discard-changes|\s-f\b|--force)/],
  // `(?![\w-])` keeps merge-base, commit-tree and the like from reading as merge or commit.
  ...[...GIT_ASK].map((s) => [`git-${s}`, `git ${s}`, new RegExp(`\\bgit\\b[\\s\\S]*\\b${s}\\b(?![\\w-])`)]),
  // The subcommand must follow git and its global options, so a commit message that says
  // "Replace x" or "Merge y" is not taken for one. Options that take a separate value skip it too,
  // and the subcommand may be quoted.
  ["git-history", "git command that changes history", new RegExp(`\\bgit${GIT_GLOBALS}\\s+(['"]?)(${[...GIT_HISTORY].join("|")}|rewrite|sync)\\1(?![\\w-])`)],
  ["git-history", "git push --force rewrites history", new RegExp(`\\bgit${GIT_GLOBALS}\\s+(['"]?)push\\1(?![\\w-])[^\\n;&|]*(\\s--force|\\s--mirror|\\s-[A-Za-z]*f|\\s\\+\\S)`)],
];

function isNested(stage, command) {
  const [raw0, ...rest] = stage;
  const bin = base((strip(stage)[0] ?? ""));
  return NESTED.test(command) || WRAPPERS.has(base(raw0)) || WRAPPERS.has(bin)
    || (bin === "find" && rest.some((a) => /^-(exec|execdir|ok|okdir|delete)$/.test(a)));
}

// ---- Read-only commands ----
// A run of these never trips the loop rule: 98% of loop prompts were approved, and over half were
// searches and reads. Families are as family() names them.
const READ_ONLY = new Set([
  "cat", "head", "tail", "wc", "ls", "grep", "egrep", "fgrep", "rg", "jq", "yq", "sort", "uniq", "cut",
  "tr", "diff", "echo", "printf", "pwd", "file", "stat", "which", "tree", "column", "basename", "dirname",
  "realpath", "readlink", "date",
  "git status", "git show", "git diff", "git log", "git blame", "git grep", "git ls-files", "git rev-parse",
  "git cat-file", "git describe", "git shortlog", "git merge-base",
]);
// Families read-only only for some subcommands or without some flags: (args, positional args).
const READ_ONLY_IF = {
  sed: (a) => !a.some((x) => /^(-[a-zA-Z]*i|--in-place)/.test(x)),
  find: (a) => !a.some((x) => /^-(exec|execdir|ok|okdir|delete|fprint\w*|fls)$/.test(x)),
  "kubectl get": (a) => !a.some((x) => /secret/i.test(x)),
  "kubectl describe": (a) => !a.some((x) => /secret/i.test(x)),
  "kubectl logs": () => true,
  "gcloud logging": (a, p) => p[1] === "read",
  "gh pr": (a, p) => ["view", "list", "diff", "checks", "status"].includes(p[1]),
  "gh run": (a, p) => ["view", "list", "watch"].includes(p[1]),
  "gh issue": (a, p) => ["view", "list", "status"].includes(p[1]),
};
// An output redirect writes a file; only /dev/null and another descriptor are reads.
function writesFile(tokens) {
  return tokens.some((t, i) => {
    const m = /^(\d*|&)>>?(.*)$/.exec(t);
    if (!m) return false;
    const target = m[2] || tokens[i + 1] || "";
    return target !== "/dev/null" && !/^&\d$/.test(target);
  });
}
// True when every stage of the command only reads. Nested or unparseable commands never are.
export function readOnly(command) {
  // parse() reads the `&` of `2>&1` as a separator; a descriptor copy never writes a file.
  command = String(command).replace(/\d*>&\d/g, "");
  const parsed = parse(command);
  if (parsed.unsafe || NESTED.test(dropSingleQuoted(command))) return false;
  return parsed.flat().every((stage) => {
    if (writesFile(stage)) return false;
    const t = strip(stage);
    if (!t.length || NOISE.has(base(t[0]))) return true;
    const fam = family(stage), args = t.slice(1);
    return READ_ONLY.has(fam) || (READ_ONLY_IF[fam]?.(args, args.filter((a) => !a.startsWith("-"))) ?? false);
  });
}

// Direct HTTP calls to APIs that have an MCP server, so the agent uses the tools instead.
// Tool names are what the pi MCP adapter exposes (server-prefixed) for the `jira` and
// `firehydrant` servers in modules/home/mcp.json, taken from each server's tools/list.
const HTTP_CLIENTS = new Set(["curl", "wget", "http", "https"]);
const MCP_TOOLS = {
  jira: [
    "jira_getJiraIssue", "jira_searchJiraIssuesUsingJql", "jira_createJiraIssue", "jira_editJiraIssue",
    "jira_addCommentToJiraIssue", "jira_getTransitionsForJiraIssue", "jira_transitionJiraIssue",
    "jira_getJiraIssueRemoteIssueLinks", "jira_getVisibleJiraProjects", "jira_getJiraProjectIssueTypesMetadata",
    "jira_getJiraIssueTypeMetaWithFields", "jira_lookupJiraAccountId", "jira_addWorklogToJiraIssue",
    "jira_getIssueLinkTypes", "jira_createIssueLink",
  ],
  firehydrant: [
    "firehydrant_list-incidents", "firehydrant_create-incident", "firehydrant_list-retros-by-incident",
    "firehydrant_update-retrospective-field", "firehydrant_list-alerts",
  ],
};
const API_NAME = { jira: "Atlassian (Jira)", firehydrant: "FireHydrant" };

function mcpServer(host) {
  if (host === "api.atlassian.com" || host.endsWith(".atlassian.net")) return "jira";
  if (host === "api.firehydrant.io") return "firehydrant";
  return null;
}

export function bypassReason(server) {
  return `Denied by pi-guard (mcp-bypass): do not call the ${API_NAME[server]} API directly. `
    + `Use the ${server} MCP tools through the mcp tool, e.g. mcp({ tool: "${MCP_TOOLS[server][0]}", args: { ... } }): `
    + `${MCP_TOOLS[server].join(", ")}. If none of these can do the job, stop and tell the user what you `
    + "needed instead of finding another route to the API.";
}

function toUrl(arg) {
  const a = arg.replace(/^--url=/, "");
  try {
    if (/^https?:\/\//i.test(a)) return new URL(a);
    if (!a.startsWith("-") && /^[\w.-]+\.[a-z]{2,}(:\d+)?([/?]|$)/i.test(a)) return new URL(`https://${a}`);
  } catch {}
  return null;
}

function httpMethod(client, args) {
  const flagValue = (flags) => {
    for (let i = 0; i < args.length; i++) {
      for (const f of flags) {
        if (args[i] === f) return args[i + 1];
        if (args[i].startsWith(`${f}=`)) return args[i].slice(f.length + 1);
        if (f === "-X" && args[i].startsWith("-X") && args[i].length > 2) return args[i].slice(2);
      }
    }
  };
  if (client === "curl") {
    const explicit = flagValue(["-X", "--request"]);
    if (explicit) return explicit.toUpperCase();
    if (args.some((a) => a === "-I" || a === "--head")) return "HEAD";
    if (args.some((a) => a === "-G" || a === "--get")) return "GET";
    if (args.some((a) => a === "-T" || a === "--upload-file")) return "PUT";
    if (args.some((a) => /^(-d|-F|--data(-\w+)?|--json|--form(-string)?)(=|$)/.test(a) || /^-[dF]./.test(a))) return "POST";
    return "GET";
  }
  if (client === "wget") {
    const explicit = flagValue(["--method"]);
    if (explicit) return explicit.toUpperCase();
    return args.some((a) => /^--post-(data|file)(=|$)/.test(a)) ? "POST" : "GET";
  }
  // httpie: http [flags] [METHOD] URL [ITEM...]; data items (key=value, key:=json) make it a POST.
  const positional = args.filter((a) => !a.startsWith("-"));
  if (/^[A-Z]+$/.test(positional[0] ?? "")) return positional[0];
  return positional.slice(1).some((a) => /^[^=:]+(:=|=(?!=))/.test(a)) ? "POST" : "GET";
}

// Requests in a bash command that go to a host covered by MCP_TOOLS: [{ server, host, path, method }].
// URLs held in a variable assigned earlier in the same command are expanded. Command
// substitutions, backticks and strings handed to a shell wrapper (`bash -c "..."`) are parsed as
// commands too; a quoted string given to anything else (`echo "curl ..."`) is not.
export function mcpBypass(command, vars = new Map(), depth = 0) {
  const expand = (s) => s.replace(/\$\{(\w+)\}|\$(\w+)/g, (m, a, b) => vars.get(a ?? b) ?? m);
  const found = [];
  for (const stage of parse(command.replace(/\$\(|`|<\(|>\(|\)/g, "\n")).flat()) {
    let t = stage;
    if (["export", "local", "declare", "readonly"].includes(t[0])) t = t.slice(1);
    for (const tok of t) {
      const m = /^(\w+)=([\s\S]*)$/.exec(tok);
      if (!m) break;
      vars.set(m[1], expand(m[2]));
    }
    const s = strip(stage);
    const wrapped = WRAPPERS.has(base(s[0] ?? ""));
    if (depth < 3) {
      for (const tok of s.slice(1)) {
        if (tok.includes("\n") || (wrapped && /\s/.test(tok))) found.push(...mcpBypass(tok, vars, depth + 1));
      }
    }
    const i = s.findIndex((a, j) => HTTP_CLIENTS.has(base(a)) && (j === 0 || wrapped));
    if (i < 0) continue;
    const client = base(s[i]) === "https" ? "http" : base(s[i]);
    const args = s.slice(i + 1).map(expand);
    for (const url of args.map(toUrl).filter(Boolean)) {
      const server = mcpServer(url.hostname.toLowerCase());
      if (server) found.push({ server, host: url.hostname, path: url.pathname + url.search, method: httpMethod(client, args) });
    }
  }
  return found;
}

// Policy for MCP tool calls, keyed on the tool name the pi MCP adapter resolves (`<server>_<tool>`).
// action: "allow" passes silently, "prompt" asks like a risky bash command, "deny" blocks with
// `reason` and never asks. An entry with `match(args)` applies only when it returns true. A tool not
// listed here (or whose entry doesn't match) is allowed: pi sets no adapter `approveTools`.
// Prompts below were audited from each server's tools/list; IRREVERSIBLE and NOTIFIES/PAGES call out
// what can't be undone from pi or reaches other people.

// Kubernetes kinds as these tools take them: `Secret`, `secrets`, `v1/Secret`, `secret/name`, `pods,secrets`.
const isSecretKind = (v) => String(v ?? "").split(/[,\s]+/).some((t) => t.split(/[/.]/).some((p) => /^secrets?$/i.test(p)));
const SECRET = {
  rule: "k8s-secret-read",
  action: "deny",
  match: (args) => isSecretKind(args?.kind) || isSecretKind(args?.resourceType),
  reason: "Reading Secret values is blocked. If you need to know a Secret exists or what keys it has, tell the user and ask.",
};
const DAILY = {
  rule: "obsidian-daily",
  action: "deny",
  reason: "Daily/ is generated and read-only. Use mem_save to record work; use obsidian_read_note to read an existing daily note.",
};
const FIRESTORE_DELETE = {
  rule: "firestore-delete-blocked",
  action: "deny",
  reason: "Deleting Firestore databases and backups is blocked: tell the user what to delete and why; they will do it.",
};

export const MCP_POLICY = {
  glean_chat: {
    rule: "glean-chat",
    action: "deny",
    reason: "Glean chat returns an AI summary, not the source. Use glean_search to find the documents or Slack "
      + 'threads (use app: slack and channel or type: "direct message" for Slack), then glean_read_document on the '
      + "result URLs to get the full content. Quote messages verbatim with their author, timestamp and URL instead "
      + "of paraphrasing.",
  },
  glean_memory: { rule: "glean-memory", action: "deny", reason: "Glean Memory is not used. Use engram (mem_save / mem_search) for memory." },
  glean_upload_artifact: { rule: "glean-artifact", action: "prompt", reason: "publishes content to your Glean Library with a shareable link" },
  glean_update_artifact: { rule: "glean-artifact", action: "prompt", reason: "uploads a new version of a Glean artifact others may be viewing" },
  glean_share_artifact: { rule: "glean-share", action: "prompt", reason: "grants people or departments access to a Glean artifact; notify: true EMAILS them" },

  // jira (Atlassian: Jira + Confluence)
  jira_search: {
    rule: "jira-rovo-search",
    action: "deny",
    reason: "jira_search (Rovo Search) spends Rovo credits and is not used. Use jira_searchJiraIssuesUsingJql for Jira "
      + "issues and jira_searchConfluenceUsingCql for Confluence.",
  },
  jira_createJiraIssue: { rule: "jira-create-issue", action: "prompt", reason: "creates a Jira issue; NOTIFIES the assignee and watchers; no tool can delete it" },
  jira_editJiraIssue: { rule: "jira-edit-issue", action: "prompt", reason: "edits Jira issue fields; NOTIFIES watchers" },
  jira_addCommentToJiraIssue: { rule: "jira-comment", action: "prompt", reason: "adds a Jira comment, or overwrites one when commentId is set; NOTIFIES watchers and @mentions" },
  jira_transitionJiraIssue: { rule: "jira-transition", action: "prompt", reason: "changes Jira issue status; NOTIFIES watchers and can fire workflow automation" },
  jira_addWorklogToJiraIssue: { rule: "jira-worklog", action: "prompt", reason: "logs work time on a Jira issue, or overwrites a worklog when worklogId is set" },
  jira_createIssueLink: { rule: "jira-issue-link", action: "prompt", reason: "links two Jira issues; visible on both" },
  jira_createConfluencePage: { rule: "confluence-create-page", action: "prompt", reason: "publishes a Confluence page or blog post visible to others" },
  jira_updateConfluencePage: { rule: "confluence-update-page", action: "prompt", reason: "overwrites a Confluence page (old version kept in page history)" },
  jira_createConfluenceFooterComment: { rule: "confluence-comment", action: "prompt", reason: "posts a Confluence comment; NOTIFIES page watchers" },
  jira_createConfluenceInlineComment: { rule: "confluence-comment", action: "prompt", reason: "posts an inline Confluence comment; NOTIFIES page watchers" },

  // firehydrant
  "firehydrant_create-incident": { rule: "firehydrant-create-incident", action: "prompt", reason: "opens a FireHydrant incident: PAGES and NOTIFIES responders and starts incident workflows; IRREVERSIBLE" },
  "firehydrant_update-retrospective-field": { rule: "firehydrant-retro", action: "prompt", reason: "overwrites a field in a shared FireHydrant retrospective" },

  // gcp-devknowledge
  "gcp-devknowledge_answer_query": {
    rule: "devknowledge-answer",
    action: "deny",
    reason: "answer_query returns an AI summary, not the source. Use gcp-devknowledge_search_documents to find the docs, "
      + "then gcp-devknowledge_get_documents on the result names to get the full content, and quote it.",
  },

  // gcp-gke
  "gcp-gke_get_k8s_resource": SECRET,
  "gcp-gke_describe_k8s_resource": SECRET,
  "gcp-gke_create_cluster": { rule: "gke-cluster", action: "prompt", reason: "creates a billable GKE cluster" },
  "gcp-gke_update_cluster": { rule: "gke-cluster", action: "prompt", reason: "changes a GKE cluster; some updates recreate nodes" },
  "gcp-gke_cancel_operation": { rule: "gke-operation", action: "prompt", reason: "cancels an in-flight GKE operation; can leave an upgrade or resize half-done" },
  "gcp-gke_create_node_pool": { rule: "gke-node-pool", action: "prompt", reason: "creates a billable GKE node pool" },
  "gcp-gke_update_node_pool": { rule: "gke-node-pool", action: "prompt", reason: "changes a GKE node pool; some updates recreate nodes" },
  "gcp-gke_apply_k8s_manifest": { rule: "gke-k8s-write", action: "prompt", reason: "server-side applies a manifest to a live cluster" },
  "gcp-gke_patch_k8s_resource": { rule: "gke-k8s-write", action: "prompt", reason: "patches a live Kubernetes resource" },
  "gcp-gke_delete_k8s_resource": { rule: "gke-k8s-delete", action: "prompt", reason: "deletes a Kubernetes resource; IRREVERSIBLE" },

  // gcp-firestore
  "gcp-firestore_delete_database": FIRESTORE_DELETE,
  "gcp-firestore_delete_backup": FIRESTORE_DELETE,
  "gcp-firestore_add_document": { rule: "firestore-write", action: "prompt", reason: "writes a Firestore document" },
  "gcp-firestore_update_document": { rule: "firestore-write", action: "prompt", reason: "overwrites a Firestore document" },
  "gcp-firestore_delete_document": { rule: "firestore-delete", action: "prompt", reason: "deletes a Firestore document; IRREVERSIBLE" },
  "gcp-firestore_create_database": { rule: "firestore-database", action: "prompt", reason: "creates a billable Firestore database" },
  "gcp-firestore_update_database": { rule: "firestore-database", action: "prompt", reason: "changes Firestore database config" },
  "gcp-firestore_create_index": { rule: "firestore-index", action: "prompt", reason: "creates a Firestore composite index" },
  "gcp-firestore_delete_index": { rule: "firestore-delete", action: "prompt", reason: "deletes a Firestore index; queries that need it fail; IRREVERSIBLE" },
  "gcp-firestore_create_backup_schedule": { rule: "firestore-backup-schedule", action: "prompt", reason: "creates a Firestore backup schedule" },
  "gcp-firestore_update_backup_schedule": { rule: "firestore-backup-schedule", action: "prompt", reason: "changes a Firestore backup schedule" },
  "gcp-firestore_delete_backup_schedule": { rule: "firestore-delete", action: "prompt", reason: "deletes a Firestore backup schedule; backups stop" },

  // kubernetes
  kubernetes_configuration_view: {
    rule: "k8s-kubeconfig",
    action: "deny",
    reason: "Kubeconfig contents never go into model context. Use kubernetes_configuration_contexts_list to see context names and server URLs.",
  },
  kubernetes_resources_get: SECRET,
  kubernetes_resources_list: SECRET,
  kubernetes_pods_exec: { rule: "k8s-exec", action: "prompt", reason: "runs an arbitrary command inside a pod" },
  kubernetes_pods_run: { rule: "k8s-write", action: "prompt", reason: "starts a pod in the cluster" },
  kubernetes_resources_create_or_update: { rule: "k8s-write", action: "prompt", reason: "server-side applies a manifest; fields it omits are removed" },
  kubernetes_resources_scale: { rule: "k8s-write", action: "prompt", reason: "reads or CHANGES replica count" },
  kubernetes_pods_delete: { rule: "k8s-delete", action: "prompt", reason: "deletes a pod; IRREVERSIBLE" },
  kubernetes_resources_delete: { rule: "k8s-delete", action: "prompt", reason: "deletes a Kubernetes resource; IRREVERSIBLE" },

  // obsidian-mcp
  "obsidian-mcp_obsidian_get_daily_note": DAILY,
  "obsidian-mcp_obsidian_append_daily_log": DAILY,
  // Edits to one note pass silently: 136 prompts in the log, every one approved. Only a
  // move stays a prompt, since it rewrites links in other notes.
  "obsidian-mcp_obsidian_move_note": { rule: "obsidian-write", action: "prompt", reason: "moves or renames a note and rewrites links to it in other notes" },
};

// The adapter treats `-`, `.` and `_` alike and also accepts `mcp__<server>__<tool>`.
const toolKey = (s) => String(s ?? "").toLowerCase().replace(/^mcp__(.+?)__/, "$1_").replace(/[-.]/g, "_");
const STRICTNESS = { allow: 0, prompt: 1, deny: 2 };

// The policy for a tool name as an agent wrote it and its args, or null. A bare name (`chat`) is
// matched by its `server`, or with no server against every entry, as the adapter resolves it across
// servers; when that matches more than one server's tool the strictest action wins.
export function mcpPolicy(tool, server, bare = true, args = {}) {
  const key = toolKey(tool);
  const names = (want) => Object.keys(MCP_POLICY).filter((k) => want(toolKey(k)));
  let candidates = names((k) => k === key);
  if (!candidates.length && server) candidates = names((k) => k === `${toolKey(server)}_${key}`);
  else if (!candidates.length && bare) candidates = names((k) => k.endsWith(`_${key}`));
  const applies = candidates.filter((k) => !MCP_POLICY[k].match || MCP_POLICY[k].match(args));
  const name = applies.sort((a, b) => STRICTNESS[MCP_POLICY[b].action] - STRICTNESS[MCP_POLICY[a].action])[0];
  return name ? { tool: name, ...MCP_POLICY[name] } : null;
}

function mcpArgs(args) {
  if (typeof args !== "string") return args ?? {};
  try { return JSON.parse(args); } catch { return { raw: args }; }
}

const SCHEMA_VERSION = 2;
const USER_MESSAGE_MAX = 500;
const RECENT_CALLS = 10;

const emptyLogContext = () => ({
  user_message: "",
  unanswered_question: false,
  turn_tool_calls: [],
  similar_calls_last_10: 0,
});

function appendLog(entry) {
  mkdirSync(dirname(LOG), { recursive: true });
  appendFileSync(LOG, JSON.stringify({
    timestamp: new Date().toISOString(),
    schema_version: SCHEMA_VERSION,
    context: emptyLogContext(),
    ...entry,
  }) + "\n");
}

function userText(entry) {
  const c = entry.message.content;
  return typeof c === "string" ? c : c.filter((b) => b.type === "text").map((b) => b.text).join("\n");
}

function lastUserMessage(ctx) {
  let latest = null;
  for (const e of ctx.sessionManager.getBranch()) {
    if (e.type === "message" && e.message.role === "user" && (!latest || e.timestamp >= latest.timestamp)) latest = e;
  }
  return latest ? userText(latest) : "";
}

// A completed text-only response answers the question; narration beside a tool call does not.
export function unansweredQuestion(branch, text) {
  const plain = String(text ?? "").replace(/```[\s\S]*?```/g, " ").replace(/`[^`\n]*`/g, " ").trim();
  const question = /\?(?:\s|$)/.test(plain)
    || /^(?:who|what|when|where|why|how|can|could|would|should|is|are|am|do|does|did|will)\b/i.test(plain);
  if (!question) return false;
  let latestUser = -1;
  for (let i = 0; i < branch.length; i++) {
    const e = branch[i];
    if (e.type === "message" && e.message.role === "user") latestUser = i;
  }
  return !branch.slice(latestUser + 1).some((e) => {
    if (e.type !== "message" || e.message.role !== "assistant" || e.message.stopReason !== "stop") return false;
    const blocks = Array.isArray(e.message.content) ? e.message.content : [];
    return !blocks.some((b) => b.type === "toolCall")
      && blocks.some((b) => b.type === "text" && b.text.trim());
  });
}

// For bash, the first real command plus its subcommand. A proxied MCP call's family is the target tool.
export function commandFamily(tool, input) {
  if (tool === "mcp" && input?.tool) return String(input.tool);
  if (tool !== "bash") return null;
  return parse(String(input?.command ?? "")).map((p) => family(p[0])).find(Boolean) ?? null;
}

function trackedCall(tool, args) {
  return { tool, command_family: commandFamily(tool, args) };
}

const sameFamily = (a, b) => a.tool === b.tool && a.command_family === b.command_family;

// Top-level calls come from assistant blocks; nested calls only appear on their parent's result.
function branchCalls(branch, activeToolCallId) {
  const calls = [];
  for (const e of branch) {
    if (e.type !== "message") continue;
    if (e.message.role === "assistant" && Array.isArray(e.message.content)) {
      // On the first call after a reload, the current batch is visible but has not run yet.
      if (e.message.content.some((b) => b.type === "toolCall" && b.id === activeToolCallId)) continue;
      for (const b of e.message.content) {
        if (b.type === "toolCall") calls.push(trackedCall(b.name, b.arguments));
      }
    } else if (e.message.role === "toolResult") {
      for (const call of e.message.nestedCalls?.calls ?? []) calls.push(trackedCall(call.name, call.arguments));
    }
  }
  return calls;
}

// A turn is the work since the latest user message, including all model responses in that run.
function currentTurnCalls(branch, activeToolCallId) {
  let latestUser = -1;
  for (let i = 0; i < branch.length; i++) {
    const e = branch[i];
    if (e.type === "message" && e.message.role === "user") latestUser = i;
  }
  return branchCalls(branch.slice(latestUser + 1), activeToolCallId);
}

function captureCallContext(ctx, tool, input, toolCallId, histories, turns) {
  const sid = ctx.sessionManager.getSessionId();
  const branch = ctx.sessionManager.getBranch();
  if (!histories.has(sid)) {
    histories.set(sid, branchCalls(branch, toolCallId).slice(-RECENT_CALLS));
    turns.set(sid, currentTurnCalls(branch, toolCallId));
  }
  if (!turns.has(sid)) turns.set(sid, []);
  const history = histories.get(sid);
  const turn = turns.get(sid);
  const current = trackedCall(tool, input);
  const message = lastUserMessage(ctx);
  const context = {
    user_message: message.slice(0, USER_MESSAGE_MAX),
    unanswered_question: unansweredQuestion(branch, message),
    turn_tool_calls: [...turn],
    similar_calls_last_10: history.filter((call) => sameFamily(call, current)).length,
  };
  turn.push(current);
  histories.set(sid, [...history, current].slice(-RECENT_CALLS));
  return context;
}

const AGENT_MESSAGE_MAX = 1000;

// The text the assistant wrote in the same message as this tool call, last 1,000 characters,
// or null when that message has none. Calls made by another tool (a codemode script) never appear
// in the transcript, so they are matched through their parent call.
export function agentMessage(branch, toolCallId, parentToolCallId) {
  const id = parentToolCallId ?? toolCallId;
  for (const e of branch) {
    if (e.type !== "message" || e.message.role !== "assistant" || !Array.isArray(e.message.content)) continue;
    const blocks = e.message.content;
    if (!blocks.some((b) => b.type === "toolCall" && b.id === id)) continue;
    const text = blocks.filter((b) => b.type === "text").map((b) => b.text).join("\n").trim();
    return text ? text.slice(-AGENT_MESSAGE_MAX) : null;
  }
  return null;
}

// The decision model (judge.ts) answers before any dialog: allow runs the call without asking,
// anything else shows the dialog as before. It needs pi's polaris provider, so it only runs on
// the work Mac; elsewhere it returns null and every dialog shows. Never throws.
export const JUDGE_MODEL = { provider: "polaris", id: "anthropic.Claude.Haiku" };
// turnCalls is pi-guard's own count of top-level calls since the user's message. extraCalls are the
// calls the running script already made: the transcript shows them only once the script ends.
// pending are messages the user sent that pi has not put in the transcript yet: the newest words count.
async function askJudge(ctx, { rule, reason, tool, args, toolCallId, parentToolCallId, turnCalls = 0, extraCalls = [], pending = [] }) {
  try {
    const model = ctx?.modelRegistry?.find?.(JUDGE_MODEL.provider, JUDGE_MODEL.id);
    if (!model) return null;
    const auth = await ctx.modelRegistry.getApiKeyAndHeaders(model);
    if (!auth?.ok || !auth.apiKey) return null;
    const branch = ctx.sessionManager.getBranch();
    const seen = judgeContext(branch, parentToolCallId ?? toolCallId);
    const input = { rule, reason, call: { tool, args }, agentMessage: agentMessage(branch, toolCallId, parentToolCallId),
      ...seen, users: [...seen.users, ...pending].slice(-2), priorCalls: [...seen.priorCalls, ...extraCalls].slice(-60),
      priorTotal: Math.max(seen.priorTotal, turnCalls) + extraCalls.length };
    return await judge(input, messagesModel({ baseUrl: auth.baseUrl ?? model.baseUrl, apiKey: auth.apiKey, headers: auth.headers, model: model.id }));
  } catch (err) {
    return { decision: "ask", reason: `judge failed: ${err?.message ?? err}`, ms: 0 };
  }
}
const judgeNote = (verdict) => (verdict ? `\n\njudge (${verdict.ms} ms): ${verdict.reason}` : "");

// Code searches that codegraph_explore usually answers better. A search counts only as the first
// stage of a pipeline, so `ps | grep x` filtering another command's output does not.
const SEARCHERS = new Set(["grep", "rg", "find", "fd", "ag"]);
export const CODEGRAPH_NUDGE = 'Indexed repo: mcp__codegraph__codegraph_explore({ query: "<symbol or question>" }) returns source + callers in one call. Prefer it for code questions.';

export function codeSearch(toolName, input) {
  if (toolName === "grep" || toolName === "find") return true;
  if (toolName !== "bash") return false;
  return parse(String(input?.command ?? "")).some((pipeline) => {
    let t = strip(pipeline[0] ?? []);
    if (base(t[0] ?? "") === "rtk") t = t.slice(1);
    return SEARCHERS.has(base(t[0] ?? ""));
  });
}

// True when the git repo holding dir has a .codegraph/ index at its root. ~/.codegraph is
// codegraph's own state dir, so only the repo root counts, not any parent.
export function indexedRepo(dir) {
  for (let d = dir; d && d !== dirname(d); d = dirname(d)) {
    if (existsSync(join(d, ".git"))) return existsSync(join(d, ".codegraph"));
  }
  return false;
}

export default function (pi: ExtensionAPI) {
  const profile = factoryProfile(process.env);
  const loopLimit = profile ? FACTORY_LOOP_LIMIT : LOOP_LIMIT;
  // Per-session run of identical command families; edits and writes count as progress.
  const runs = new Map();
  // Logging-only call history: ten recent calls per session, plus calls since the latest user message.
  const histories = new Map();
  const turnCalls = new Map();
  // The latest tool call, for MCP calls that reach only the adapter's approval event (no ctx there).
  let last = null;
  // MCP calls let through on a yes here, keyed by tool and exact arguments, so the adapter's
  // approval event for that same call doesn't ask again and a different call still does.
  const approved = new Map();
  const receipt = (tool, args) => `${tool}\0${canonical(args ?? {})}`;
  // Per-session ghGrant keys the user said yes to for the rest of the session.
  const grants = new Map();
  // Per-session state: normal, denied or stopped (see nextState).
  const states = new Map();
  const stateOf = (sid) => states.get(sid) ?? "normal";
  // Bumped by every message from the user and every state change (a no, a stop, a resume): a judge
  // verdict reached before the bump is stale.
  const epochs = new Map();
  const epochOf = (sid) => epochs.get(sid) ?? 0;
  const bump = (sid) => epochs.set(sid, epochOf(sid) + 1);
  // MCP calls scripts made since the user's last message, per session. One list for all scripts:
  // the approval event does not say which script sent a call, and counting too many only asks more.
  const scriptCalls = new Map();
  const scriptBatch = (sid) => scriptCalls.get(sid) ?? [];
  // Messages the user sent that may not be in the transcript yet (pi queues a message typed
  // mid-run): session -> [{ text, at }]. Each user entry written after a message was typed clears
  // one: the one with the same text, else the oldest (a skill or template expands the text).
  // pi delivers in order, so a match also clears everything typed before it: those messages were
  // delivered already or withdrawn, and a withdrawn one must not reach the judge.
  const pendingInput = new Map();
  const consumed = new Map();
  function undelivered(sid, branch) {
    const used = consumed.get(sid) ?? new Set();
    consumed.set(sid, used);
    const left = [...(pendingInput.get(sid) ?? [])];
    branch.forEach((e, idx) => {
      const key = e.id ?? `#${idx}`;
      if (e.type !== "message" || e.message.role !== "user" || used.has(key)) return;
      const at = new Date(e.timestamp).getTime();
      const text = userText(e).trim();
      let i = left.findIndex((p) => at >= p.at && text === p.text);
      if (i < 0) i = left.findIndex((p) => at >= p.at);
      if (i >= 0) { left.splice(0, i + 1); used.add(key); }
    });
    pendingInput.set(sid, left);
    return left.map((p) => p.text);
  }
  function setState(sid, state, ctx, persist = true) {
    if (stateOf(sid) === state) return;
    states.set(sid, state);
    bump(sid);
    if (persist) pi.appendEntry?.("pi-guard-state", { state });
    if (ctx?.hasUI) ctx.ui.setStatus?.("pi-guard", state === "stopped" ? "GUARD: stopped (/guard resume)"
      : state === "denied" ? "GUARD: frozen until your next message" : undefined);
  }
  const STOPPED = "Blocked by pi-guard: the user said stop. Make no tool calls at all, reads and memory writes included, "
    + "until the user runs /guard resume. Reply in text only.";
  const RESUMED = "The user ran /guard resume: tool calls are allowed again. Carry on with the user's last message.";
  const FROZEN = "Denied by pi-guard: the user said no to the last request. Do not retry it or try another way; "
    + "wait for the user's next message.";

  // The judge's verdict, or ask when the user spoke or answered while it decided: an allow
  // reached on the old conversation does not count.
  // since: the epoch when the call arrived, for calls the adapter hands over later.
  async function judgeNow(sid, ctx, args, since = epochOf(sid)) {
    const epoch = since;
    let pending = [];
    try { pending = undelivered(sid, ctx.sessionManager.getBranch()); } catch { /* none */ }
    const verdict = await askJudge(ctx, { ...args, pending });
    if (verdict?.decision === "allow" && epochOf(sid) !== epoch) {
      return { decision: "ask", reason: "judge said allow, but the user acted while it decided", ms: verdict.ms };
    }
    return verdict;
  }
  const lateState = (sid) => (stateOf(sid) === "stopped" ? STOPPED : stateOf(sid) === "denied" ? FROZEN : null);

  // Applies an MCP_POLICY entry and logs it. Returns [answer, reason], answer "allow" or "deny".
  async function decideMcp(policy, call, ctx, entry) {
    if (policy.action === "allow") return ["allow"];
    let answer, reason, verdict = null, prompted = false;
    if (policy.action === "deny") [answer, reason] = ["deny", policy.reason];
    else if (lateState(entry.session_id)) [answer, reason] = ["deny", lateState(entry.session_id)];
    else if (!ctx?.hasUI) [answer, reason] = ["deny", "Denied by pi-guard: this MCP call needs confirmation and no UI is available."];
    else if ((verdict = await judgeNow(entry.session_id, ctx, { rule: policy.rule, reason: policy.reason, tool: policy.tool, args: call.args,
      toolCallId: call.toolCallId, parentToolCallId: call.parentToolCallId,
      turnCalls: call.turnCalls ?? entry.context?.turn_tool_calls?.length ?? 0, extraCalls: call.extraCalls }, call.epoch))?.decision === "allow") answer = "allow";
    // A stop or a no that came while the judge decided.
    else if (lateState(entry.session_id)) [answer, reason] = ["deny", lateState(entry.session_id)];
    else {
      prompted = true;
      const ok = await ctx.ui.confirm("pi-guard", `${policy.reason ?? policy.rule}\n\n${policy.tool} ${JSON.stringify(call.args)}${judgeNote(verdict)}`);
      [answer, reason] = [ok ? "allow" : "deny", "Denied by user via pi-guard."];
      if (!ok) setState(entry.session_id, nextState(stateOf(entry.session_id), { type: "user-deny" }), ctx);
    }
    try {
      appendLog({
        ...entry,
        context: entry.context ?? emptyLogContext(),
        rules: [policy.rule],
        fingerprint: fingerprint(policy.tool, canonical(call.args)),
        last_user_message: ctx ? lastUserMessage(ctx) : null,
        agent_message: ctx ? agentMessage(ctx.sessionManager.getBranch(), call.toolCallId, call.parentToolCallId) : null,
        mcp: { tool: policy.tool, args: call.args, origin: call.origin },
        ...(verdict && { judge: verdict }),
        answer,
        auto: !prompted,
      });
    } catch (err) {
      return ["deny", `pi-guard could not write ${LOG}: ${err}`];
    }
    return [answer, reason];
  }

  // Backstop for MCP calls pi's tool_call hook never sees (mcpScript, and any direct tool call
  // the hook missed). It can only allow or deny: the agent gets the adapter's own denial text.
  pi.events?.on("pi-mcp-adapter:tool-approval-request", (request) => {
    if (last && stateOf(last.sid) === "stopped") {
      request.claim(() => "deny");
      return;
    }
    // A script's calls never reach tool_call; record each so the judge sees the batch so far.
    const script = request.origin !== "proxy" && request.origin !== "direct";
    const epoch = last?.sid ? epochOf(last.sid) : 0;
    let inflight = [];
    if (script && last?.sid) {
      inflight = [...scriptBatch(last.sid)];
      scriptCalls.set(last.sid, [...inflight, { tool: request.prefixedToolName, args: request.args ?? {} }]);
    }
    const policy = mcpPolicy(request.prefixedToolName, request.serverName, false, request.args ?? {});
    if (!policy || policy.action === "allow") return;
    const key = receipt(policy.tool, request.args);
    const yes = approved.get(key) ?? 0;
    if (yes && (request.origin === "proxy" || request.origin === "direct")) {
      if (yes > 1) approved.set(key, yes - 1); else approved.delete(key);
      request.claim(() => "allow_once");
      return;
    }
    request.claim(async () => {
      const call = { args: request.args ?? {}, origin: request.origin, toolCallId: last?.toolCallId, parentToolCallId: last?.parentToolCallId,
        epoch, ...(script && { turnCalls: turnCalls.get(last?.sid)?.length ?? 0, extraCalls: inflight }) };
      const [answer] = await decideMcp(policy, call, last?.ctx, {
        session_id: last?.sid ?? null, tool: request.prefixedToolName, args: request.args,
        context: last?.context ?? emptyLogContext(),
      });
      return answer === "allow" ? "allow_once" : "deny";
    });
  });

  // A stop survives reload and resume: the newest state entry on this branch wins.
  pi.on("session_start", async (_event, ctx) => {
    const sid = ctx.sessionManager.getSessionId();
    const saved = ctx.sessionManager.getBranch().filter((e) => e.type === "custom" && e.customType === "pi-guard-state").at(-1);
    if (saved?.data?.state) setState(sid, saved.data.state, ctx, false);
  });

  // Every user message starts a new loop window, clears a freeze, or sets a stop.
  pi.on("input", async (event, ctx) => {
    const sid = ctx.sessionManager.getSessionId();
    turnCalls.set(sid, []);
    scriptCalls.delete(sid);
    if (event.source === "extension") return;
    bump(sid);
    const text = String(event.text ?? "").trim();
    if (text) pendingInput.set(sid, [...(pendingInput.get(sid) ?? []), { text, at: Date.now() }].slice(-5));
    runs.delete(sid);
    setState(sid, nextState(stateOf(sid), { type: "input", text: event.text }), ctx);
  });

  pi.registerCommand?.("guard", {
    description: "pi-guard state: /guard status, /guard resume (clears a stop or freeze; after a stop, carries on)",
    handler: async (args, ctx) => {
      const sid = ctx.sessionManager.getSessionId();
      if (String(args ?? "").trim() === "resume") {
        const wasStopped = stateOf(sid) === "stopped";
        setState(sid, nextState(stateOf(sid), { type: "resume" }), ctx);
        // The stopped turn ended in text only; start the next one so the user needn't resend.
        // An extension message skips the input handler, so it can't set the stop again.
        if (wasStopped) pi.sendMessage?.({ customType: "pi-guard", content: RESUMED, display: true }, { triggerTurn: true, deliverAs: "followUp" });
      }
      if (ctx.hasUI) ctx.ui.notify(`pi-guard: ${stateOf(sid)}`, "info");
    },
  });

  pi.on("tool_call", async (event, ctx) => {
    const sid = ctx.sessionManager.getSessionId();
    let context = emptyLogContext();
    // Context is best-effort so a diagnostics problem cannot change the guard's verdict.
    try { context = captureCallContext(ctx, event.toolName, event.input, event.toolCallId, histories, turnCalls); } catch { /* logging only */ }
    last = { sid, ctx, toolCallId: event.toolCallId, parentToolCallId: event.parentToolCallId, context };
    if (stateOf(sid) === "stopped") {
      try {
        appendLog({ session_id: sid, tool: event.toolName, args: event.input, rules: ["stopped"], context, last_user_message: lastUserMessage(ctx), answer: "deny", auto: true });
      } catch { /* blocked either way */ }
      return { block: true, reason: STOPPED };
    }
    if (event.toolName === "edit" || event.toolName === "write") runs.delete(sid);

    // MCP calls through the `mcp` proxy tool, or a direct tool registered under its own name.
    const proxied = event.toolName === "mcp" && event.input?.tool;
    const args = mcpArgs(proxied ? event.input.args : event.input);
    const policy = proxied ? mcpPolicy(event.input.tool, event.input.server, true, args) : mcpPolicy(event.toolName, undefined, false, args);
    if (policy) {
      const call = {
        args, origin: proxied ? "proxy" : "direct",
        toolCallId: event.toolCallId, parentToolCallId: event.parentToolCallId,
        extraCalls: event.parentToolCallId ? scriptBatch(sid) : [],
      };
      const [answer, reason] = await decideMcp(policy, call, ctx, { session_id: sid, tool: event.toolName, args: event.input, context });
      if (answer === "deny") return { block: true, reason };
      if (policy.action === "prompt") {
        const key = receipt(policy.tool, args);
        approved.set(key, (approved.get(key) ?? 0) + 1);
      }
      return;
    }
    // pi-background-tasks' bg_run spawns its command itself, so it gets the same rules as bash.
    if (event.toolName !== "bash" && event.toolName !== "bg_run") return;

    const command = String(event.input.command ?? "");
    const parsed = parse(command);
    const stages = parsed.flat();
    let hits = stages.flatMap(check);
    const requests = mcpBypass(command);
    if (requests.length) hits.push(["mcp-bypass", "direct call to an API that has an MCP server"]);
    // A heredoc it can't read for sure may hide commands, so ask, and run the raw rules too.
    // The tokenizer doesn't look inside "$(...)"; there a heredoc shows as `<<WORD` ending its line.
    if (parsed.heredoc || /(^|[^<])<<-?[ \t]*(['"]?)[A-Za-z_][\w.-]*\2[ \t]*(\)[ \t]*)?\n/.test(command)) hits.push(["heredoc", "heredoc (<<EOF)"]);
    else if (parsed.unsafe) hits.push(["heredoc-unclear", "heredoc pi-guard can't parse (no closing line, or `<<` near `((`)"]);
    if (parsed.unsafe || stages.some((s) => isNested(s, command)) || NESTED.test(command)) {
      for (const [name, why, re] of RAW_RULES) {
        if (re.test(command) && !hits.some(([n]) => n === name)) hits.push([name, why]);
      }
    }

    const first = parse(command).map((p) => family(p[0])).find(Boolean);
    const run = runs.get(sid) ?? { key: null, count: 0, cmds: [] };
    if (first) {
      if (first === run.key) run.count++;
      else { run.key = first; run.count = 1; run.cmds = []; }
      run.cmds = [...run.cmds, command.replace(/\s+/g, " ").trim().slice(0, 200)].slice(-(loopLimit + 1));
      runs.set(sid, run);
    }
    const looping = first && run.count > loopLimit && !readOnly(command);
    if (looping) {
      hits.push(["loop", `"${first}" ran ${run.count - 1} times in a row since your last message:\n`
        + run.cmds.slice(0, -1).map((c) => `  ${c}`).join("\n")]);
    }
    // A push or GitHub write chained with other commands hides in the prompt, so it must run alone.
    // `cd` and other NOISE (export, true, ...) don't count as another command.
    const chained = stages.filter((s) => { const t = strip(s); return t.length && !NOISE.has(base(t[0])); }).length > 1;
    const compound = chained && hits.some(([n]) => n === "git-push" || n === "gh-write");
    if (compound) hits.push(["outbound-compound", "git push or gh write chained with other commands"]);
    // Likewise any git command that changes state (every git-* rule): one per call, never chained.
    const gitCompound = chained && !compound && hits.some(([n]) => n.startsWith("git-"));
    if (gitCompound) hits.push(["git-compound", "git command that changes state chained with other commands"]);
    const found = shadowRules(command);
    for (const hit of found) if (LIVE_ASK.has(hit[0]) || hit[0] === "narration") hits.push(hit);
    const shadow = found.map(([name]) => name).filter((n) => !LIVE_ASK.has(n) && n !== "narration");
    const print = fingerprint(ctx.cwd ?? "", command.replace(/\s+/g, " ").trim());
    const standing = factoryFilter(profile, hits, stages, ctx.cwd ?? "");
    const waived = hits.filter(([name]) => !standing.includes(name)).map(() => "factory-rm");
    hits = hits.filter(([name]) => standing.includes(name));
    if (!hits.length) {
      if (waived.length) {
        try {
          appendLog({
            session_id: sid, tool: event.toolName, args: event.input, rules: [...new Set(waived)],
            ...(shadow.length && { shadow_rules: shadow }), fingerprint: print,
            context, last_user_message: lastUserMessage(ctx), answer: "allow", auto: true,
          });
        } catch (err) {
          return { block: true, reason: `pi-guard could not write ${LOG}: ${err}` };
        }
        return;
      }
      if (shadow.length) {
        try {
          appendLog({
            session_id: sid, tool: event.toolName, args: event.input, rules: shadow, shadow: true, fingerprint: print,
            context, last_user_message: lastUserMessage(ctx), answer: "allow", auto: true,
          });
        } catch { /* measurement only: never blocks */ }
      }
      return;
    }

    const rules = hits.map(([name]) => name);
    // Only a call whose sole reasons to ask are the gh write itself (and its repetition) can be granted.
    const grant = rules.every((n) => n === "gh-write" || n === "loop") ? ghGrant(command) : null;
    const granted = grant && grants.get(sid)?.has(grant.key);
    const noVerify = rules.includes("git-no-verify");
    const noSign = rules.includes("git-no-sign");
    const amend = rules.includes("git-amend");
    // Only the two dialog branches set this; every other answer is automatic.
    let answer, reason, prompted = false, verdict = null;
    if (noVerify) {
      answer = "deny";
      reason = "Denied by pi-guard: skipping hooks (--no-verify, commit -n, SKIP=, core.hooksPath) is never allowed. Fix what the hook reports, or stop and tell the user.";
    } else if (noSign) {
      answer = "deny";
      reason = "Denied by pi-guard: bypassing commit signing (--no-gpg-sign, gpgsign=false) is never allowed. If signing failed, the key is probably locked: tell the user to unlock it, then retry the same command.";
    } else if (amend) {
      answer = "deny";
      reason = "Denied by pi-guard: never amend commits. Make a new commit instead.";
    } else if (rules.includes("git-history")) {
      answer = "deny";
      reason = GIT_HISTORY_DENY;
    } else if (rules.includes("heredoc")) {
      answer = "deny";
      reason = HEREDOC_DENY;
    } else if (compound) {
      answer = "deny";
      reason = "Denied by pi-guard: git push and gh commands that write to GitHub must each run as its own command, "
        + "with nothing chained before or after it (no &&, ;, |, heredoc or $(...) other than the gh --body). "
        + "Run the other commands in a separate call first, then the push or gh command alone so the user sees "
        + "exactly what they are approving. Write a long PR body to a file first and pass --body-file.";
    } else if (gitCompound) {
      answer = "deny";
      reason = "Denied by pi-guard: a git command that changes state (commit, checkout, rebase, reset, merge, "
        + "restore, ...) must run as its own command, one git command per call, with nothing chained before "
        + "or after it (no &&, ;, |, || or $(...)). Split this into separate calls, one at a time.";
    } else if (requests.length) {
      answer = "deny";
      reason = [...new Set(requests.map((r) => r.server))].map(bypassReason).join("\n\n");
    } else if (rules.includes("narration")) {
      answer = "deny";
      reason = NARRATION;
    } else if (stateOf(sid) === "denied") {
      answer = "deny";
      reason = FROZEN;
    } else if (granted) {
      answer = "allow";
    } else if (!ctx.hasUI) {
      answer = "deny";
      reason = "Denied by pi-guard: this command needs confirmation and no UI is available.";
    } else if ((verdict = await judgeNow(sid, ctx, { rule: rules.join(", "), reason: hits.map(([, why]) => why).join("; "),
      tool: event.toolName, args: event.input, toolCallId: event.toolCallId, parentToolCallId: event.parentToolCallId,
      turnCalls: context.turn_tool_calls?.length ?? 0,
      extraCalls: event.parentToolCallId ? scriptBatch(sid) : [] }))?.decision === "allow") {
      answer = "allow";
    } else if (lateState(sid)) {
      // A stop or a no that came while the judge decided.
      answer = "deny";
      reason = lateState(sid);
    } else if (grant) {
      const yes = "Yes", always = `Yes, and allow ${grant.label} for the rest of this session`;
      prompted = true;
      const pick = await ctx.ui.select(`pi-guard: ${hits.map(([, why]) => why).join("; ")}\n\n${command}${judgeNote(verdict)}`, [yes, always, "No"]);
      answer = pick === yes || pick === always ? "allow" : "deny";
      reason = "Denied by user via pi-guard.";
      if (pick === always) grants.set(sid, (grants.get(sid) ?? new Set()).add(grant.key));
      if (answer === "deny") setState(sid, nextState(stateOf(sid), { type: "user-deny" }), ctx);
    } else {
      prompted = true;
      const ok = await ctx.ui.confirm("pi-guard", `${hits.map(([, why]) => why).join("; ")}\n\n${command}${judgeNote(verdict)}`);
      answer = ok ? "allow" : "deny";
      reason = "Denied by user via pi-guard.";
      if (!ok) setState(sid, nextState(stateOf(sid), { type: "user-deny" }), ctx);
    }
    // A denied loop keeps its count so the retry asks again; an allowed one starts a new window.
    if (looping && answer === "allow") run.count = 0;

    try {
      appendLog({
        session_id: sid,
        tool: event.toolName,
        args: event.input,
        rules,
        ...(shadow.length && { shadow_rules: shadow }),
        fingerprint: print,
        context,
        last_user_message: lastUserMessage(ctx),
        agent_message: agentMessage(ctx.sessionManager.getBranch(), event.toolCallId, event.parentToolCallId),
        ...(requests.length && { requests: requests.map(({ host, path, method }) => ({ host, path, method })) }),
        ...(grants.get(sid)?.has(grant?.key) && { grant: grant.key }),
        ...(verdict && { judge: verdict }),
        answer,
        auto: !prompted,
      });
    } catch (err) {
      // Failing closed beats running an unlogged call.
      return { block: true, reason: `pi-guard could not write ${LOG}: ${err}` };
    }

    if (answer === "deny") return { block: true, reason };
  });

  // Nudge, never block: the search result goes through with a pointer to codegraph appended.
  pi.on("tool_result", async (event, ctx) => {
    if (!codeSearch(event.toolName, event.input) || !indexedRepo(ctx.cwd)) return;
    return { content: [...(event.content ?? []), { type: "text", text: CODEGRAPH_NUDGE }] };
  });
}
