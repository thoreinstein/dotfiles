---
name: create-ticket
description: >-
  Create a ticket on the repo's tracker (Jira or GitHub Issues) through the
  tracker's tools. Use when I say "file a ticket", "create a ticket",
  "file the follow-up", or give a ticket title plus fields (parent,
  component, sprint, points, assignee / labels, milestone).
---

# create-ticket

Create a ticket on the tracker configured for the repo — `WB_TRACKER`, else
`wb tracker`, else ask. Jira goes through the **Jira MCP tools**
(`mcp__jira__*`); GitHub goes through the **GitHub MCP**, else `gh`. Never
`curl` a tracker's REST API.

## Prerequisites

The tracker's tools must be present in the tool list. If they are missing,
the server failed to connect at session startup and will NOT appear
mid-session; no amount of searching or waiting fixes it. Tell me to restart
the session instead of hunting for workarounds.

## Constants — the overlay

The overlay (read when `WB_OVERLAY` is set) carries the org's constants and
field gotchas: for Jira, cloudId, project key, story-points and sprint
field ids, account ids and issue type ids; for GitHub, label and milestone
conventions. Follow it, and look up anything not listed there at runtime —
don't guess.

## Duplicate check (mandatory, BEFORE creating)

Search for an existing ticket before creating — every time, even for "file
it with these fields" requests. Flagging a duplicate *after* creating the
ticket is a failure: the dupe is already visible to the team.

1. Pull 2-4 distinctive keywords from the title/description (component
   names, error strings, feature names — not generic words like "fix" or
   "update").
2. Run searches on the tracker, all statuses, recent first:
   - **Jira**: JQL via `searchJiraIssuesUsingJql` —
     `project = <KEY> AND text ~ "<keyword phrase>" ORDER BY updated DESC`
     (project key from the overlay), fields
     `['summary', 'status', 'assignee', 'parent', 'updated']`. Vary the
     phrasing (synonyms, `summary ~` for the core noun). If a parent epic
     was given, also list its children: `parent = <KEY>-NNNNN`.
   - **GitHub**: the GitHub MCP's `search_issues`, else
     `gh issue list --search "<keyword phrase>" --state all --limit 10`
     (add `--label` when the overlay names one).
3. Read the summaries of the hits. If any look like the same or overlapping
   work, **stop and show me** the candidates (key/number, summary, status)
   and ask: create anyway, link to it, or skip. Do not create until I
   answer.
4. If nothing relevant turns up, say so in one line ("no duplicates found
   for: <queries>") and proceed.

## Creation

Create with the tracker's create tool and the fields given. Jira:
`mcp__jira__createJiraIssue` takes flat args; custom fields go in
`additional_fields`, with the field ids and shapes from the overlay —
description is a plain Markdown string with `contentFormat: 'markdown'`.
GitHub: `gh issue create` (or the GitHub MCP's create tool) with title,
body and the overlay's label conventions.

If creation fails on one field, don't abandon the ticket: create it with
the remaining fields, then fix the failed field with the tracker's edit
tool (Jira: `mcp__jira__editJiraIssue`, which takes a `fields: { ... }`
wrapper, unlike create).

## Verify

Always re-read the created ticket and confirm every requested field landed
(parent, sprint, points, component, assignee / labels, milestone) before
reporting done — Jira: `searchJiraIssuesUsingJql` with
`jql: 'key = <NEW-KEY>'` and the fields you set; GitHub: read the issue
back (`gh issue view`). Report the ticket with its key/number and a link;
the overlay may carry the org's browse-URL pattern.

## Draft first

For a non-trivial ticket, draft the title + description in chat and get my
sign-off before creating anything — a ticket is visible to the whole team.
For a trivial or explicitly-specified ticket ("file it with these fields"),
create directly.
