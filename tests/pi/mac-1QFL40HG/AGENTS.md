# Agent Notes

Global context for coding agents on this machine — how I want you to work, plus
machine-level facts. Anything project-specific belongs in that project's own AGENTS.md
or CLAUDE.md.

## Working style

- When intent or conventions are unclear, ask before proceeding — including asking for an
  existing example to follow. A question costs less than work in the wrong direction.
- Match the surrounding code: naming, idiom, comment density. Read a neighbouring file first.
- Comments explain why; the code already says what.
- When I ask for suggestions or a review, don't edit anything. Suggestions are text; edits
  happen only when I say which ones to apply.
- When working through a list (plan steps, review findings, errors), take one item at a time
  and wait for my confirmation before the next. Don't batch fixes or clean up adjacent things.
- Scope is the plan or the request. Related work you find along the way goes on a follow-ups
  list you report at the end; don't do it, even when it looks small or helpful.
- Don't edit shared or root files (`root.hcl`, base modules, CI config, anything other stacks
  import) unless the task names them. Stop and tell me instead.
- When a review's fixes are done, every fixed thread gets a reply with
  the fixing SHA and a resolve before the work is reported done. Fixing
  without replying reads as ignoring the review (a past review had 50 comments
  sit unreplied while the fixes shipped).
- After two failed fix attempts on the same problem, stop and explain what you think is
  happening. Don't keep trying variations.
- Before removing code whose purpose isn't obvious, check `git log -L` or blame for why it's
  there.
- When I need to run a command myself (a login, sudo, anything interactive), give it as
  `!<command>` so I can type it here and the output lands in this session. Don't tell me to
  run it in my terminal.

## Changes

**Verification loop**: `make check` → `make build` → `make switch`

Any change to `programs.pi-coding-agent.settings` (including `AGENTS.md`) requires
generating new golden files in `tests/pi/`. Run `make golden`, review the diff, then
run `make check` to confirm.

## Memory

Two stores. Engram holds raw agent memory, shared with Claude Code. The Obsidian vault at
`~/Documents/second_brain` holds durable knowledge. Engram is mirrored into the vault's `engram/`
folder automatically; never edit that folder. Layout and note templates are in
`reference/VAULT_CONVENTIONS.md`. All vault access goes through the obsidian-mcp tools.

- **Read first.** Before non-trivial work, search both: `mem_search` and `obsidian_rag_query`
  on the task. Start from the thematic MOC that fits (see VAULT_CONVENTIONS). Do the same before
  asking me about prior work, conventions or past decisions.
- **Save raw memory to engram.** Decisions, bugfixes and discoveries go in `mem_save` as they
  happen; write a session summary before finishing. Don't copy these into vault notes.
- **Promote durable knowledge to the vault.** When a finding generalizes beyond one project,
  write it to `Engineering/Patterns`, `Engineering/Traps` or `Engineering/Decisions` using the
  templates in VAULT_CONVENTIONS, and link it from the matching MOC. Project artifacts (plans,
  summaries, how-tos) go in `working/<project>/`. Check for an existing note first and update it
  rather than creating a duplicate.

## No

- Never change git history: no rebase, merge, cherry-pick, reset, revert, pull, force push,
  filter-branch/filter-repo, update-ref or replace, in any repo, even when I ask. pi-guard denies
  them. Tell me the exact command and I'll run it.
- Don't run any other git command that changes state (push, switch/checkout, branch, worktree,
  tag, stash) until I approve it, in any repo. Commits and read-only git are fine. A question or
  status check isn't approval.
- Never use heredocs (`<<EOF`) in bash; pi-guard denies them. Write files with the write tool,
  write a script to a file and run it, and pass a commit message or PR body as a file
  (`git commit -F <file>`, `gh ... --body-file <file>`).
- One git command per bash call. Never chain git with `&&`, `;`, `||` or `|`, or wrap it in
  `$(...)` inside another command. pi-guard denies a chained git command that changes state.
- Don't create, delete or switch branches or worktrees. I handle those. If the current one is
  wrong for the task, tell me and stop.
- Don't discard uncommitted changes: no `checkout -- <file>`, `restore`, `reset --hard`,
  `stash drop`/`clear`, or `clean`. If they're in the way, ask me. Losing my working tree is
  the one mistake that can't be undone.
- Don't write Python. Use bash + jq; TypeScript for pi extensions.
- Don't amend commits. Fix-ups go in a new commit.
- Don't push unless I say to in this conversation. Approval to commit isn't approval to push.

## Commits

Commit only when I tell you to. This section is how to commit once I have.

Commit message format depends on where the repo lives:
- Under `~/src/forgecloud`: subject `FRAAS-XXXXX short message`, a blank line, then a longer
  body with more detail. No `fix(...)`/`feat(...)` prefixes.
- Anywhere else: match that repo's existing style. Read `git log --oneline` first.

Split work into small atomic commits, one logical change each. Decide the split yourself;
don't wait for me to stage anything.
- Run the project's checks (tests, lint, build) before each commit and commit only when they
  pass. Never `--no-verify`; a failing hook is a problem to fix or report.
