#!/usr/bin/env bash
#
# Tests for claude-work-guard: which tool calls it denies and which it lets through.
#
# Usage: ./test_claude_work_guard.sh   (needs jq, grep and tr on PATH)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GUARD="$SCRIPT_DIR/claude-work-guard"
FAILED=0

# verdict <tool> <tool_input json> [cwd] prints "deny", "allow", or "error" when the
# guard exits nonzero (callers such as recall can't tell an allow from a crash then).
verdict() {
  local out
  if ! out="$(jq -n --arg t "$1" --argjson i "$2" --arg c "${3:-/Users/me/src/thoreinstein/dotfiles}" \
    '{tool_name: $t, tool_input: $i, cwd: $c}' | bash "$GUARD")"; then
    echo error
    return
  fi
  if [[ -z "$out" ]]; then echo allow; else jq -r '.hookSpecificOutput.permissionDecision' <<<"$out"; fi
}

expect() {
  local want="$1" got
  shift
  got="$(verdict "$@")"
  if [[ "$got" != "$want" ]]; then
    echo "FAIL: want $want, got $got: $*"
    FAILED=$((FAILED + 1))
  fi
}

E=mcp__plugin_engram_engram__
# engram: personal projects and unscoped calls pass
expect allow "${E}mem_search" '{"query":"x"}'
expect allow "${E}mem_search" '{"query":"x","project":"dotfiles"}'
expect allow mcp__engram__mem_save '{"title":"t","content":"c","project":"obsidian-mcp"}'
expect allow "${E}mem_context" '{}'
# engram: work projects, all_projects, id lookups and work directories do not
expect deny "${E}mem_search" '{"query":"x","project":"tf-env-saas-v2"}'
expect deny mcp__engram__mem_search '{"query":"x","project":"saas"}'
expect deny "${E}mem_search" '{"query":"x","all_projects":true}'
expect allow "${E}mem_search" '{"query":"x","all_projects":false}'
expect deny "${E}mem_get_observation" '{"id":7}'
expect deny "${E}mem_timeline" '{"observation_id":7}'
expect deny "${E}mem_save" '{"title":"t","content":"c","cwd":"/Users/me/src/forgecloud/saas/master"}'
expect deny "${E}mem_search" '{"query":"x"}' /Users/me/src/forgecloud/saas/master
expect deny "${E}mem_update" '{"id":1,"expected_project":"workbench-x"}'

# vault via obsidian-mcp
expect allow mcp__obsidian-mcp__obsidian_read_note '{"file_path":"Engineering/Patterns/Foo.md"}'
expect allow mcp__obsidian-mcp__obsidian_read_note '{"file_path":"working/thoreinstein/workbench/workbench-42/ticket.md"}'
expect allow mcp__obsidian-mcp__obsidian_read_note '{"file_path":"projects/thoreinstein/dotfiles/plans/x.md"}'
expect allow mcp__obsidian-mcp__obsidian_read_note '{"file_path":"engram/dotfiles/note.md"}'
expect allow mcp__obsidian-mcp__obsidian_search_notes '{"query":"x"}'
expect deny mcp__obsidian-mcp__obsidian_read_note '{"file_path":"working/forgecloud/tf-env-saas-v2/FRAAS-36446/ticket.md"}'
expect deny mcp__obsidian-mcp__obsidian_read_note '{"file_path":"projects/forgecloud/self-review/log.md"}'
expect deny mcp__obsidian-mcp__obsidian_read_note '{"file_path":"Working/ForgeCloud/x.md"}'
expect deny mcp__obsidian-mcp__obsidian_read_note '{"file_path":"engram/tf-env-saas-v2/x.md"}'
expect deny mcp__obsidian-mcp__obsidian_read_note '{"file_path":"engram/_sessions/foo.md"}'
expect deny mcp__obsidian-mcp__obsidian_list_notes '{"folder":"working"}'
expect deny mcp__obsidian-mcp__obsidian_list_notes '{"folder":"projects"}'
expect deny mcp__obsidian-mcp__obsidian_list_notes '{"subfolder":"engram"}'
expect deny mcp__obsidian-mcp__obsidian_move_note '{"source_path":"Notes/a.md","dest_path":"projects/forgecloud/inc/a.md"}'
expect deny mcp__obsidian-mcp__obsidian_read_note '{"file_path":"/Users/me/Documents/second_brain/working/forgecloud/self-review/log.md"}'
expect deny mcp__obsidian-mcp__obsidian_read_note '{"file_path":"ForgeRock/ADRs/ADR-002.md"}'
expect deny mcp__obsidian-mcp__obsidian_list_notes '{"folder":"ForgeRock"}'
expect deny Read '{"file_path":"/Users/me/Documents/second_brain/ForgeRock/x.md"}'
expect allow mcp__obsidian-mcp__obsidian_read_note '{"file_path":"Presentations/proposals/x.md"}'

