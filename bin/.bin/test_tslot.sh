#!/usr/bin/env bash

set -euo pipefail

# Tests for tslot (tmux session slots). Each test runs against its own tmux server
# under a throwaway TMUX_TMPDIR, never the user's.
#
# Usage: ./test_tslot.sh

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TSLOT="$SCRIPT_DIR/tslot"
TEST_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/tslot_test.XXXXXX")"
FAILED_TESTS=0
TOTAL_TESTS=0

RED='\033[0;31m'
GREEN='\033[0;32m'
NC='\033[0m'

# Never touch the server this script may be running inside.
unset TMUX TMUX_PANE

# shellcheck disable=SC2329  # Invoked via trap
cleanup() {
  for d in "$TEST_ROOT"/*/; do
    TMUX_TMPDIR="$d" tmux kill-server 2>/dev/null || true
  done
  rm -rf "$TEST_ROOT" 2>/dev/null || true
}
trap cleanup EXIT

# Fresh HOME, tmux socket dir and aerospace stub for one test.
setup() {
  TEST_DIR="$(mktemp -d "$TEST_ROOT/t.XXXXXX")"
  export HOME="$TEST_DIR" TMUX_TMPDIR="$TEST_DIR" XDG_STATE_HOME="$TEST_DIR/state"
  # tslot runs this fake directly. An absolute bash path, since CI's Linux sandbox has no /usr/bin/env.
  cat >"$TEST_DIR/aerospace" <<EOF
#!$(command -v bash)
echo "\$*" >>"$TEST_DIR/aero.log"
EOF
  chmod +x "$TEST_DIR/aerospace"
  export TSLOT_AEROSPACE="$TEST_DIR/aerospace"
}

new() { tmux -f /dev/null new-session -d -s "$1" -c "$HOME"; }
slot() { bash "$TSLOT" get "$1"; }

run_test() {
  local name="$1"
  echo -n "Running test: $name... "
  TOTAL_TESTS=$((TOTAL_TESTS + 1))
  setup
  local rc=0
  # Outside any if/&& so set -e still applies inside the test.
  set +e
  (set -e; "$name") >"$TEST_DIR/out.log" 2>&1
  rc=$?
  set -e
  if [[ $rc -eq 0 ]]; then
    echo -e "${GREEN}PASS${NC}"
  else
    echo -e "${RED}FAIL${NC}"
    sed 's/^/    /' "$TEST_DIR/out.log"
    FAILED_TESTS=$((FAILED_TESTS + 1))
  fi
  tmux kill-server 2>/dev/null || true
}

expect() {
  if [[ "$1" != "$2" ]]; then
    echo "expected [$2], got [$1]"
    return 1
  fi
}

# shellcheck disable=SC2329  # Test functions are invoked by name
test_assign_lowest_free() {
  new a
  new "b [x]"
  bash "$TSLOT" assign a
  bash "$TSLOT" assign "b [x]"
  expect "$(slot a)" 1
  expect "$(slot "b [x]")" 2
}

# shellcheck disable=SC2329
test_assign_sets_session_option() {
  new a
  bash "$TSLOT" assign a
  expect "$(tmux show-options -qv -t =a: @slot)" 1
}

# shellcheck disable=SC2329
test_pinned_never_slotted() {
  new home
  new "dotfiles [dotfiles]"
  bash "$TSLOT" assign home
  bash "$TSLOT" assign "dotfiles [dotfiles]"
  expect "$(slot home)" ""
  expect "$(slot "dotfiles [dotfiles]")" ""
}

# shellcheck disable=SC2329
test_sticky_across_restart() {
  new a
  new b
  bash "$TSLOT" assign a
  bash "$TSLOT" assign b
  local pid
  pid=$(tmux display-message -p '#{pid}')
  tmux kill-server
  # kill-server returns before the server exits; a new session can still reach the dying one.
  for _ in {1..100}; do
    kill -0 "$pid" 2>/dev/null || break
    sleep 0.05
  done
  new b
  bash "$TSLOT" assign b
  new a
  bash "$TSLOT" assign a
  expect "$(slot a)" 1
  expect "$(slot b)" 2
  expect "$(tmux show-options -qv -t =b: @slot)" 2
}

# shellcheck disable=SC2329
test_dead_slot_reused() {
  new a
  new b
  bash "$TSLOT" assign a
  bash "$TSLOT" assign b
  tmux kill-session -t =a
  new c
  bash "$TSLOT" assign c
  expect "$(slot c)" 1
  expect "$(slot b)" 2
}

# shellcheck disable=SC2329
test_cap_nine() {
  local i
  for i in 1 2 3 4 5 6 7 8 9 10; do
    new "s$i"
    bash "$TSLOT" assign "s$i"
  done
  expect "$(slot s9)" 9
  expect "$(slot s10)" ""
}

# shellcheck disable=SC2329
test_sync_past_nine_no_stall() {
  local i start
  for i in 1 2 3 4 5 6 7 8 9 10 11 12; do new "s$i"; done
  start=$SECONDS
  bash "$TSLOT" sync
  # Sync forks ~200 times here (2-6s in the nix sandbox); the limit only catches a hang.
  [[ $((SECONDS - start)) -lt 30 ]] || { echo "sync took $((SECONDS - start))s"; return 1; }
}

# shellcheck disable=SC2329
test_restart_first_session_no_steal() {
  # Saved slots, and a resurrect save that will bring a and b back.
  mkdir -p "$XDG_STATE_HOME/tslot" "$HOME/.local/share/tmux/resurrect"
  printf '1\ta\n2\tb\n' >"$XDG_STATE_HOME/tslot/slots"
  printf 'pane\ta\t1\npane\tb\t1\n' >"$HOME/.local/share/tmux/resurrect/last"
  new 0
  bash "$TSLOT" assign 0
  new b
  bash "$TSLOT" assign b
  new a
  bash "$TSLOT" assign a
  expect "$(slot a)" 1
  expect "$(slot b)" 2
  expect "$(slot 0)" 3
}

# shellcheck disable=SC2329
test_stale_lock_concurrent() {
  local i failed=0
  mkdir -p "$XDG_STATE_HOME/tslot"
  touch "$XDG_STATE_HOME/tslot/slots.lock"  # left behind by a killed run
  for i in 1 2 3 4 5 6 7 8 9; do new "c$i"; done
  for i in 1 2 3 4 5 6 7 8 9; do bash "$TSLOT" assign "c$i" & done
  for i in 1 2 3 4 5 6 7 8 9; do wait -n || failed=1; done
  expect "$failed" 0
  expect "$(for i in 1 2 3 4 5 6 7 8 9; do slot "c$i"; done | sort -n | tr '\n' ' ')" "1 2 3 4 5 6 7 8 9 "
}

# shellcheck disable=SC2329
test_go_no_server_no_create() {
  bash "$TSLOT" go home
  if tmux has-session 2>/dev/null; then echo "server started"; return 1; fi
  grep -qx "workspace T" "$TEST_DIR/aero.log"
}

# shellcheck disable=SC2329
test_exact_name() {
  new "saas [x]"
  bash "$TSLOT" assign "saas [x]"
  new saas
  bash "$TSLOT" assign saas
  expect "$(slot "saas [x]")" 1
  expect "$(slot saas)" 2
}

# shellcheck disable=SC2329
test_dotted_name_live() {
  # "=next.js [main]" without a trailing colon reads .js as a window, so the
  # session looks dead and its slot gets handed out again.
  new "next.js [main]"
  bash "$TSLOT" assign "next.js [main]"
  new c
  bash "$TSLOT" assign c
  expect "$(slot "next.js [main]")" 1
  expect "$(slot c)" 2
}

# shellcheck disable=SC2329
test_concurrent_assign() {
  local i
  for i in 1 2 3 4 5; do new "c$i"; done
  for i in 1 2 3 4 5; do bash "$TSLOT" assign "c$i" & done
  wait
  expect "$(for i in 1 2 3 4 5; do slot "c$i"; done | sort -n | tr '\n' ' ')" "1 2 3 4 5 "
}

# shellcheck disable=SC2329
test_sync_assigns_all() {
  new a
  new b
  new home
  bash "$TSLOT" sync
  expect "$(for s in a b; do slot "$s"; done | sort -n | tr '\n' ' ')" "1 2 "
  expect "$(slot home)" ""
}

# shellcheck disable=SC2329
test_go_no_client() {
  new a
  bash "$TSLOT" assign a
  bash "$TSLOT" go 1
  grep -qx "workspace T" "$TEST_DIR/aero.log"
}

# shellcheck disable=SC2329
test_go_empty_slot() {
  bash "$TSLOT" go 5
  grep -qx "workspace T" "$TEST_DIR/aero.log"
}

# shellcheck disable=SC2329
test_go_creates_home() {
  new a
  bash "$TSLOT" go home
  tmux has-session -t =home
  expect "$(tmux display-message -p -t =home: '#{pane_current_path}')" "$(cd "$HOME" && pwd -P)"
}

# shellcheck disable=SC2329
test_go_rejects_bad_target() {
  local err
  if err=$(bash "$TSLOT" go 0 2>&1); then return 1; fi
  [[ "$err" == *usage* ]]
  if err=$(bash "$TSLOT" go nope 2>&1); then return 1; fi
  [[ "$err" == *usage* ]]
}

# shellcheck disable=SC2329
test_set_moves_and_frees_old() {
  new a
  new b
  bash "$TSLOT" assign a
  bash "$TSLOT" assign b
  bash "$TSLOT" set a 5
  expect "$(slot a)" 5
  expect "$(slot b)" 2
  expect "$(tmux show-options -qv -t =a: @slot)" 5
  new c
  bash "$TSLOT" assign c
  expect "$(slot c)" 1
}

# shellcheck disable=SC2329
test_set_unslots_holder() {
  new a
  new "b [x]"
  bash "$TSLOT" assign a
  bash "$TSLOT" assign "b [x]"
  bash "$TSLOT" set a 2
  expect "$(slot a)" 2
  expect "$(slot "b [x]")" ""
  expect "$(tmux show-options -qv -t "=b [x]:" @slot)" ""
}

# shellcheck disable=SC2329
test_set_rejects_bad_input() {
  local err
  new a
  new home
  if err=$(bash "$TSLOT" set a 0 2>&1); then return 1; fi
  [[ "$err" == *usage* ]]
  if bash "$TSLOT" set home 3 2>/dev/null; then return 1; fi
  expect "$(slot home)" ""
}

# shellcheck disable=SC2329
test_switch_no_server_no_create() {
  bash "$TSLOT" switch a
  if tmux has-session 2>/dev/null; then echo "server started"; return 1; fi
  grep -qx "workspace T" "$TEST_DIR/aero.log"
}

# shellcheck disable=SC2329
test_switch_missing_session() {
  new a
  bash "$TSLOT" switch b
  grep -qx "workspace T" "$TEST_DIR/aero.log"
}

# shellcheck disable=SC2329
test_switch_exact_name() {
  new "api [x]"
  bash "$TSLOT" switch "api [x]"  # no client attached: exits 0 after focusing T
  grep -qx "workspace T" "$TEST_DIR/aero.log"
}

# shellcheck disable=SC2329
test_switch_requires_name() {
  local err
  if err=$(bash "$TSLOT" switch 2>&1); then return 1; fi
  [[ "$err" == *usage* ]]
}

# shellcheck disable=SC2329
test_shellcheck() {
  command -v shellcheck >/dev/null || return 0
  shellcheck "$TSLOT"
}

echo "Running tslot tests..."
for t in $(declare -F | awk '{print $3}' | grep '^test_'); do
  run_test "$t"
done

echo
echo "Tests run: $TOTAL_TESTS, failed: $FAILED_TESTS"
[[ $FAILED_TESTS -eq 0 ]]
