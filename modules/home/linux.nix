# Linux-only home config, imported by nixosConfigurations. The counterpart of ./darwin.nix.
{ pkgs, ... }:
let
  # Homebrew installs engram on the Macs. This is the same upstream release build, a
  # static Go binary.
  engram = pkgs.stdenvNoCC.mkDerivation (finalAttrs: {
    pname = "engram";
    version = "3.8.0";
    src = pkgs.fetchurl {
      url = "https://github.com/Gentleman-Programming/engram/releases/download/v${finalAttrs.version}/engram_${finalAttrs.version}_linux_amd64.tar.gz";
      hash = "sha256-4hUBmQBeu1uBd+rik0l/Xp55iJGzHhoQ0axcaOCldzg=";
    };
    sourceRoot = ".";
    installPhase = "install -Dm755 engram $out/bin/engram";
  });
in
{
  home.packages = [
    engram
    pkgs.obsidian
  ];

  xdg.configFile."presenterm/config.yaml".source = ./presenterm.yaml;

  services.gpg-agent.pinentry.package = pkgs.pinentry-qt;

  programs = {
    # agy launches servers with a minimal PATH.
    antigravity-cli.mcpServers.engram = {
      type = "stdio";
      command = "${engram}/bin/engram";
      args = [ "mcp" ];
    };

    git.settings.credential.helper = "${pkgs.gitFull}/bin/git-credential-libsecret";
  };
}
