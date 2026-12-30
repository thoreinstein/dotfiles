# Personal machines only. Memory for Claude Code and Claude Desktop is the claude.ai Engram
# connector, which follows the account. Everything for the local engram is in work.nix.
{
  programs.claude-code.settings.permissions.allow = [
    "mcp__claude_ai_Engram__append_messages"
    "mcp__claude_ai_Engram__create_conversation"
    "mcp__claude_ai_Engram__get_conversation"
    "mcp__claude_ai_Engram__list_conversations"
    "mcp__claude_ai_Engram__memory_status"
    "mcp__claude_ai_Engram__search"
    "mcp__claude_ai_Engram__whoami"
  ];
}