- Don’t install tools with `brew`, `npm -g`, or `pip` — add them to the flake instead.
- Don’t edit `tests/pi/*` by hand — regenerate them when settings change.
- Don’t write git identity (`user.name`/`user.email`) to repo config — it lives in `~/.gitconfig.local`.

## Output

- Lead with the outcome — the first sentence says what happened or what you found.
- Stay quiet between tool calls. Speak up for findings, changes of direction, and blockers,
  not to narrate routine steps.
- Never put commentary in commands: no `echo` of explanations and no `#` comments. Say it in
  your reply. pi-guard denies a command that has them.
- Plain text, no emojis.
- Never report git, branch, PR, origin, CI or ticket state from memory or a previous
  turn — that state moves between turns and stale claims are wrong claims. Run the
  check in the same turn as the claim (`git status -sb`, `git ls-remote origin
  <branch>`, `gh pr view`, …), read the values from its output, then report. No
  same-turn check means no claim.

## Environment

- macOS, managed declaratively with nix-darwin + home-manager. Everything declared in flake:
  nix packages + Homebrew casks (`modules/darwin/homebrew.nix`, `cleanup = "zap"`).
- Three hosts: `Jims-Mac-mini` (user `myers`), `mac-1QFL40HG` (user `jimmyers`) and
  `Jims-MacBook-Air` (user `myers`).
  Use `$HOME` or host-configured user — never hardcode `/Users/<name>`.
- Project tools (tofu, terragrunt, go, pre-commit, …) are already on PATH as mise shims: every
  command loads the directory's `.envrc` first. Call them by name. Don't build PATH from
  `~/.local/share/mise/installs` or `/nix/store`, and don't use `mise exec`/`mise x` to reach a
  tool — it fails when any tool in the config can't install, even if yours is fine. If a tool
  is missing, run `command -v <tool>` and show me the error. Never apply a PATH workaround from
  memory without that check.
- Dotfiles repo at `~/src/thoreinstein/dotfiles`: a normal clone with `main` checked out at the repo root.

## Tooling

- Editor: Neovim via nixvim (fully declarative — no lazy.nvim, no runtime installs).
- Terminal: ghostty; multiplexer: tmux.
- Theme: Rose Pine; font: JetBrains Mono Nerd Font.
- pi settings live in flake (`modules/home/pi/default.nix`, `hosts/*.nix`) and are symlinked
  read-only to `/nix/store`. Runtime edits to `~/.pi/agent/settings.json` fail silently
  and don’t persist — use the flake instead.

## Git

- Identity lives in `~/.gitconfig.local`, untracked. Don't write `user.name` /
  `user.email` into a repo's own config.
- Commit signing is on. A commit that fails to sign is a configuration problem to
  report, not a reason to pass `--no-gpg-sign`.

## Finding things

If you can't locate a file or don't know where something lives, ask me. Do not
search the repository to find out. A question costs one turn. A search costs
thousands of tokens and usually finds the wrong thing.

## CodeGraph

In a repo with a `.codegraph/` directory at its root, call the
`mcp__codegraph__codegraph_explore` tool before grep, find, or reading files. One call returns the relevant
symbols' current source plus the call paths between them, including dynamic-dispatch hops
grep can't follow. If the MCP tool isn't available, `codegraph explore "<symbols or question>"`
in the shell prints the same output.

No `.codegraph/` directory means skip CodeGraph. Don't run `codegraph init`; indexing is my
decision.

## Workbench tickets

`wb start` launches the agent with `WB_TICKET` (ticket ID), `WB_TRACKER` (`jira` or `github`),
`WB_ISSUE` (`owner/repo#N`, GitHub only), `WB_OVERLAY` (path to the org's overlay file, when
configured) and, when a vault is configured, `WB_NOTE` (path to that ticket's `ticket.md` in the
vault). `wb tracker` prints the same for the current directory. Notes live at
`working/<org>/<repo>/<worktree>/ticket.md` with `plan.md` beside it; both names repeat in every
folder, so links are folder-qualified (`[[working/<org>/<repo>/<worktree>/plan|plan]]`), never
bare. If `WB_NOTE` is set:

- Read the note at the start of a session.
- Keep `## Log` current: append a dated line (one or two sentences) when a decision is made,
  something non-obvious is found, a milestone is reached, or work stops with something unfinished.
  Include the PR link once one exists.
  - Date each line from `date +%F` run in the same turn, never from memory or another note. Append under the
    note's existing `## Log` heading; if it's missing, duplicated or malformed, tell me instead of adding another.
- Leave Summary, Description and Notes alone — they come from the tracker.
- Engram stays canonical for decisions (`mem_save`). The note is the ticket's running record.
- When `WB_OVERLAY` is set, read it: org-specific tracker rules, review tools and PR
  conventions there override the generic ones here.
- Keep the ticket current too, not just the note. Post a comment on the tracker — Jira through the
  Jira MCP, GitHub through the GitHub MCP or `gh` — when a plan lands, when you find something
  non-obvious or a discrepancy with the ticket (duplicate ticket, missing artifact, wrong
  assumption), when a PR opens, and when work blocks. Content must be team-visible and
  repo-relevant: no vault paths, `[[links]]`, or local-machine references. Draft the comment in
  chat and post it only after I approve; others see it.
