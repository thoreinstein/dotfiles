{ username, homeDirectory, ... }:
{
  imports = [
    ./antigravity.nix
    ./atuin.nix
    ./bat.nix
    ./bin.nix
    ./claude.nix
    ./cli.nix
    ./crate.nix
    ./direnv.nix
    ./mcp.nix
    ./mise.nix
    ./eza.nix
    ./fd.nix
    ./git.nix
    ./ghostty.nix
    ./go.nix
    ./gpg.nix
    ./nixvim
    ./ripgrep.nix
    ./sops.nix
    ./ssh.nix
    ./starship.nix
    ./tmux.nix
    ./wb.nix
    ./zoxide.nix
    ./zsh.nix
  ];

  # Core home-manager configuration
  home = {
    inherit username homeDirectory;
    stateVersion = "23.11";
  };

  programs.home-manager.enable = true;
}
