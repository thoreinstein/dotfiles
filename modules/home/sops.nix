{ config, pkgs, ... }:
{
  home.packages = with pkgs; [
    age
    sops
  ];

  # Secrets decrypt to ~/.config/sops-nix/secrets/<name>. Each is declared where
  # it's used: crate.nix and mcp.nix (every host), officebar.nix (imported by the mini and the
  # work MacBook), the MCP HTTP agents' tokens in hosts/Jims-Mac-mini.nix. So every
  # host needs its age key in .sops.yaml.
  sops = {
    age.keyFile = "${config.xdg.configHome}/sops/age/keys.txt";
    defaultSopsFile = ../../sops/secrets.yaml;
  };
}
