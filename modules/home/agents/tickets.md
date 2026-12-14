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
