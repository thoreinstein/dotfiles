{ config, lib, pkgs, username, ... }:
let
  userBin = "/etc/profiles/per-user/${username}/bin";
  # Claude commands carry YAML frontmatter with `description` only; Antigravity
  # skills also require `name`.
  fromClaudeCommand = name: file:
    "---\nname: ${name}\n" + lib.removePrefix "---\n" (builtins.readFile file);
in
{
  # Personal Antigravity CLI setup. Work MCPs and skills (modules/home/work.nix)
  # stay out for the same reason as Claude Code: work sessions run in pi.
  programs.antigravity-cli = {
    enable = true;
    mutableSettings = true;

    # Pulls context7, remote exa, and grep_app from programs.mcp.servers
    # (modules/home/mcp.nix).
    enableMcpIntegration = true;

    # Explicit personal/shared allowlist from config.mcpServers so work.nix
    # entries (jira, glean, firehydrant) never leak in on the work host, and
    # mcp.json's stdio exa ($EXA_API_KEY isn't expanded by agy) yields to the
    # remote exa URL from programs.mcp.servers.
    # agy launches servers with a minimal PATH, so the bare `codegraph` and
    # `npx` (which needs node) from mcp.json get profile paths here.
    mcpServers = lib.getAttrs [ "codegraph" "obsidian-mcp" ] config.mcpServers // {
      codegraph = config.mcpServers.codegraph // {
        command = "${userBin}/codegraph";
        env.PATH = "${userBin}:/usr/bin:/bin";
      };
      obsidian-mcp = config.mcpServers.obsidian-mcp // {
        command = "${userBin}/npx";
        env.PATH = "${userBin}:/usr/bin:/bin";
      };
      # Installed via Homebrew (modules/darwin/homebrew.nix), which isn't on
      # non-interactive PATH.
      engram = {
        type = "stdio";
        command = "/opt/homebrew/bin/engram";
        args = [ "mcp" ];
      };
    };

    settings = {
      agentMode = "auto";
      altScreenMode = "always";
      # Inherit Ghostty's Rose Pine palette.
      colorScheme = "terminal";
    };

    # Shared ticket rules; the module writes ~/.gemini/GEMINI.md.
    context.GEMINI = ./agents/tickets.md;

    permissions = {
      # Read-only forms only, matching modules/home/claude.nix. `command(...)` is
      # a token-prefix match in Antigravity, so bare `command(git branch)` is
      # omitted because it would also match `git branch -D`.
      allow = [
        "command(gh pr view)"
        "command(gh pr list)"
        "command(gh pr diff)"
        "command(gh pr checks)"
        "command(gh pr status)"
        "command(git status)"
        "command(git log)"
        "command(git diff)"
        "command(git branch --show-current)"
        "command(git branch --list)"
        "command(git branch -a)"
        "command(git branch -r)"
        "command(git branch -vv)"
        "command(ls)"
        "command(grep)"
        "command(rg)"
        "command(rtk)"
        "mcp(codegraph/*)"
        "mcp(context7/*)"
        "mcp(engram/*)"
        "mcp(exa/*)"
        "mcp(grep_app/*)"
        "mcp(obsidian-mcp/*)"
      ];
    };

    skills = {
      brain-dump = fromClaudeCommand "brain-dump" ./claude/commands/brain-dump.md;
      ci-fix = ./pi/skills/ci-fix/SKILL.md;
      compound = ./pi/skills/compound/SKILL.md;
      create-ticket = ./pi/skills/create-ticket/SKILL.md;
      docs-review = ./pi/skills/docs-review/SKILL.md;
      plan-review = ./pi/skills/plan-review/SKILL.md;
      pr-comments = ./pi/skills/pr-comments/SKILL.md;
      pr-review = ./pi/skills/pr-review/SKILL.md;
      rebase = ./pi/skills/rebase/SKILL.md;
      synthesize = fromClaudeCommand "synthesize" ./claude/commands/synthesize.md;
      ticket-implement = ./pi/skills/ticket-implement/SKILL.md;
      ticket-plan = ./pi/skills/ticket-plan/SKILL.md;
      ticket-pr = ./pi/skills/ticket-pr/SKILL.md;
      wrap-up = ./pi/skills/wrap-up/SKILL.md;
    };
  };

  # Antigravity hooks live in the shared ~/.gemini/config/hooks.json (not
  # ~/.gemini/antigravity-cli/hooks.json). SessionStart is flat; PreToolUse wraps
  # handlers in { matcher, hooks }. Hook processes run in ~/.gemini/config
  # with a minimal PATH when spawned by the daemon, so use profile paths and read
  # cwd from the stdin JSON payload.
  home.file.".gemini/config/hooks.json".text = builtins.toJSON {
    agent-resume = {
      SessionStart = [
        {
          type = "command";
          command = ''
            eval "$(${pkgs.jq}/bin/jq -r '@sh "id=\(.conversationId // "") dir=\(.cwd // .workspacePaths[0] // "")"')"
            # agent-resume calls tmux; the daemon's PATH does not include the profile.
            [ -n "$id" ] && [ -n "$dir" ] && PATH="${userBin}:$PATH" ${userBin}/agent-resume record agy "$id" "$dir"
            printf '{}\n'
          '';
        }
      ];
    };
    git-bypass-guard = {
      PreToolUse = [
        {
          # Every tool: the script itself picks out shell calls (run_command,
          # shell_exec, any case), so no shell tool name slips past the matcher.
          matcher = "*";
          hooks = [
            {
              type = "command";
              command = "${userBin}/git-bypass-guard";
            }
          ];
        }
      ];
    };
    work-guard = {
      PreToolUse = [
        {
          matcher = "*";
          hooks = [
            {
              type = "command";
              command = "${userBin}/claude-work-guard";
            }
          ];
        }
      ];
    };
  };
}