# built-in file tools
expect allow Read '{"file_path":"/Users/me/src/thoreinstein/dotfiles/README.md"}'
expect allow Read '{"file_path":"/Users/me/Documents/second_brain/working/thoreinstein/workbench/notes.md"}'
expect allow Read '{"file_path":"/Users/me/Documents/second_brain/projects/thoreinstein/pi/extension-opportunities.md"}'
expect allow Read '{"file_path":"/Users/me/Documents/second_brain/projects/thoreinstein/ticket-factory/intervention-analysis.md"}'
expect allow Read '{"file_path":"/Users/me/Documents/second_brain/projects/thoreinstein/dotfiles/plans/x.md"}'
expect deny Read '{"file_path":"/Users/me/src/forgecloud/saas/master/README.md"}'
expect deny Edit '{"file_path":"/Users/me/Documents/second_brain/working/forgecloud/tf-env-saas-v2/onboarding-audit.md"}'
expect deny Grep '{"pattern":"x","path":"/Users/me/Documents/second_brain/engram/saas"}'
expect deny Glob '{"pattern":"**/*.tf","path":"/Users/me/src/forgecloud/tf-env-saas-v2/main"}'

# Bash
expect allow Bash '{"command":"git status"}'
expect allow Bash '{"command":"cat ~/Documents/second_brain/projects/thoreinstein/obsidian-mcp/plan.md"}'
expect deny Bash '{"command":"cd ~/src/forgecloud/saas/master && ls"}'
expect deny Bash '{"command":"cat ~/Documents/second_brain/working/forgecloud/tf-env-saas-v2/FRAAS-36446/ticket.md"}'
expect deny Bash '{"command":"cat ~/Documents/second_brain/projects/forgecloud/self-review/log.md"}'
expect deny Bash '{"command":"ls /Users/me/Documents/second_brain/engram/tf-env-images"}'

# Antigravity PreToolUse payloads ({toolCall: {name, args}, cwd})
verdict_agy() {
  local out
  if ! out="$(jq -n --arg t "$1" --argjson a "$2" --arg c "${3:-/Users/me/src/thoreinstein/dotfiles}" \
    '{toolCall: {id: "call_1", name: $t, args: $a}, cwd: $c}' | bash "$GUARD")"; then
    echo error
    return
  fi
  # {} means no objection; the guard never answers an explicit allow.
  jq -r 'if . == {} then "allow" else .decision // "error" end' <<<"$out"
}

expect_agy() {
  local want="$1" got
  shift
  got="$(verdict_agy "$@")"
  if [[ "$got" != "$want" ]]; then
    echo "FAIL (agy): want $want, got $got: $*"
    FAILED=$((FAILED + 1))
  fi
}

