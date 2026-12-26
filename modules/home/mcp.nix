{ config
, pkgs
, lib
, ...
}:
let
  shared = (builtins.fromJSON (builtins.readFile ./mcp.json)).mcpServers;
  mcpJson = builtins.toJSON { inherit (config) mcpServers; };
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
  # npx installs a github: package on first launch (clone + npm install + build).
  # That can outlast pi's 60s MCP startup timeout, so install it at switch time.
  obsidianMcpSpec = lib.last shared."obsidian-mcp".args;
  # Stitch takes its API key as a header. mcp-remote bridges it to stdio and fills in the
  # placeholder itself, so the key stays out of its arguments, which any local user can list.
  # A script, not inline args: MCP clients expand ${VAR} in their own config.
  stitchMcp = pkgs.writeShellScript "stitch-mcp" ''
    STITCH_API_KEY=$(cat ${config.sops.secrets.stitch_api_key.path}) || exit 1
    export STITCH_API_KEY
    exec npx -y mcp-remote@0.19.1 https://stitch.googleapis.com/mcp --header 'X-Goog-Api-Key:''${STITCH_API_KEY}'
  '';
in
{
  options.mcpServers = lib.mkOption {
    type = lib.types.attrsOf lib.types.attrs;
    description = "MCP servers written to ~/.mcp.json and pi's mcp.json.";
  };

  config = {
    sops.secrets.stitch_api_key = { };

    mcpServers = shared // {
      stitch = {
        type = "stdio";
        command = "${stitchMcp}";
        args = [ ];
      };
    };

    programs.mcp = {
      enable = true;
      servers = {
        context7 = {
          url = "https://mcp.context7.com/mcp";
        };
        exa = {
          url = "https://mcp.exa.ai/mcp?tools=web_search_exa";
        };
        grep_app = {
          url = "https://mcp.grep.app";
        };
      };
    };

    # obsidian-mcp refuses every vault tool until it has a vault root. The config file reaches
    # every client (Claude Code, Claude Desktop, pi, recall); an env var in mcp.json would not.
    xdg.configFile."obsidian-mcp/config.json".text = builtins.toJSON {
      vault_path = "${config.home.homeDirectory}/Documents/second_brain";
    };

    home = {
      file = {
        ".mcp.json".text = mcpJson;
        # pi >= 0.99 reads native MCP config from here
        ".pi/agent/mcp.json".text = piMcpJson;
      };

      # The install also tells recall where obsidian-mcp's entry point landed (bin/recall reads
      # ~/.local/state/recall/obsidian-mcp), so recall runs it directly instead of through npx.
      # Skipped while the spec is unchanged and the recorded path still exists, so a switch stays
      # fast and works offline.
      activation.warmObsidianMcp = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        state="''${XDG_STATE_HOME:-$HOME/.local/state}/recall"
        if [ "$(cat "$state/obsidian-mcp.spec" 2>/dev/null)" != ${lib.escapeShellArg obsidianMcpSpec} ] \
          || [ ! -f "$(cat "$state/obsidian-mcp" 2>/dev/null)" ]; then
          if bin=$(PATH="${
            lib.makeBinPath [
              pkgs.nodejs
              pkgs.git
            ]
          }:$PATH" \
              ${pkgs.nodejs}/bin/npx -y -p ${lib.escapeShellArg obsidianMcpSpec} sh -c 'command -v obsidian-mcp') \
            && [ -n "$bin" ]; then
            run mkdir -p "$state"
            if [[ ! -v DRY_RUN ]]; then
              readlink -f "$bin" >"$state/obsidian-mcp"
              printf '%s\n' ${lib.escapeShellArg obsidianMcpSpec} >"$state/obsidian-mcp.spec"
            fi
          else
            echo "warning: could not install ${obsidianMcpSpec}; recall has no vault index until the next switch"
          fi
        fi
      '';

      activation.claudeDesktopMcp = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        cfg="$HOME/Library/Application Support/Claude/claude_desktop_config.json"
        if [ -f "$cfg" ]; then
          entries=$(${pkgs.jq}/bin/jq -n \
            --arg cmd "${pkgs.nodejs}/bin/npx" \
            --arg spec ${lib.escapeShellArg obsidianMcpSpec} \
            --arg path "${
              lib.makeBinPath [
                pkgs.nodejs
                pkgs.git
              ]
            }:/usr/bin:/bin" \
            --arg stitch "${stitchMcp}" \
            '{"obsidian-mcp": {command: $cmd, args: ["-y", $spec], env: {PATH: $path}},
              stitch: {command: $stitch, args: [], env: {PATH: $path}}}')
          tmp=$(mktemp "$(dirname "$cfg")/.claude_desktop_config.XXXXXX")
          # mealie, ynab and kroger are claude.ai connectors now; drop the old stdio entries a previous switch wrote.
          if [ -n "$entries" ] && ${pkgs.jq}/bin/jq --argjson e "$entries" '.mcpServers += $e | del(.mcpServers.mealie, .mcpServers.ynab, .mcpServers.kroger)' "$cfg" > "$tmp" && [ -s "$tmp" ]; then
            if cmp -s "$tmp" "$cfg"; then rm -f "$tmp"; else chmod 600 "$tmp"; run mv "$tmp" "$cfg"; fi
          else
            rm -f "$tmp"
            echo "warning: could not update Claude Desktop config; left unchanged"
          fi
        fi
      '';
    };
  };
}
