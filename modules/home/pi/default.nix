{ config, lib, pkgs, ... }:
let
  # Tool shorthands from zsh that agents type too. Aliases that swap a standard command
  # (cat -> bat, ls -> eza) stay out: they change output the agent parses.
  agentAliases = lib.getAttrs [ "k" "tf" "tg" ] config.programs.zsh.shellAliases;

  # pi keeps MCP tools inside codemode by default; direct exposure declares
  # codegraph_explore beside read/bash (as mcp__codegraph__codegraph_explore)
  # so pi actually reaches for it.
  piMcpJson = builtins.toJSON {
    mcpServers = config.mcpServers // {
      codegraph = config.mcpServers.codegraph // {
        toolExposure.codegraph_explore = "direct";
      };
    };
  };

  # Installed wherever pi is, ticket workflow skills included. Skills that stay
  # machine-local are files in ~/.pi/agent/skills/, not in this repo.
  skills = [ "adversarial-review" "ci-fix" "comment-best-practices" "compound" "create-ticket" "docs-review" "how-to-write-a-sentence" "plan-review" "pr-comments" "pr-review" "ticket-implement" "ticket-plan" "ticket-pr" "wrap-up" ];

  # pi-guard imports ./judge.ts, so both go in one folder extension; its package.json names
  # the entry file, and judge.ts is not loaded as an extension of its own.
  piGuard = pkgs.runCommand "pi-guard-extension" { } ''
    mkdir $out
    cp ${./pi-guard.ts} $out/pi-guard.ts
    cp ${./judge.ts} $out/judge.ts
    echo '{"name":"pi-guard","private":true,"pi":{"extensions":["./pi-guard.ts"]}}' > $out/package.json
  '';
in
{
  programs.pi-coding-agent = {
    enable = true;

    # The npm: and git: packages below (plus the one bare https://…git entry)
    # are fetched by pi at runtime and need node, bun, and git on pi's PATH.
    # The module wraps pi with --suffix, so an interactive shell's own bun
    # still takes precedence.
    extraPackages = [
      pkgs.nodejs
      pkgs.bun
      pkgs.git
    ];

    # pi's context is one file, so the shared ticket rules (modules/home/agents/
    # tickets.md, also imported by Claude and Antigravity) are concatenated at
    # build time. Claude and Antigravity get the same file through their own
    # context wiring.
    context = pkgs.writeText "pi-agents" (
      builtins.readFile ./AGENTS.md + "\n" + builtins.readFile ../agents/tickets.md
    );

    settings = {
      defaultTools = [ "+codemode" ];
      hideThinkingBlock = true;
      tuiMode = "fullscreen";
      collapseChangelog = true;
      quietStartup = true;
      enableInstallTelemetry = false;
      defaultThinkingLevel = "medium";
      showCacheMissNotices = true;
      externalEditor = "nvim";

      # pi runs each command with a non-interactive `bash -c`: no aliases, and no direnv hook,
      # so a worktree's .envrc (mise tools, env vars) never loads after a cd. Load both per command,
      # and again after any cd inside it (`cd worktree && tg plan`).
      shellCommandPrefix = ''
        shopt -s expand_aliases
        source ~/.pi/agent/bash_aliases
        cd() { builtin cd "$@" && eval "$(direnv export bash 2>/dev/null)"; }
        eval "$(direnv export bash 2>/dev/null)"'';

      warnings.anthropicExtraUsage = true;


      packages = [
        "git:github.com/apmantza/pi-lens"
        "git:github.com/ibragim-bad/evals-from-sessions"
        "git:github.com/thoreinstein/pi-obsidian"
        "npm:@firstpick/pi-extension-tools"
        "npm:@juicesharp/rpiv-ask-user-question"
        "npm:@narumitw/pi-starship"
        "npm:@nicknisi/pi-handoff"
        "npm:pi-background-tasks"
        "npm:pi-ci-status"
        "npm:pi-rewind"
        "npm:pi-rtk-optimizer"
        "npm:pi-split-view"
      ];
    };

    models = {
      "$schema" = "https://pi.dev/schemas/models.schema.json";
    };
  };
  home = {
    # pi-background-tasks: background shell jobs only. pi-guard checks bg_run, but not the
    # delegate, fusion and attested child agents, and attribution changes Anthropic OAuth requests.
    sessionVariables = {
      PI_BG_FEATURES = "process";
      PI_BG_DISABLE_UPDATE_CHECK = "1";
      PI_MEMORY_SNAPSHOT = "per-turn";
      PI_MEMORY_SUMMARIZE_TRANSITIONS = "1";
    };

    file = lib.genAttrs' skills
      (name: lib.nameValuePair ".pi/agent/skills/${name}/SKILL.md" { source = ./skills/${name}/SKILL.md; })
    // {
      ".pi/agent/bash_aliases".text = lib.concatStrings (
        lib.mapAttrsToList (n: v: "alias ${n}=${lib.escapeShellArg v}\n") agentAliases
      );
      # pi >= 0.99 reads native MCP config from here
      ".pi/agent/mcp.json".text = piMcpJson;
      ".pi/agent/APPEND_SYSTEM.md".source = ./APPEND_SYSTEM.md;
      ".pi/agent/extensions/agent-resume.ts".source = ./agent-resume.ts;
      ".pi/agent/extensions/pi-claims.ts".source = ./pi-claims.ts;
      ".pi/agent/extensions/pi-doctor.ts".source = ./pi-doctor.ts;
      ".pi/agent/extensions/pi-guard".source = piGuard;
      ".pi/agent/extensions/pi-notify.ts".source = ./pi-notify.ts;
      ".pi/agent/extensions/recall.ts".source = ./recall.ts;
    };

    # pi-starship refuses a symlinked settings file, so copy it in as a regular file.
    activation.piStarshipConfig = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
      run rm -f "$HOME/.pi/agent/pi-starship.toml"
      run install -m 644 ${./starship.toml} "$HOME/.pi/agent/pi-starship.toml"
    '';
  };
}
