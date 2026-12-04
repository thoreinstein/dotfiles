{ config, pkgs, ... }:
{
  home.packages = with pkgs; [
    age
    sops
  ];

  # Decrypted to ~/.config/sops-nix/secrets/<name>; the Mac mini's MCP HTTP agents
  # (hosts/Jims-Mac-mini.nix) read them.
  sops = {
    age.keyFile = "${config.xdg.configHome}/sops/age/keys.txt";
    defaultSopsFile = ../../sops/secrets.yaml;
    secrets = {
      ynab_token = { };
      kroger_client_secret = { };
      mealie_token = { };
    };
  };
}