expect_agy allow call_mcp_tool '{"ServerName":"engram","ToolName":"mem_search","Arguments":{"query":"x","project":"dotfiles"}}'
expect_agy allow mcp_tool '{"serverName":"engram","toolName":"mem_search","arguments":{"query":"x","project":"dotfiles"}}'
expect_agy allow call_mcp_tool '{"ServerName":"engram","ToolName":"mem_stats","Arguments":"{\"project\":\".gemini\"}"}'
expect_agy deny call_mcp_tool '{"ServerName":"engram","ToolName":"mem_search","Arguments":{"query":"x","project":"saas"}}'
expect_agy deny mcp_tool '{"serverName":"engram","toolName":"mem_search","arguments":{"query":"x","all_projects":true}}'
expect_agy deny call_mcp_tool '{"ServerName":"engram","ToolName":"mem_search","Arguments":{"query":"x","all_projects":true}}'
expect_agy deny call_mcp_tool '{"ServerName":"engram","ToolName":"mem_get_observation","Arguments":{"id":7}}'
expect_agy deny call_mcp_tool '{"ServerName":"engram","ToolName":"mem_search","Arguments":{"query":"x"}}' /Users/me/src/forgecloud/saas/master
expect_agy allow call_mcp_tool '{"ServerName":"obsidian-mcp","ToolName":"obsidian_read_note","Arguments":{"file_path":"Engineering/Patterns/Foo.md"}}'
expect_agy allow call_mcp_tool '{"ServerName":"obsidian-mcp","ToolName":"obsidian_read_note","Arguments":{"file_path":"working/thoreinstein/workbench/workbench-42/plan.md"}}'
expect_agy deny call_mcp_tool '{"ServerName":"obsidian-mcp","ToolName":"obsidian_read_note","Arguments":{"file_path":"working/forgecloud/tf-env-saas-v2/FRAAS-36446/ticket.md"}}'
expect_agy deny read_resource '{"ServerName":"obsidian-mcp","Uri":"ForgeRock/ADRs/ADR-002.md"}'
expect_agy allow read_file '{"Path":"/Users/me/src/thoreinstein/dotfiles/README.md"}'
expect_agy allow view_file '{"absolutePath":"/Users/me/src/thoreinstein/dotfiles/README.md"}'
expect_agy deny read_file '{"Path":"/Users/me/src/forgecloud/saas/master/README.md"}'
expect_agy deny view_file '{"absolutePath":"/Users/me/src/forgecloud/saas/master/README.md"}'
expect_agy deny file_change '{"targetFile":"/Users/me/Documents/second_brain/ForgeRock/x.md"}'
expect_agy deny edit_file '{"Path":"/Users/me/Documents/second_brain/working/forgecloud/tf-env-saas-v2/onboarding-audit.md","Target":"a","Replacement":"b"}'
expect_agy deny write_file '{"Path":"/Users/me/Documents/second_brain/projects/forgecloud/self-review/log.md","Content":"x"}'
expect_agy allow run_command '{"CommandLine":"git status"}'
expect_agy deny run_command '{"CommandLine":"cd ~/src/forgecloud/saas/master && ls"}'
expect_agy deny run_command '{"CommandLine":"cat ~/Documents/second_brain/working/forgecloud/tf-env-saas-v2/FRAAS-36446/ticket.md"}'
expect_agy deny run_command '{"CommandLine":"git status"}' /Users/me/src/forgecloud/saas/master
expect_agy deny run_command '{"CommandLine":"cat README.md","Cwd":"/Users/me/src/forgecloud/saas/master"}'
expect_agy deny shell_exec '{"command":"ls","cwd":"/Users/me/src/forgecloud/saas"}'
expect_agy allow run_command '{"CommandLine":"ls","Cwd":"/Users/me/src/thoreinstein/dotfiles"}'
# MCP servers without their own case: work cwd or any work path argument
expect_agy deny call_mcp_tool '{"ServerName":"codegraph","ToolName":"codegraph_explore","Arguments":{"projectPath":"/Users/me/src/forgecloud/saas/master","query":"auth"}}'
expect_agy deny call_mcp_tool '{"ServerName":"codegraph","ToolName":"codegraph_explore","Arguments":{"query":"auth"}}' /Users/me/src/forgecloud/saas/master
expect_agy allow call_mcp_tool '{"ServerName":"codegraph","ToolName":"codegraph_explore","Arguments":{"projectPath":"/Users/me/src/thoreinstein/dotfiles","query":"auth"}}'
expect deny mcp__codegraph__codegraph_explore '{"projectPath":"/Users/me/src/forgecloud/saas/master","query":"auth"}'
expect allow mcp__codegraph__codegraph_explore '{"query":"auth"}'
# agy file tools with other argument names
expect_agy deny view_code_item '{"File":"/Users/me/src/forgecloud/saas/master/auth.go","NodePath":"Login"}'
expect_agy deny grep_search '{"Query":"x","Includes":["/Users/me/src/forgecloud/saas/**"]}'
expect_agy deny view_file_outline '{"File":"/Users/me/Documents/second_brain/working/forgecloud/tf-env-saas-v2/FRAAS-36446/ticket.md"}'
expect_agy allow view_code_item '{"File":"/Users/me/src/thoreinstein/dotfiles/flake.nix","NodePath":"x"}'
expect_agy deny send_command_input '{"CommandId":"1","Input":"cat ~/Documents/second_brain/working/forgecloud/tf-env-saas-v2/FRAAS-36446/ticket.md\n"}'
expect_agy deny grep_search '{"Query":"x","Includes":["ForgeRock/**"]}'
expect_agy allow send_command_input '{"CommandId":"1","Input":"cat ~/Documents/second_brain/Engineering/Patterns/Foo.md\n"}'
expect_agy deny send_command_input '{"CommandId":"1","Input":"cat ~/Documents/Second_Brain/Working/ForgeCloud/x.md\n"}'
expect_agy deny send_command_input '{"CommandId":"1","Input":"cat ~/Documents/second_brain/Engineering/../working/forgecloud/x.md\n"}'
expect_agy deny send_command_input '{"CommandId":"1","Input":"cat ~/Documents/second_brain/w\"ork\"ing/forgecloud/x.md\n"}'
expect_agy allow write_to_file '{"TargetFile":"/Users/me/src/thoreinstein/dotfiles/notes.md","CodeContent":"working on it\nengram notes later"}'
# Claude: a session opened in a work directory gets no file or shell tools
expect deny Read '{"file_path":"/Users/me/src/thoreinstein/dotfiles/README.md"}' /Users/me/src/forgecloud/x
expect deny Bash '{"command":"ls"}' /Users/me/src/forgecloud/x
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
echo "claude-work-guard: ok"
