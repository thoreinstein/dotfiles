{ pkgs, ... }:
{
  home.packages = with pkgs; [
    codespell
    gitleaks
    nodejs
    pkg-config
    poppler-utils
    # nixpkgs f4a03c0: onig_sys wants a system oniguruma via pkg-config, which the
    # recipe doesn't provide, so the uncached darwin build fails. Drop once fixed upstream.
    (presenterm.overrideAttrs (old: {
      nativeBuildInputs = (old.nativeBuildInputs or [ ]) ++ [ pkg-config ];
      buildInputs = (old.buildInputs or [ ]) ++ [ oniguruma ];
    }))
    uv
    yq-go
  ];

  programs = {
    asciinema = {
      enable = true;
    };
    fzf = {
      enable = true;
      enableZshIntegration = true;
      historyWidget.command = ""; # atuin owns Ctrl-R
      tmux.enableShellIntegration = true;
    };
    jq.enable = true;
  };
}
