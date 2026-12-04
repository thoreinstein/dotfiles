---
name: pr-review
description: >-
  Review a GitHub pull request locally, or review my own staged and unstaged
  changes before I commit. Use when the user asks to review a PR, look at a
  colleague's changes, "double check my staged changes", be a "second set of
  eyes", or check their working tree before committing.
---

# PR Review

Review a GitHub pull request using `gh` and local git tooling. For my own
uncommitted changes, use the working-tree mode at the end instead.

## Workflow

1. **Fetch the PR without switching branches.** `git fetch origin pull/<n>/head`
   (it only updates `FETCH_HEAD`). Read files with `git show FETCH_HEAD:<path>`.
   Never `gh pr checkout`, switch branches or create a worktree: I do that. If
   the user gave no number, run `gh pr list` first and ask which.

2. **Orient.** Read the PR description with `gh pr view <n>`. Identify the base
   branch (`gh pr view <n> --json baseRefName`).

3. **Read the changes.** Use `git diff origin/<base>...FETCH_HEAD` plus the quickfix
   workflow: `git diff --name-status origin/<base>...FETCH_HEAD` to list files, then read
   each file in full around the changed hunks. Read enough surrounding code to
   judge the change in context, not just the diff lines.

4. **Verify what can be verified.** Only if I've already checked out the PR's
   branch (`git rev-parse HEAD` equals the PR head): run the project's build,
   tests and linters if they are quick (< ~2 min) and report failures as
   findings. Otherwise list the checks you'd run and leave them to me.

5. **Report.** Write findings grouped by severity:
   - **Blocking** — bugs, broken edge cases, security issues, data loss risks.
   - **Should fix** — design problems, missing tests, misleading names.
   - **Nits** — style, minor polish. Keep these short.

   For each finding: file:line, what is wrong, why, and a concrete suggestion.
   Note what you checked and found fine, so the author knows the coverage.

6. **Posting.** Offer to post the review with
   `gh pr review <n> --comment --body-file <file>` (approve/request-changes
   variants) or leave it for the user to paste into the UI. Ask before posting.

## Notes

- Review the code as it is on the branch, not the diff in isolation — read the
  touched functions in full.
- Do not modify the PR branch's files; this is a read-only review.
- If tests are slow or flaky, say so rather than skipping silently.

## Working-tree mode (my uncommitted changes)

Use when I ask you to check my staged or unstaged changes before a commit.

1. **Read both sets separately.** `git diff --cached` is what will be
   committed; `git diff` is what won't. Say which set each finding is in, and
   flag anything that looks like it belongs in the other set.
2. **Check scope.** Confirm you are in the repo and on the branch I meant, and
   that every changed file belongs to the task. Files outside it (shared root
   files, unrelated modules, generated files) are findings.
3. **Read in context.** Same as step 3 above: read the touched functions in
   full, follow the repo's own conventions (its AGENTS.md / CLAUDE.md), and run
   quick checks per step 4.
4. **Report one at a time.** Open with a one-line count by severity, then give
   the most severe finding with file:line and the evidence for it. Wait for me
   before the next one.

Read-only: never stage, unstage, edit, commit, or stash.
