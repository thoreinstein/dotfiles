---
name: ticket-implement
description: Implement a wb-started ticket's plan as written, one step at a time, stopping on any mismatch between the plan and the code. Use when I say "implement the plan", "work the plan", "start on the plan", or "do step N" in a ticket session.
---

# ticket-implement

Workflow: ticket-plan → plan-review (fresh session) → **ticket-implement** → docs-review → ticket-pr → pr-comments → wrap-up → compound

Carry out the plan `ticket-plan` wrote. The plan is the scope: do what it says, in its order, and nothing else. This sits between `plan-review` (before) and `docs-review` (after).

## 1. Load the plan

- If `WB_NOTE` is set, the plan is `plan.md` in the same vault folder. Otherwise derive the folder from the cwd — `working/<org>/<repo>/<worktree>/plan.md`, mirroring the worktree under `~/src` — or ask which plan.
- Read the plan and the ticket note with `obsidian_read_note`. The ticket note's Log records decisions made after the plan was written, and which steps are already done.
- No plan means stop and say so. Don't write one; that's `ticket-plan`.

## 2. Preflight

- `git status -sb`. If the branch is wrong for the ticket, or there are uncommitted changes you didn't make, tell me and stop. Uncommitted changes from a plan step (ticked or not) are a mismatch (section 4): each step should already be its own commit.
- Look in the ticket note's Log for the latest `plan-review:` line. If there is none, or it says `Not ready`, say so and suggest running `plan-review` in a separate session first. Go ahead only if I tell you to.
- If `## Steps` isn't `### N.` subsections with `- [ ] done`, **Change**, **Verify** and **Risk** lines (an older prose plan), stop and suggest `plan-review` to convert it first.
- Once work is under way, a step that no longer matches the code is a mismatch (section 4), not a reason to go back to `plan-review`.
- Tell me which step you'll start with (the first unticked one) and wait. A ticked step whose change isn't in the code, or an unticked one that looks done, is a mismatch (section 4).

## 3. One step at a time

For each `### N.` under `## Steps`, in order:

1. Say in one or two sentences what the step changes and which files.

   If the plan marks the interval after a step as unsafe (config and state
   can disagree until a later step), say so before starting that step:
   name the closing step and the control the plan specifies, and wait for
   my go. While the interval is open, don't end or hand off without
   appending a Log line that names the open interval, the closing step and
   the recovery action.

2. If **Risk** isn't `none`, run its pre-check first, show the result, and wait for my go.
3. Make the change **Change** describes. Match the surrounding code.
4. Run the step's **Verify** exactly as written, plus the repo's fast checks (lint, unit tests) if it has them. Report pass or fail with the shortest decisive output. For `manual — ...`, tell me what to look at and wait for my answer. A failing Verify means the step isn't done.

   If a check fails, read the output you already have and the free baseline
   (the ticket Log, engram, the same check on main's latest CI run). If that
   doesn't show this change caused it, stop: report the failure, what you
   checked, and whether it looks pre-existing, environmental or unclear,
   then ask whether to investigate, use another verification path, or
   leave it. Running any further command to diagnose it counts as widening
   scope. A failed check stays failed until it passes or I accept another
   path (the agent rules' Commits section: no bypassing hooks).

5. Show `git diff --stat`, a short summary, and the commit message(s) you propose (section 5), then wait for my confirmation.
6. On my yes, commit the step as proposed, then tick its box (`- [x] done`) in the plan note with `obsidian_replace_section`. Only then move to the next step.

## 4. When the plan and the code disagree

Stop. Don't improvise a workaround or quietly widen the step. Say what the plan expected, what the code actually has (file:line), and the options you see. When I pick one:

- Append a dated line to the ticket note's `## Log` with `obsidian_insert_at_heading`.
- If it changes the ticket's premise, draft a tracker comment per the shared ticket rules and post it only after I approve.
- If the plan text itself is now wrong, propose the edit; apply it with `obsidian_replace_section` only if I accept.

Anything useful you notice outside the plan goes on a follow-ups list for the end. Don't do it.

## 5. Commits

Commit as you go: every step ends in its own commit, made at the step-6 yes. That yes is my approval for the commits you proposed in step 5, and nothing more. Follow the Commits section of the agent's rules (AGENTS.md / CLAUDE.md) for message format and checks.

- One commit per step by default. Split a step into more than one commit only when it holds more than one logical change; never fold two steps into one commit.
- Stage only the step's files, by path. No `git add -A` or `.`.
- A fix to an earlier step's work goes in a new commit, never an amend.
- If the commit fails (hook, signing), the step isn't done: report it per step 4's failed-check rule.

## 6. Finish

When the last step is done, run each non-deferred `## Done when` check, tick the items that pass with `obsidian_replace_section`, and report each as met or unmet with the decisive output. Only items explicitly marked `(deferred: <when>; owner: <who>)` in the plan count as deferred; never infer deferral. Leave those items unticked and report their owner, timing and required evidence for wrap-up to close after confirmation.

Call the ticket complete only when every item is ticked. If only explicitly deferred items remain, hand off to `docs-review` and `ticket-pr` without calling the ticket complete. Otherwise list what's unmet and stop. Deferred checks do not authorize merge, apply or dispatch. A plan with no Done when gets a mismatch (section 4), not an assumed finish.

When implementation is complete with only deferred checks remaining, every Done-when item is ticked, or I stop the session:

- Append a Log line: steps done this session, what's left, the PR link if one exists. The plan's checkboxes are the step record; the Log is for decisions and milestones.
- Report: steps done, steps left, follow-ups, open questions.
- Suggest `docs-review` next. Don't start it.

## Never

- No work outside the plan's steps. No refactors, renames or tidying around the change.
- No git state changes beyond the step commits I approve at step 6. No push, branch, stash, rebase or amend without my approval in this conversation.
- No shell or file-write access to the vault; obsidian-mcp only.
- No curl against a tracker; the Jira MCP for Jira, the GitHub MCP or `gh` for GitHub.
- No Python. Bash + jq for any local scripting.
- After two failed attempts at the same step, stop and explain what you think is happening.
