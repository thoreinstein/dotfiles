---
name: comment-best-practices
description: Rules for code comments - say why, not what; no facts that rot (dates, SHAs, "currently"); history goes in the commit or ticket. Use when writing or editing code comments, or reviewing the comments in a diff.
---

# Comment best practices (for code review)

Apply when reviewing diffs, writing new comments, or commenting on existing ones.

## The one-line rule

A comment states a durable invariant — purpose, constraint, ticket reference, or provenance pointer. If it explains *how we got here* (narrative, history, audit evidence), move it to the commit message or the ticket instead.

## Rules

1. **Answer "why", not "what".** The code/YAML already says what; the comment must say why, or be deleted.
2. **≤3 lines per block** for grants/config entries: why-this, scope, ticket ref.
3. **Facts that rot don't belong in code.** No point-in-time claims ("hand-granted", "audited on <date>", "currently only...") — they become lies after the next change. Express as durable comparisons instead: `matches <other resource>'s grant`. Never cite SHAs/PR numbers — that's git history's job (`git log -p -- <path>` finds it).
4. **Document deliberate omissions** ("X is deliberately not mirrored/included") — one line, prevents future "helpful" re-adds.
5. **One canonical home per rationale.** Full reasoning lives in the ticket/commit message; code comments and PR descriptions carry only pointers. Avoid duplicating the same rationale in 4 surfaces that drift independently.
6. **Match the existing comment density of the file** — don't over- or under-comment relative to neighbours.
