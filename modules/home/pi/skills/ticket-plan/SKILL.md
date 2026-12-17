---
name: ticket-plan
description: Plan a wb-started ticket — investigate, ask questions one at a time, write the plan to the vault. No code changes. Use when I say "come up with a plan", "plan this ticket", "no code, just a plan", or "develop a plan for the ticket".
---

# ticket-plan

Workflow: **ticket-plan** → plan-review (fresh session) → ticket-implement → docs-review → ticket-pr → pr-comments → wrap-up → compound

Investigate a ticket and produce a plan. No code, no file writes in the repo, ever. The only artifact is a vault note.

## Context

Ticket sessions start with `wb start`, which sets `WB_TICKET`, `WB_TRACKER` and `WB_NOTE` (plus `WB_ISSUE` on GitHub and `WB_OVERLAY` when configured) and creates `.ticket.md` in the worktree. How WB_NOTE's sections are maintained (Log current, Summary/Description/Notes untouched) is defined in the shared ticket rules — follow it, don't restate it here.

## 1. Load the ticket

1. Read `.ticket.md` at the worktree root. It has: title (`# KEY: Summary`), Status, Priority, Description.
2. If missing, fetch the ticket per `WB_TRACKER` (else `wb tracker`, else ask): the Jira MCP for Jira — never `curl` the REST API; the GitHub MCP, else `gh issue view`, for GitHub (`WB_ISSUE` is `owner/repo#N`). Do not ask the user for ticket details they already have stored.
3. Read the repo config the ticket touches so the plan is grounded in the actual current state, not the ticket's description alone. The overlay (read when `WB_OVERLAY` is set) may name the specific config or files for this org's repos.

## 2. Investigate beyond the ticket

If `WB_OVERLAY` is set, read it: it may name research tools for this org (Slack search, dashboards, incident history) and how to use them. Follow that guidance; if the overlay names none, skip this section.

Search for, in this order of value:
- the ticket key and its component (Slack decisions, design docs, prior tickets/PRs that created or touched this thing)
- related incidents and their remediations (often the real requirement)
- owners and prior art (who decided, what was rejected and why)

Cite in the plan what you actually used (ticket, PR, Slack thread, incident). Skip anything that didn't change your thinking.

## 3. Ask questions — one at a time

Use the ask-user tool for every question. Never present a numbered list of questions in chat. One question, then wait. Batch follow-ups only when the user's answer makes them redundant.

Do not re-ask what the ticket, the repo state, or the investigation already answered.

If a ticket requirement contradicts behavior the code supports, ask me whether breaking it is intended before writing the affected approach into the plan. Don't park it in Open items. Record the answer in Approach; if it corrects the ticket's premise, draft the tracker comment under §5.

After the first answered question, create `plan.md` in the ticket
note's folder with `obsidian_create_note`, using the Plan format below;
sections may be stubs. If the plan already exists, update it instead.
Save every answer and agreed revision immediately in the relevant section,
using `obsidian_replace_section` for an existing note; a successful tool
result confirms the save.

All vault access goes through **obsidian-mcp** — never shell redirection,
the write tool or Python. Read the ticket note with `obsidian_read_note`
on `WB_NOTE`; if unset, derive the folder from the cwd — the worktree path
relative to `~/src` is the folder under `working/`, so the note is
`working/<org>/<repo>/<worktree>/ticket.md` — or ask which note. When first
creating the plan, add one dated line linking it under the ticket note's
`## Log` with `obsidian_insert_at_heading`. Links are folder-qualified
(`[[working/<org>/<repo>/<worktree>/plan|plan]]`), never bare: `plan.md`
repeats in every folder.

## 4. Finish and present the plan

Finish the existing `plan.md` with `obsidian_replace_section`: fill
the remaining stubs from the investigation and saved answers, using the
Plan format below. If no questions were needed, create the note here with
`obsidian_create_note` and add its dated Log link as described in section 3.
Never create a duplicate plan.

Present the plan in short chunks as you develop it so the user can react.

## Plan format

Sectioned prose, short paragraphs, no walls of text:

