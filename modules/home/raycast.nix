{ config, lib, pkgs, ... }:
let
  # Built offline; bump npmDepsHash when raycast/tmux-sessions/package-lock.json changes
  # (make build prints the new hash).
  tmuxSessions = pkgs.buildNpmPackage {
    pname = "raycast-tmux-sessions";
    version = "1.0.0";
    src = ../../raycast/tmux-sessions;
    nodejs = pkgs.nodejs_24;
    npmDepsHash = "sha256-klyuo4TFu1U+ok533z88IbiMi2qTp0Yg/l2DB6ZPotk=";
    dontNpmBuild = true;
    installPhase = ''
      runHook preInstall
      export HOME=$TMPDIR
      node_modules/.bin/ray build -e dist -o $out
      runHook postInstall
    '';
  };
  stamp = "${config.xdg.stateHome}/raycast/tmux-sessions";
in
{
  # Raycast loads extensions it has been told about from here.
  xdg.configFile."raycast/extensions/tmux-sessions".source = tmuxSessions;

  # The same import `npm run dev` sends; only when the build changed.
  home.activation.raycastTmuxSessions = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
    if [[ "$(readlink "${stamp}" 2>/dev/null)" != "${tmuxSessions}" ]]; then
      url="raycast://cli/tmux-sessions"
      if run /usr/bin/open -g -b com.raycast.macos "$url/start?cwd=${tmuxSessions}" \
        && run /usr/bin/open -g -b com.raycast.macos "$url/stop?cwd=${tmuxSessions}"; then
        run mkdir -p "$(dirname "${stamp}")"
        run ln -sfn "${tmuxSessions}" "${stamp}"
      else
        warnEcho "Raycast did not take the tmux-sessions extension; next switch retries"
      fi
    fi
  '';
}
