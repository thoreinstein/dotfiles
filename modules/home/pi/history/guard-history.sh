#!/usr/bin/env bash
#
# guard-history - answer questions H1-H5 of the pi extension roadmap
# (vault: working/pi/extension-roadmap-2026-12-03.md) from pi-guard's log.
#
# Usage: guard-history.sh [guard-log.jsonl]   (default ~/.pi/agent/guard-log.jsonl)
#
# The log holds only calls that tripped a rule, so a retry that trips no rule
# is invisible here, and so is an MCP call the adapter backstop let through
# without asking. Those need the session files (H6-H9).
#
# shellcheck disable=SC2016  # the single-quoted $names are jq variables
set -euo pipefail

log="${1:-$HOME/.pi/agent/guard-log.jsonl}"
[[ -r "$log" ]] || { echo "guard-history: cannot read $log" >&2; exit 1; }

q() { jq -rs "$1" "$log"; }

# Shared definitions: seconds since epoch, and a command's family
# ("git status", "kubectl get", "ls") with leading `cd ...;` and env vars dropped.
defs='
def secs: .timestamp | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601;
def family:
  (.args.command // "")
  | sub("^\\s*((cd\\s+[^;&|]+|[A-Za-z_][A-Za-z0-9_]*=\\S*)\\s*(;|&&)?\\s*)+"; "")
  | split(" ") | map(select(length > 0)) as $t
  | ($t[0] // "" | split("/") | last) as $b
  | if ($b | IN("git", "gh", "kubectl", "gcloud", "docker", "nix", "make", "npm", "terraform", "tofu", "terragrunt", "tmux", "wb"))
       and (($t[1] // "-") | test("^[-/.~$]") | not)
    then "\($b) \($t[1])" else $b end;
'

echo "# guard log: $log"
q "$defs"'"records\t\(length)\nfrom\t\(map(.timestamp) | min)\nto\t\(map(.timestamp) | max)"'

echo
echo "## H1 after a user denial, what came next in the same session (within 120s)"
q "$defs"'
  [group_by(.session_id)[] | sort_by(.timestamp) | . as $s
   | range(0; length) as $i | $s[$i]
   | select(.answer == "deny" and .auto == false)
   | {d: ., n: $s[$i + 1]}
   | .soon = (.n != null and ((.n | secs) - (.d | secs)) <= 120)
   | .same = (.soon and ((.n.rules - (.n.rules - .d.rules)) | length > 0))]
  | "user denials\t\(length)",
    "next guard call within 120s\t\(map(select(.soon)) | length)",
    "  ... tripping a rule the denial tripped\t\(map(select(.same)) | length)",
    "  ... and then allowed\t\(map(select(.same and .n.answer == "allow")) | length)"'

echo
echo "## H2 loop prompts by command family (total, allowed, denied)"
q "$defs"'
  map(select(.rules | index("loop"))) | group_by(family)
  | map({f: (.[0] | family), a: map(select(.answer == "allow")) | length, d: map(select(.answer == "deny")) | length})
  | sort_by(-(.a + .d), .f)[] | "\(.a + .d)\t\(.a)\t\(.d)\t\(.f)"'

echo
echo "## H3 stops in the last user message before a guard call, and the calls made after them"
# Same rule as pi-guard isStop: the message opens with stop, halt or shut up.
q "$defs"'
  def isstop: ascii_downcase | sub("^[\\s\"'"'"'*_`>-]+"; "") | test("^((please|just|ok|okay|no|wait|hey|whoa|seriously|dude|now|god|damn|dammit|jfc|wtf|jesus|fuck|fucking|fuckin|i said( to)?|i told you( to)?)\\b[\\s,.!]*)*(stop|halt|shut\\s+up)\\b");
  map(select(.last_user_message != null))
  | (map(select(.last_user_message | isstop))) as $stops
  | (map(select((.last_user_message | isstop | not) and (.last_user_message | test("\\b(stop|halt)\\b"; "i")))) | unique_by(.session_id, .last_user_message)) as $mention
  | "guard calls after a stop\t\($stops | length)",
    ($stops[] | "  \(.timestamp)\t\(.session_id)\t\(.rules | join(","))\t\(.answer)"),
    "mentions stop later, not a stop\t\($mention | length)",
    ($mention[] | "  \(.timestamp)\t\(.session_id)\t\(.last_user_message | gsub("\\s+"; " ") | .[0:80])")'

echo
echo "## H4 MCP prompts by tool (total, allowed, denied, origins)"
echo "# silent backstop passes are not logged; the receipt gap itself needs session files"
q "$defs"'
  map(select(.mcp)) | group_by(.mcp.tool)
  | map({t: .[0].mcp.tool, n: length,
         a: map(select(.answer == "allow")) | length, d: map(select(.answer == "deny")) | length,
         o: (map(.mcp.origin // "?") | unique | join(","))})
  | sort_by(-.n, .t)[] | "\(.n)\t\(.a)\t\(.d)\t\(.o)\t\(.t)"'

echo
echo "## H5 records by rule (total, allowed, denied by user, denied automatically)"
q "$defs"'
  [.[] | .rules[] as $r | {r: $r, answer, auto}] | group_by(.r)
  | map({r: .[0].r, n: length,
         a: map(select(.answer == "allow")) | length,
         u: map(select(.answer == "deny" and .auto == false)) | length,
         x: map(select(.answer == "deny" and .auto == true)) | length})
  | sort_by(-.n, .r)[] | "\(.n)\t\(.a)\t\(.u)\t\(.x)\t\(.r)"'