```markdown
# <KEY> Plan

## Context
<2-3 sentences: what the ticket is, current state, key constraint found in investigation. Cite sources.>

## Approach
<Short paragraph: the chosen direction and why. Mention rejected alternatives only if the user should know they were rejected.>

## Done when
- [ ] <observable outcome, from the ticket's acceptance criteria or my answers> — check: <how to confirm it>
- [ ] <outcome requiring PR CI, merge or an apply> — check: <how> (deferred: <when — PR CI / after merge / after apply>; owner: <who>)

## Steps

### 1. <short title>
- [ ] done
- **Change:** <files/modules and what changes, in short prose>
- **Verify:** `<one shell command, run from the worktree root, that exits 0 only when the step worked>` | manual — <what to look at>
- **Risk:** none | <what's irreversible or shared (state moves, IAM, DNS, shared modules, CI)> — pre-check: <what to confirm first>

### 2. <short title>
...

## Check
`<the repo's own lint and test command for the whole branch, as its CI or pre-commit runs it, from the worktree root>`

## Open items
<Unresolved questions, access needed, decisions pending.>
```

No code blocks with implementations — a plan describes, it does not implement. A step's Verify must be runnable when that step is done and exercise the changed behavior; passing mocked tests doesn't close the gap. The Verify value is exactly one backticked command and nothing else (no prose before or after, no second command in backticks), or starts with `manual`; wb runs the command and fails the step on a non-zero exit, so prefer a command over manual whenever one can prove the step. Scope the command to what the plan changes (lint the changed files, not the whole repo): a failure left over from main in an untouched file fails the step and stops the run, and the run cannot fix it. Anything provable only after PR CI, merge or apply belongs in Done when as an explicitly deferred check, never in a step's Verify.

Check is exactly one backticked command: the repo's own whole-branch check, found in the repo (mise tasks, Makefile, package.json scripts, pre-commit config, CI workflow), not invented. wb runs it once every step is done and refuses to approve a plan without one.

Done when lists outcomes, not tasks ("dev env has the bucket with CMEK; plan is clean", not "add the bucket"). Take them from the ticket's acceptance criteria; if it has none, ask me for them in step 3. Every Done-when item must be delivered by at least one step.

When a change is deployed by CI, name each affected deployment path, including
scheduled, image-triggered and manually dispatched workflows. Done-when
checks must cover both change selection and the resulting deployment.
Separate checks available before the PR from checks that require PR CI,
merge or an apply: mark each deferred check with the template's
`(deferred: <when>; owner: <who>)` suffix. A green unrelated workflow is
not evidence.

Every step gets all four lines; `ticket-implement` and `plan-review` work against them. Number steps in execution order. Once work has started, never renumber: add new steps at the end, or as `2a` between existing ones.

For state or ownership migrations, describe the intermediate states, not
just the final result. In the affected steps' Change, Verify and Risk,
specify the order of config merges, live moves and old-path retirement;
what prevents CI or another operator from using mismatched config and
state between them; and the recovery action if the sequence stops.
Don't assume consecutive steps execute atomically.

## 5. Update the ticket

The vault note is the private record; the ticket is what the team sees. After the plan is finished, and again whenever the investigation turns up a discrepancy with the ticket (duplicate ticket, missing artifact the ticket assumes, wrong premise), draft a comment in chat:

- A short summary of the approach, the key constraints found, and open items. Not the whole plan.
- Team-visible, repo-relevant content only: no vault paths, `[[links]]`, or local-machine references.
- Post it on the tracker — the Jira MCP for Jira, the GitHub MCP or `gh` for GitHub — only after the user approves the draft.

## 6. Hand off

End with one line: "Review it with `plan-review` in a fresh session before implementing." Don't start it yourself.

## Never

- No code changes, no repo file writes, no commits.
- No curl against a tracker; the Jira MCP for Jira, the GitHub MCP or `gh` for GitHub. Never post a ticket comment without the user approving the draft first.
- No shell/file-write access to the vault; obsidian-mcp only.
- No Python. Bash + jq for any local scripting.
- No giant walls of text — chunk it.
