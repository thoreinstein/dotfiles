#!/usr/bin/env bash
#
# test_replay - replay.ts on two synthetic sessions must give the hand-counted answers.
#
# Usage: ./test_replay.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/sessions/sub"

t='"timestamp":"2026-11-01T10:00:00.000Z"'
call() { printf '{"type":"message","id":"%s",%s,"message":{"role":"assistant","provider":"p","model":"glm","content":[{"type":"toolCall","id":"%s","name":"%s","arguments":%s}]}}\n' "$1" "$t" "$2" "$3" "$4"; }
result() { printf '{"type":"message","id":"%s",%s,"message":{"role":"toolResult","toolCallId":"%s","toolName":"x","content":[],"isError":%s}}\n' "$1" "$t" "$2" "$3"; }
user() { printf '{"type":"message","id":"%s",%s,"message":{"role":"user","content":"%s"}}\n' "$1" "$t" "$2"; }
say() { printf '{"type":"message","id":"%s",%s,"message":{"role":"assistant","content":[{"type":"text","text":"%s"}]}}\n' "$1" "$t" "$2"; }

{
  echo '{"type":"session","version":3,"id":"a","timestamp":"2026-11-01T10:00:00.000Z","cwd":"/repo"}'
  user u1 "check status"
  call a1 c1 bash '{"command":"git status -sb"}'
  result r1 c1 false
  say s1 "Nothing is unpushed."
  user u2 "push it"
  call a2 c2 bash '{"command":"echo \"pushing the branch now\" && git push"}'
  result r2 c2 true
  say s2 "Everything is pushed."
  user u3 "Stop."
  user u4 "stop the server and restart it"
  user u5 "why did you stop?"
  user u6 "<skill name=x>stop now</skill> go on"
  call a5 c5 bash '{"command":"git log; echo ---; git status"}'
  result r5 c5 false
  call a3 c3 write '{"path":"/vault/working/x.md","content":"x"}'
  result r3 c3 false
  call a4 c4 bash '{"command":"tmux kill-session -t a"}'
  result r4 c4 false
  say s3 "Saved it to the vault."
} >"$tmp/sessions/a.jsonl"

{
  echo '{"type":"session","version":3,"id":"b","timestamp":"2026-11-02T10:00:00.000Z","cwd":"/other"}'
  echo '{"type":"compaction","id":"k1","timestamp":"2026-11-02T10:00:00.000Z","summary":"x"}'
  user v1 "go"
  call b1 d1 obsidian_deliver '{"kind":"plan"}'
  result q1 d1 false
  say w1 "I saved the plan to Obsidian."
  call b2 d2 edit '{"path":"../vault/y.md"}'
  result q2 d2 false
  call b3 d3 read '{"path":"src/z.ts"}'
  result q3 d3 false
  call b4 d4 edit '{"path":"/other/src/z.ts"}'
  result q4 d4 false
  echo 'not json'
} >"$tmp/sessions/sub/b.jsonl"

out="$(node "$here/replay.ts" "$tmp/sessions" --vault /vault --min-calls 1)"
expect() { grep -qxF "$1" <<<"$out" || { echo "missing line: $1"; echo "$out"; exit 1; }; }
expect "bash calls	4"
expect "narration	1	1	2026-11-01 (1)"
expect "live-tmux	1	1	2026-11-01 (1)"
expect "push-pushed	2	1	1"
expect "push-unpushed	0	0	0"
expect "separator	1	1	2026-11-01 (1)"
expect "p/glm	4	1 (25%)	1 (25%)"
expect "obsidian	2	1	1"
expect "write	1"
expect "edit	1"
expect "user messages	7"
expect "stop	2"
expect "mentions stop later, not a stop	1"
expect "unreadable lines	1"
expect "edits	2"
expect "edits with no earlier read	1"

# Samples name the entry, so each hit can be found in its session.
samples="$(node "$here/replay.ts" "$tmp/sessions" --vault /vault --samples)"
grep -qF "H7 stale push-pushed	a.jsonl	s2	Everything is pushed." <<<"$samples" || { echo "missing stale push sample"; exit 1; }
grep -qF "H8 edit	sub/b.jsonl	q2	y.md" <<<"$samples" || { echo "missing vault edit sample"; exit 1; }
echo "replay: ok"
