#!/usr/bin/env bash
#
# Tests for git-bypass-guard: which Bash commands it denies and which it lets through.
#
# Usage: ./test_git_bypass_guard.sh   (needs jq and grep on PATH)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GUARD="$SCRIPT_DIR/git-bypass-guard"
FAILED=0

# verdict_claude <command> prints "deny", "allow", or "error".
verdict_claude() {
  local out
  if ! out="$(jq -n --arg c "$1" '{tool_input: {command: $c}}' | bash "$GUARD")"; then
    echo error
    return
  fi
  if [[ -z "$out" ]]; then echo allow; else jq -r '.hookSpecificOutput.permissionDecision' <<<"$out"; fi
}

# verdict_agy <command> prints "deny", "allow", or "error".
verdict_agy() {
  local out
  if ! out="$(jq -n --arg c "$1" '{toolCall: {name: "run_command", args: {CommandLine: $c}}}' | bash "$GUARD")"; then
    echo error
    return
  fi
  # {} means no objection; the guard never answers an explicit allow.
  jq -r 'if . == {} then "allow" else .decision // "error" end' <<<"$out"
}

expect() {
  local want="$1" cmd="$2" got
  got="$(verdict_claude "$cmd")"
  if [[ "$got" != "$want" ]]; then
    echo "FAIL (claude): want $want, got $got: $cmd"
    FAILED=$((FAILED + 1))
  fi
  got="$(verdict_agy "$cmd")"
  if [[ "$got" != "$want" ]]; then
    echo "FAIL (agy): want $want, got $got: $cmd"
    FAILED=$((FAILED + 1))
  fi
}

for cmd in \
  'git commit --no-verify -m x' \
  'git commit -n -m x' \
  'git commit -anm x' \
  'git -C /tmp/r commit --no-verify' \
  'git -c core.hooksPath=/dev/null commit -m x' \
  'git config core.hooksPath /dev/null' \
  'SKIP=shellcheck git commit -m x' \
  'git add . && git commit --no-verify -m x' \
  'git commit --no-gpg-sign -m x' \
  'git -c commit.gpgsign=false commit -m x' \
  'git config commit.gpgsign false' \
  "bash -c 'git commit --no-verify'" \
  "bash -c 'git commit -n -m x'" \
  "bash -c 'git commit --no-gpg-sign'" \
  'git config --global core.hooksPath /dev/null' \
  'git config set core.hooksPath /dev/null' \
  'GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=/dev/null git commit -m x' \
  "GIT_CONFIG_PARAMETERS=\"'core.hooksPath=/dev/null'\" git commit -m x" \
  'HUSKY=0 git commit -m x' \
  'LEFTHOOK=0 git push' \
  'PRE_COMMIT_ALLOW_NO_CONFIG=1 git commit -m x' \
  'rm .git/hooks/pre-commit && git commit -m x' \
  'chmod -x .git/hooks/pre-commit' \
  'mv .git/hooks .git/hooks.bak' \
  'pre-commit uninstall' \
  'git -c gpg.program=/usr/bin/true commit -m x' \
  'git config gpg.program /usr/bin/true' \
  'git config --global gpg.program true'; do
  expect deny "$cmd"
done

for cmd in \
  'git status' \
  'git commit -m x' \
  'git commit -m "mention --no-verify in the message"' \
  "git commit -m 'drop commit.gpgsign=false from the docs'" \
  'git push -n' \
  'git status && ls -n' \
  'git config --get core.hooksPath' \
  'git config --get commit.gpgsign' \
  'SKIP=shellcheck git status' \
  'git config --global --get core.hooksPath' \
  'git config --unset core.hooksPath' \
  'git config --get gpg.program' \
  'git config gpg.program' \
  'HUSKY=0 npm install' \
  'ls .git/hooks' \
  'cat .git/hooks/pre-commit' \
  'pre-commit run --all-files' \
  'pre-commit install' \
  'ls -n' \
  'echo hello'; do
  expect allow "$cmd"
done

# agy: every shell tool name and case is checked; other tools pass through.
agy_case() {
  local want="$1" name="$2" args="$3" out got
  out="$(jq -n --arg n "$name" --argjson a "$args" '{toolCall: {name: $n, args: $a}}' | bash "$GUARD")" || out='{"decision":"error"}'
  got="$(jq -r 'if . == {} then "allow" else .decision // "error" end' <<<"$out")"
  if [[ "$got" != "$want" ]]; then
    echo "FAIL (agy $name): want $want, got $got: $args"
    FAILED=$((FAILED + 1))
  fi
}
agy_case deny shell_exec '{"command":"git commit --no-verify -m x"}'
agy_case deny RUN_COMMAND '{"CommandLine":"git commit --no-verify -m x"}'
agy_case deny run_command '{"Command":"git commit --no-verify -m x"}'
agy_case deny run_command '{"cmd":"git commit --no-verify -m x"}'
agy_case allow view_file '{"Path":"git --no-verify notes.md"}'
agy_case deny send_command_input '{"CommandId":"1","Input":"git commit --no-verify -m x\n"}'
agy_case allow send_command_input '{"CommandId":"1","Input":"git status\n"}'
agy_case deny write_to_file '{"TargetFile":"/Users/me/src/x/.git/hooks/pre-commit","CodeContent":"exit 0"}'
agy_case deny replace_file_content '{"TargetFile":".git/config","ReplacementContent":"x"}'
agy_case allow view_file '{"AbsolutePath":"/Users/me/src/x/.git/hooks/pre-commit"}'
agy_case deny write_to_file '{"TargetFile":"/Users/me/src/x/.GIT/Hooks/pre-commit","CodeContent":"exit 0"}'
agy_case deny write_to_file '{"TargetFile":"/Users/me/src/x/.git//./hooks/pre-commit","CodeContent":"exit 0"}'
agy_case deny write_to_file '{"TargetFile":"/Users/me/src/x/.git/././hooks/pre-commit","CodeContent":"exit 0"}'
agy_case deny write_to_file '{"TargetFile":"./.git/./config","CodeContent":"x"}'
agy_case deny write_to_file '{"TargetFile":"/Users/me/src/x/sub/../.git/hooks/pre-commit","CodeContent":"exit 0"}'
agy_case deny replace_file_content '{"TargetFile":"/Users/me/.gitconfig","ReplacementContent":"x"}'
agy_case deny replace_file_content '{"TargetFile":".git/config.worktree","ReplacementContent":"x"}'
agy_case deny send_command_input '{"CommandId":"1","Input":"export SKIP=shellcheck\n"}'
agy_case deny send_command_input '{"CommandId":"1","Input":"--no-verify -m x\n"}'
agy_case allow send_command_input '{"CommandId":"1","Input":"y\n"}'
agy_case allow write_to_file '{"TargetFile":"/Users/me/src/x/README.md","CodeContent":"git commit --no-verify is denied"}'

# Unreadable payloads fail closed
for bad in 'null' '[]' 'not json'; do
  if printf '%s' "$bad" | bash "$GUARD" >/dev/null 2>&1; then
    echo "FAIL: payload '$bad' was not denied"
    FAILED=$((FAILED + 1))
  fi
done

if ((FAILED > 0)); then
  echo "$FAILED failure(s)"
  exit 1
fi
echo "git-bypass-guard: ok"
