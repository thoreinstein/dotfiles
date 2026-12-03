#!/usr/bin/env bash
#
# test_guard_history - guard-history.sh on a synthetic log must match the
# hand-checked expected output.
#
# Usage: ./test_guard_history.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
cd "$here"
diff -u fixture-guard-history.expected <(bash guard-history.sh fixture-guard-log.jsonl)
echo "guard-history: ok"
