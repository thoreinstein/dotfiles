{ config, ... }:
let
  inherit (config.sops) secrets;
in
{
  programs.direnv = {
    enable = true;
    enableZshIntegration = true;
    nix-direnv.enable = true;
    silent = true;
  };

  sops.secrets = {
    exa_api_key = { };
    github_personal_access_token = { };
  };

  # Every project .envrc reaches this through source_up. Work tokens never go in this repo (it's
  # public), not even encrypted: they live in ~/.envrc.local on the work Mac, written by hand.
  home.file.".envrc".text = ''
    export OBSIDIAN_VAULT_PATH="${config.home.homeDirectory}/Documents/second_brain/"
    # sops-nix decrypts in the background at login and on switch; reload when the files appear.
    watch_file ${secrets.exa_api_key.path} ${secrets.github_personal_access_token.path}
    export EXA_API_KEY="$(cat ${secrets.exa_api_key.path})"
    export GITHUB_PERSONAL_ACCESS_TOKEN="$(cat ${secrets.github_personal_access_token.path})"
    source_env_if_exists ~/.envrc.local
  '';
}
