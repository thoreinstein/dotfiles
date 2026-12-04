{ config, pkgs, ... }:
{
  home.packages = with pkgs; [
    age
    sops
  ];

  # Secrets decrypt to ~/.config/sops-nix/secrets/<name>. Each is declared where
  # it's used: officebar.nix (imported by the mini and the work MacBook), the
  # MCP HTTP agents' tokens in hosts/Jims-Mac-mini.nix. The MacBook Air has none.
  sops = {
    age.keyFile = "${config.xdg.configHome}/sops/age/keys.txt";
    defaultSopsFile = ../../sops/secrets.yaml;
  };
}
