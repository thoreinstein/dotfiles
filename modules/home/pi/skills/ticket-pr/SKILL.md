---
name: ticket-pr
description: Write the PR title and description for the current branch in a ticket repo. Never push or create the PR. Use when I ask for a "PR title and description", "PR description please", "write the PR", "need a PR description", or say "PR is up" to record the link and draft the tracker update.
---

# ticket-pr

Workflow (ticket sessions): ticket-plan → plan-review (fresh session) → ticket-implement → docs-review → **ticket-pr** → pr-comments → wrap-up → compound

Generate a PR title and markdown body for the current branch, printed in chat for the user to copy. Text only: do not push, do not open or edit the PR, do not write files.

## Conventions

Branch naming and commit format rules come from the overlay (read when `WB_OVERLAY` is set); it may also name a skill that carries them. Derive the ticket key from `WB_TICKET` or the branch name; do not restate those rules here, just follow them.

Title format per `WB_TRACKER` (else `wb tracker`, else ask):

- Jira: `<KEY> <sentence-cased imperative summary>` (Add / Remove / Fix / Switch / Run ...). Repo-specific title rules — repos where the key takes no colon, for instance — come from the overlay.
- GitHub: `<imperative summary>` — no key in the title; the body carries `Closes #<N>` from `WB_ISSUE` so the PR closes the issue on merge.

## Gather (read-only)

Run from the repo root, in this order:

```bash
base=$(git symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null) && base=${base#origin/} || base=main
git fetch origin "$base" --quiet 2>/dev/null || true
mb=$(git merge-base HEAD "origin/$base")

git log --oneline "$mb"..HEAD
git diff --stat "$mb"..HEAD

git diff "$mb"..HEAD
```

Check for a repo PR template (GitHub's locations, case-insensitive):

```bash
find . .github docs -maxdepth 1 -type f -iname 'pull_request_template.md' 2>/dev/null
find .github -maxdepth 2 -ipath '*/pull_request_template/*.md' 2>/dev/null
```

If one exists, read it. If several exist in a `PULL_REQUEST_TEMPLATE/` directory, pick the one that fits the change, or ask if unclear.

If the branch tracks a remote branch that is ahead of local commits (PR already open), also fetch the real state: the GitHub MCP or `gh pr view --json title,body` for the current branch and note what the existing description says. Ground everything in actual artifacts — never make up SHAs, job names, or error messages. If a pasted CI error or plan output is in context, the description should reflect the real failure/fix, not a hypothesis.

Fetch the ticket for the official summary/acceptance criteria, per `WB_TRACKER` (else `wb tracker`, else ask): the Jira MCP for Jira (`WB_TICKET`, often also recoverable from the branch name) — never `curl` the REST API; the GitHub MCP, else `gh issue view`, for GitHub (`WB_ISSUE`).

If `WB_NOTE` is set, read the plan (`plan.md` in the same vault folder) with `obsidian_read_note`. Context and Approach feed Why. Ticked steps' **Verify** checks and ticked **Done when** items feed Validation, but only checks this session or the ticket note's Log shows actually ran, with their real result. Note any unticked steps or unmet Done-when items.

## Write

**Title:** per Conventions — one line, says what the change does ("Remove the unused import block before the refactor"), not what files it touches.

**Body — if the repo has a PR template, use it:** keep its headings, order, and checklists exactly; fill each section from the gathered artifacts; tick a checkbox only when the artifacts show it is true; drop HTML comment instructions once the section is filled. Leave a section with "N/A" rather than deleting it. The default format below applies only when no template exists.

**Default body — sectioned markdown, no tables, no emojis:**

```markdown
## Summary
<1-3 sentences: what changed and the user-visible or infra-visible effect. If this fixes an incident or failed run, name the failure mode.>

## Why
<root cause or motivation — why the old behavior was wrong, what evidence (failed run, drift, ticket requirement) prompted it>

## Changes
- <each meaningful change as one bullet, with the why inline>
- <group file-by-file detail; never a bare file list>

## Validation
<how it was verified: CI run, local script, dry-run output. If not yet verified, say so.>
```

For a GitHub ticket, end the body with `Closes #<N>` (from `WB_ISSUE`).

Keep it prose-heavy. Infra/behavior impact and why over mechanics. For very large changes (repo merges, hundreds of files), add a short "How to review" note pointing reviewers at where to start instead of enumerating files.

**Output:** print the title in one fenced block and the body in a second fenced markdown block. No commentary, with two exceptions: if the plan has unticked steps or unmet Done-when items, one line above the blocks (`PR doesn't yet meet: <items>`); and in a ticket session, one line after them: `Once it's open, say "PR is up".`

## After the PR is open

When I say the PR is up (ticket sessions only):

1. Confirm it with the GitHub MCP or `gh pr view --json url,state` for the current branch. No PR found means say so and stop.
2. Append a dated line with the PR link under the ticket note's `## Log` with `obsidian_insert_at_heading`.
3. Draft the PR-opened tracker comment per the shared ticket rules (summary of the change, PR link, anything still open) and post it — the Jira MCP for Jira, the GitHub MCP or `gh` for GitHub — only after I approve.
4. End with one line: `pr-comments` when reviews come in, then `wrap-up` at the end.

## Never

- Never `git push`, `gh pr create`, `gh pr edit`, or amend anything.
- Never write files (no `pr-description.md`). The only writes are the ticket note's Log line (obsidian-mcp) and the approved tracker comment, after the PR is up.
- Never restate fabricated details (SHAs, run URLs, error text) — only what is in the gathered artifacts.
- Scripting, if any, is bash + jq only. No Python.
