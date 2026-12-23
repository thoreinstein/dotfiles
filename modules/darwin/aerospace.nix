{ config, lib, pkgs, ... }:
let
  # Letters only. 1-9, G and D aren't workspaces: alt-1..9 / alt-g / alt-d jump to a tmux
  # session in the Ghostty window on T instead (tslot, bin/.bin/tslot).
  workspaces = lib.filter (l: !(lib.elem l [ "D" "G" ]))
    (lib.stringToCharacters "ABCDEFGIMNOPQRSTUVWXYZ");
  perWorkspace = f: lib.listToAttrs (map f workspaces);

  # Each app's letter, so a restart doesn't pile everything onto one workspace. `title` is a
  # regex matched against the window title (Chrome profiles share one app id). Single source
  # for on-window-detected and aerospace-sort.
  pins = [
    { ws = "Q"; app = "com.google.Chrome.app.hpfldicfbfomlpcikngkocigghgafkph"; } # Google Messages
    { ws = "W"; app = "com.google.Chrome"; title = "- Google Chrome - Jim \\(ping\\)$"; }
    { ws = "F"; app = "com.google.Chrome"; title = "- Google Chrome - Jim \\(forgerock\\.io\\)$"; }
    { ws = "P"; app = "com.google.Chrome"; title = "- Google Chrome - Jim \\(personal\\)$"; }
    { ws = "S"; app = "com.tinyspeck.slackmacgap"; }
    { ws = "T"; app = "com.mitchellh.ghostty"; }
    { ws = "C"; app = "com.anthropic.claudefordesktop"; }
    { ws = "A"; app = "com.google.GeminiMacOS"; }
    { ws = "M"; app = "com.google.Chrome.app.cinhimbnkkaeohfgghhklpknlkffjgod"; } # YouTube Music
    { ws = "V"; app = "md.obsidian"; }
  ];

  aerospace = "${config.services.aerospace.package}/bin/aerospace";

  # Moves every open window to its pinned letter. on-window-detected runs once per window, so
  # this catches a Chrome window whose profile reached its title late, and anything placed
  # before the rules applied.
  aerospaceSort = pkgs.writeShellScript "aerospace-sort" ''
    ${aerospace} list-windows --all --json --format '%{window-id}%{app-bundle-id}%{window-title}' \
      | ${pkgs.jq}/bin/jq -r --argjson pins ${lib.escapeShellArg (builtins.toJSON pins)} '
          .[] | . as $w
          | first($pins[] as $p | $p | select(.app == $w["app-bundle-id"]
              and (.title == null or ($w["window-title"] | test($p.title)))))
          | "\($w["window-id"]) \(.ws)"' \
      | while read -r id ws; do
          ${aerospace} move-node-to-workspace --window-id "$id" "$ws"
        done
  '';

  tslotKeys = lib.listToAttrs (map
    (n: lib.nameValuePair "alt-${toString n}" "exec-and-forget tslot go ${toString n}")
    (lib.range 1 9));
in
{
  services.aerospace = {
    enable = true;
    settings = {
      config-version = 2;
      persistent-workspaces = workspaces;

      # AeroSpace starts from launchd with a bare PATH; tslot lives in the user profile.
      exec.env-vars.PATH = "/etc/profiles/per-user/${config.system.primaryUser}/bin:/run/current-system/sw/bin:\${PATH}";

      mode.main.binding = {
        alt-slash = "layout tiles horizontal vertical";
        alt-comma = "layout accordion horizontal vertical";

        alt-h = "focus left";
        alt-j = "focus down";
        alt-k = "focus up";
        alt-l = "focus right";

        alt-shift-h = "move left";
        alt-shift-j = "move down";
        alt-shift-k = "move up";
        alt-shift-l = "move right";

        alt-minus = "resize smart -50";
        alt-equal = "resize smart +50";

        alt-tab = "workspace-back-and-forth";
        alt-shift-tab = "move-workspace-to-monitor --wrap-around next";

        alt-shift-semicolon = "mode service";

        alt-g = "exec-and-forget tslot go home";
        alt-d = "exec-and-forget tslot go dotfiles";
      }
      // tslotKeys
      // perWorkspace (ws: lib.nameValuePair "alt-${lib.toLower ws}" "workspace ${ws}")
      // perWorkspace (ws: lib.nameValuePair "alt-shift-${lib.toLower ws}" "move-node-to-workspace ${ws}");

      mode.service.binding = {
        esc = [ "reload-config" "mode main" ];
        r = [ "flatten-workspace-tree" "mode main" ];
        f = [ "layout floating tiling" "mode main" ];
        s = [ "exec-and-forget ${aerospaceSort}" "mode main" ];
        backspace = [ "close-all-windows-but-current" "mode main" ];

        alt-shift-h = [ "join-with left" "mode main" ];
        alt-shift-j = [ "join-with down" "mode main" ];
        alt-shift-k = [ "join-with up" "mode main" ];
        alt-shift-l = [ "join-with right" "mode main" ];
      };

      on-window-detected = [
        {
          "if".app-id = "com.apple.Passwords";
          run = "layout floating";
        }
      ] ++ map
        (p: {
          "if" = { app-id = p.app; } // lib.optionalAttrs (p ? title) { window-title-regex-substring = p.title; };
          run = "move-node-to-workspace ${p.ws}";
        })
        pins;
    };
  };
}
