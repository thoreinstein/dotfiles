---
name: wrap-up
description: >-
  Final sweep after review in ticket sessions, before commit elsewhere:
  bring runbooks, docs, memory and the ticket's Log and tracker up to
  date with what changed, then report what is still uncommitted,
  unapplied, out of scope or undone. Use when the user says "wrap up",
  "wrap it up", "anything left?", "anything left to do?", or "update the
  runbooks".
---

# Wrap-up

Workflow (ticket sessions): ticket-plan → plan-review (fresh session) → ticket-implement → docs-review → ticket-pr → pr-comments → **wrap-up** → compound

Close the loop on the change just made, so nothing is left only in this
session. In a ticket session it's the final sweep, after the PR is through
review, and hands off to `compound` (lessons). Elsewhere, such as dotfiles,
it runs before the commit.

Don't commit, push or switch. Edit only docs, runbooks, memory and the
ticket note's Log, never code or config. The only plan edit allowed is
ticking an explicitly deferred Done-when item after the evidence that check
names (PR CI, merge or apply results) is in hand and I confirm, as described
in section 4. Never tick steps or
otherwise edit the plan. If a doc needs a code change to be true, say so instead.

## 1. What changed

- `git status --short` and `git diff --stat`, plus commits not yet pushed:
  `git log --oneline @{u}..` (or `origin/HEAD..` when there's no upstream).
- Ticket session: the change is the branch's pull request. The GitHub MCP
  or `gh` — `gh pr view --json url,state,files,commits` for the current
  branch — gives the files and commits even after a squash merge; add
  anything still uncommitted.
- Read the diffs. Note each behaviour change: a new command, alias, skill,
  setting, rule, file path, or a default that now works differently.

## 2. Runbooks and docs

- **Dotfiles:** the runbooks are `~/Documents/second_brain/reference/runbooks/rb-*.md`,
  indexed in `Runbooks.md`. Find the ones that cover each changed file
  (search them for the path, module or tool name) and update what's stale:
  steps, "Check it worked", "If it breaks", and the `file:line` references
  under "Where it lives" (line numbers move when lines are inserted above
  them). A new feature with no runbook gets a line in the closest one, or
  name the gap if none fits.
- **Other repos:** check README, AGENTS.md, CLAUDE.md and docs/ for anything
  the change made wrong. In a ticket session, don't edit them: those fixes
  belong in the PR (`docs-review` does them before it). List any still
  stale under Left undone as a follow-up.
- Change only what the diff made stale. Don't rewrite or tidy around it.

## 3. Memory

- `mem_search` for this work. `mem_save` each decision, bugfix or gotcha from
  the session that isn't saved yet — or `mem_update` the existing topic —
  with its why. Don't duplicate.

## 4. Ticket

Only when `WB_TICKET` or `WB_NOTE` is set.

- Read the plan (`plan.md` next to `WB_NOTE`) and the ticket note with
  `obsidian_read_note`.
- Compare changed files to the plan, accepted docs-review fixes and
  pr-comments fix commits. Files not named by any of those are out of
  scope. List them; don't revert them.
- Reconcile explicitly deferred **Done when** checks against the evidence
  that check names (PR CI, merge or apply results), covering every
  deployment path named in the plan. Include approved live changes
  recorded in the Log, not just the PR diff. Show the evidence
  and wait for my confirmation before ticking each deferred item with
  `obsidian_replace_section`; cite that evidence in a dated Log line. Never
  tick steps or unmarked Done-when items. Missing, skipped or failed
  evidence stays under Left undone; a merged PR alone does not
  establish ticket completion.
- Unticked steps and unmet **Done when** items go under Left undone.
- Log: if a decision, discrepancy or stopping point from this session isn't
  in `## Log`, append one dated line with `obsidian_insert_at_heading`.
  `ticket-implement` writes the Log as it goes; only fill gaps.
  Flag entries from this session with a wrong date, and any duplicate or malformed Log heading; propose the fix, don't rewrite history.
- Tracker: if the ticket hasn't been told about a discrepancy, a block, or work
  stopping partway, draft a comment per the shared ticket rules and post
  it only after I approve.

## 5. Report

Short lists, empty ones left out:

- **Updated:** each runbook, doc, note or memory touched, one line each.
- **Uncommitted:** files still modified, and unpushed commits.
- **Out of scope:** changed files not named by a plan step, an accepted
  docs-review fix, or a pr-comments fix commit (ticket sessions).
- **Needs applying:** dotfiles changes that need `make switch`, and anything
  that needs a restart or `/reload` after it.
- **Left undone:** unticked plan steps, unmet Done-when items, follow-ups
  and open questions from the session.

In a ticket session, end with one line: `compound` once the PR has merged
(say if the PR state shows it hasn't yet). Don't start it.
