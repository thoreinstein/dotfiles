---
name: docs-review
description: Check the repo's own docs against the branch's changes before the PR, and fix what the change made wrong so the fixes ship in the same PR. Use when I say "docs review", "check the docs", "are the docs still right", or after ticket-implement finishes.
---

# docs-review

Workflow: ticket-plan → plan-review (fresh session) → ticket-implement → **docs-review** → ticket-pr → pr-comments → wrap-up → compound

Make the repo's docs true for the change on this branch, before the PR opens. Repo docs only; it doesn't touch vault notes, engram or the ticket note.

## 1. What changed

- Base and range: `git merge-base HEAD origin/HEAD`, then `git log --oneline <base>..HEAD`, `git diff --stat <base>..HEAD`, plus uncommitted changes (`git status --short`, `git diff`).
- Read the diffs. Note each behaviour change a reader of the docs would trip on: a command, flag, path, setting, variable, default, input/output, module interface, or a step in a documented procedure.

## 2. Find the docs that describe it

- README files at the root and in each changed directory, AGENTS.md, CLAUDE.md, `docs/`, and module/package docs next to changed code (e.g. a module's README or variables table).
- Search them for each changed name, path or command. A doc that mentions it and now says something false is a finding. A new user-facing behaviour with no doc at all is a finding only if a neighbouring doc documents things of the same kind.

## 3. Walk the findings

One at a time: the file:line, what it says now, what the code does, and the proposed edit. Wait. Apply only the ones I accept, matching the doc's voice and format. Change only what the diff made stale; don't rewrite or tidy around it.

A doc owned outside this repo (a wiki, Confluence, another repo) is not edited: list it as a follow-up.

## 4. Report

- **Fixed:** each doc edited, one line each.
- **Follow-ups:** docs outside the repo, and findings I declined.
- Next: commit when I say, then `ticket-pr`. Don't start either.

If nothing is stale, say so in one line and suggest `ticket-pr`.

## Never

- No code or config changes. If a doc can only be made true by changing code, say so.
- No git state changes without my approval in this conversation.
- No Python. Bash + jq for any local scripting.
