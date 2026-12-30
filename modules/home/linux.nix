# Linux-only home config, imported by nixosConfigurations. The counterpart of ./darwin.nix.
{ pkgs, ... }:
{
  imports = [ ./personal.nix ];

  home.packages = [ pkgs.obsidian ];

  xdg.configFile."presenterm/config.yaml".source = ./presenterm.yaml;

  services.gpg-agent.pinentry.package = pkgs.pinentry-qt;

  programs = {
    git.settings.credential.helper = "${pkgs.gitFull}/bin/git-credential-libsecret";
  };
}
