---
name: adversarial-review
description: >-
  A reviewer who did not write the code tries to break the work that has not
  been pushed yet, then gives a verdict: push or do not push. Read-only. Use
  when development is done and before anything goes to GitHub, or when the
  user says "development is done", "ready to push", "before I push",
  "adversarial review", or "try to break this".
---

# Adversarial Review

The author of a change is the worst person to find its mistakes. Before the
work is pushed, hand it to a reviewer who did not write it and whose job is
to prove it wrong.

Never change the working tree, the index, branches or the remote: no edit,
stage, unstage, commit, stash, checkout, reset, restore, clean, or push. To
see old code, use `git show <base>:<path>`. Scratch files go outside the
repo. This skill reports; the user decides what to fix and when to push.

## 1. Scope

- Base branch: `git symbolic-ref --short refs/remotes/origin/HEAD`. Check
  the result with `git rev-parse --verify --quiet <base>`. If it fails or
  does not resolve, try `origin/main`, then `origin/master`.
- Commits: `git log --oneline <base>..HEAD` and `git diff <base>...HEAD`.
  This holds on the base branch itself too: the range is then the commits
  that are not pushed yet.
- Uncommitted work: `git diff --cached` and `git diff`. Say which set each
  finding is in.
- Untracked files: `git ls-files --others --exclude-standard`. No diff shows
  them; read each one in full.
- If no base resolves (no `origin`, no such branch), review the uncommitted
  and untracked work only. Report that the commits were not reviewed because
  no base was found. Never report that case as nothing to review.
- If a base resolved and all of it is empty, with no untracked files, say
  there is nothing to review and stop.

## 2. Intent

Find what the change was meant to do, so the review can check it against
that and not only against itself. Use the ticket or the plan if the
conversation or the repo has one. Otherwise use the commit messages and the
request the user stated. Name the source in the report.

## 3. Hand off

Give the review to a fresh subagent, on the most capable model available.
Use a general-purpose one that can run shell commands. Give it the scope
commands from step 1, the intent from step 2, and the repo's `AGENTS.md` /
`CLAUDE.md`. Do not give it your reasoning, your conversation, or your
opinion of the change: a reviewer handed the author's case returns it
confirmed.

Brief it with this, filled in:

> You are reviewing a change you did not write. Assume it is wrong and find
> out how. Do not modify anything.
>
> Intent: <what the change is meant to do, and where that came from>
> Scope: <the git commands that show the change, and the untracked files>
> Repo rules: <path to AGENTS.md / CLAUDE.md>
>
> Praise is not wanted. A finding you could not confirm in the code is not a
> finding. Follow the instructions below.

Then paste sections 4, 5 and 6 of this skill below the brief, word for word,
with the read-only rule from the top. The subagent may not be able to load
this skill.

When the reviewer reports, pass its findings and verdict to the user
unchanged. Do not drop, reorder or downgrade a finding. If you think one is
wrong, say so after the report.

If there is no subagent tool, do steps 4 to 6 yourself as that reviewer, and
state in the report that the review was not independent.

## 4. Attack

Assume the change is wrong. Read every touched function in full, not just
the changed lines, and read its callers. Look for:

- **Inputs that fail:** empty, missing, malformed, very large, repeated,
  concurrent, or out of order.
- **Broken neighbors:** callers, dependents, configs, docs or tests that
  still expect the old behavior.
- **Silent failures:** swallowed errors, ignored exit codes, fallbacks that
  hide a failure, defaults that mask a missing value.
- **Tests that prove nothing:** new behavior with no test, a test that would
  pass without the change, an assertion that cannot fail.
- **Gaps against the intent:** something asked for and not done, or done
  differently than asked.
- **Scope creep:** changes that the intent does not account for, including
  files that look like they belong to other work.
- **Broken repo rules:** anything `AGENTS.md` / `CLAUDE.md` forbids.

On a large change, go file by file. If you leave a file out (a lockfile, a
generated file), name it under what was skipped; never skip silently.

## 5. Verify

A finding is real only when you can state the concrete scenario that goes
wrong: this input or state, this line, this wrong result.

- Confirm each finding against the actual code. Run it only when that is
  cheap and has no side effects: nothing that writes, deploys, migrates or
  calls out.
- If you cannot confirm one, drop it. If it would be serious and you still
  cannot settle it, keep it and mark it **uncertain**, with what would
  settle it.
- Run the repo's own checks if `AGENTS.md`, `CLAUDE.md` or a Makefile names
  them. Run only checks that read: no formatter or linter that writes, no
  snapshot or golden update, no install, apply, switch or deploy. A failed
  check is a blocking finding. Stop a check that runs past about 2 minutes
  and list it as not run.

## 6. Report

Open with a one-line count by severity, then:

- **Blocking:** bugs, broken edge cases, data loss, security problems, or
  the change not doing what was intended.
- **Should fix:** design problems, missing tests, misleading names.
- **Nits:** at most five. Leave the rest out.

For each finding: `file:line`, the scenario that fails, and a concrete fix.

Then list what you checked and found sound, what was skipped, where the
intent came from, and whether the review was independent.

End with one line: `Verdict: push` or `Verdict: do not push`. Any blocking
finding, including an uncertain one, means do not push. The fixes and the
push are the user's to do or to ask for.
