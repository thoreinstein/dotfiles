# Mac-only home config, imported by mkDarwinHost. ./default.nix stays portable, so a
# Linux host can import it as is.
{ lib, pkgs, ... }:
{
  imports = [
    ./engram-vault-sync.nix
    ./raycast.nix
  ];

  home = {
    packages = with pkgs; [
      pinentry_mac
      terminal-notifier
      # macOS has no `timeout`, and agents reach for it. Only this one GNU tool, so ls/date/etc.
      # stay BSD.
      (writeShellScriptBin "timeout" ''exec ${coreutils}/bin/timeout "$@"'')
    ];

    # presenterm on macOS reads Library/Application Support, not ~/.config (unless XDG_CONFIG_HOME is set).
    file."Library/Application Support/presenterm/config.yaml".source = ./presenterm.yaml;
  };

  services.gpg-agent.pinentry.package = pkgs.pinentry_mac;

  # `gpg-agent --supervised` needs systemd's LISTEN_FDS, which launchd doesn't set, so
  # home-manager's job crash-loops. gpg and the zsh integration start the agent on demand.
  launchd.agents.gpg-agent.enable = lib.mkForce false;

  programs = {
    # Installed via Homebrew (modules/darwin/homebrew.nix), which isn't on
    # non-interactive PATH.
    antigravity-cli.mcpServers.engram = {
      type = "stdio";
      command = "/opt/homebrew/bin/engram";
      args = [ "mcp" ];
    };

    # Temporary: atuin 18.24.4 fails its own e2e_ai_sessions tests on darwin
    # (hydra's aarch64-darwin build is red, so there is no cached stock build
    # either). Skipping the check phase changes the derivation hash, which
    # forces a source build on every atuin bump, so drop this override as soon
    # as hydra is green again:
    #   nix path-info --store https://cache.nixos.org \
    #     "$(nix eval --raw .#darwinConfigurations.mac-1QFL40HG.pkgs.atuin.outPath)"
    atuin.package = pkgs.atuin.overrideAttrs (_: { doCheck = false; });

    # The app is a Homebrew cask.
    ghostty.package = null;

    git.settings.credential.helper = "osxkeychain";

    zsh.initContent = lib.mkBefore ''
      # Homebrew (nix-darwin doesn't add this to PATH)
      path=(/opt/homebrew/bin /opt/homebrew/sbin $path)
    '';
  };
}
