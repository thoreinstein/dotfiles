---
name: plan-review
description: >-
  Independent review of a ticket plan note before implementation: does it
  cover everything, and is it ready to implement? Use when the user says
  "review the plan", "is the plan ready", or "check the plan before I start".
---

# Plan Review

Workflow: ticket-plan → **plan-review** (fresh session) → ticket-implement → docs-review → ticket-pr → pr-comments → wrap-up → compound

The gate between `ticket-plan` and `ticket-implement`. Review a plan that
already exists. Don't write a new one; if there's no plan, say so and stop.

Run in a fresh session, not the one that wrote the plan. Judge only what the
note, the ticket and the code say. Anything the plan relies on that isn't
written down is a finding.

Read anything in the repo. Write nothing in the repo: no code, no files, no
commits. Don't run builds or tests. Apply only accepted plan edits, append
the verdict to the ticket note's Log, and post a tracker discrepancy comment
only after the user approves its draft. No other ticket changes.

## 1. Find the plan

- If `WB_NOTE` is set, the plan is `plan.md` in the same vault folder.
- Otherwise derive the folder from the cwd — `working/<org>/<repo>/<worktree>/plan.md`, mirroring the worktree under `~/src` — or ask which plan.
- Read it with `obsidian_read_note`. Read the ticket note too if there is
  one: its Log may record decisions made after the plan was written.
- Read the ticket: `.ticket.md` at the worktree root, or fetch it per
  `WB_TRACKER` (else `wb tracker`, else ask) if it's missing — the Jira MCP
  for Jira, the GitHub MCP or `gh` for GitHub.

## 2. Check it

**Coverage** first:

- Every requirement or acceptance criterion in the ticket maps to a
  **Done when** item and at least one step. Name any that don't.
- An Open item that blocks a step is a finding.

Then, for every file, module, resource or command the plan names, open the
current version and check the claim. Look for:

- **Stale references.** Paths, names or line numbers that moved or no
  longer exist.
- **Wrong assumptions.** The plan says the code does X; it does Y.
- **Ticket/code contradictions.** A requirement that breaks behavior the
  code supports needs the plan to say it's intended, which supported cases
  change, and how that's verified. "Required per ticket" doesn't settle it.
  If it corrects the ticket's premise, draft a tracker comment; post only
  after I approve.
- **Format.** Each step under `## Steps` is a `### N.` subsection with
  `- [ ] done`, **Change**, **Verify** and **Risk** lines (the format
  `ticket-plan` writes). An older prose plan gets one finding proposing the
  conversion, step by step, before anything else.
- **Done when.** The section is missing, an item is a task rather than an
  outcome, its check is too vague to run, no step delivers it, or a step
  serves no item.
- **Deployment coverage.** When the change is deployed by CI, does the plan
  cover every deployment path affected by it, including workflow path
  filters and change detection? Are checks requiring PR CI, merge or an
  apply explicitly marked with `(deferred: <when>; owner: <who>)`? Review
  the configuration; don't run workflows, tests or infrastructure plans.
- **Vague steps.** A **Change** that doesn't say which file or what change,
  or a **Verify** missing, too loose to prove the step worked, exercising
  the change only through a mock that bypasses it, or not runnable when
  the step is done, or not in the form wb accepts: exactly one backticked
  command and nothing else, or a value starting with `manual`. A Verify
  that checks the whole repo instead of the changed files (repo-wide lint)
  fails on anything already broken on main; flag it. Checks provable only after PR CI, merge or apply belong
  in Done when as explicitly deferred checks, never in a step's Verify.
- **Check.** The `## Check` section is missing, is not exactly one
  backticked command, or names a command the repo doesn't have (look in
  its mise tasks, Makefile, package.json, pre-commit config or CI).
- **Missing risks.** Irreversible or shared changes (state moves, IAM,
  DNS, shared modules, CI) marked `none`, or with no pre-check.
- **Order.** Steps that depend on a later step, or could be done earlier.
  For state or ownership migrations, check the intervals between config
  merges, live moves and old-path retirement: can CI or another operator
  act on mismatched config and state? Missing execution controls or
  recovery actions are findings, even if the final state is correct.
- **Already done.** Steps the code or Log shows are finished.

Cite file:line for each finding. A plan that holds up is a fine result; say
so and give the verdict.

## 3. Walk the findings

Present one finding at a time with the proposed edit to the plan text, then
wait. Apply only the ones the user accepts. Save each accepted edit
immediately with `obsidian_replace_section`; its successful result confirms
the save. Don't accumulate accepted edits in conversation for a final batch.

## 4. Update the note and give the verdict

Read back the whole plan once with `obsidian_read_note` before giving the
verdict. Confirm accepted edits are saved, keeping the original note's
structure and voice: refine, don't rewrite. Never create a second plan note.

End with one verdict line:

- `Ready for implementation`, or
- `Not ready: <blocking findings still open>`.

If `WB_NOTE` is set, append one dated Log line with the verdict and what
changed: `plan-review: Ready for implementation` or
`plan-review: Not ready — <blockers>`. `ticket-implement` looks for it.

On Ready, end with one line suggesting `ticket-implement`. On Not ready,
name what has to change first. Don't start either yourself.
