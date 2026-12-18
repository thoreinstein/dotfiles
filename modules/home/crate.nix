{ config, inputs, pkgs, ... }:
{
  # crate: recommends albums never played, by artists near the most played
  # ones (github.com/thoreinstein/crate). It reads the listening history from
  # qs.myerslabs.dev with the token below, the same value as the
  # read-token-crate secret in the quantified_self project.
  home.packages = [ inputs.crate.packages.${pkgs.stdenv.hostPlatform.system}.default ];

  sops.secrets.crate_qs_token.path = "${config.xdg.configHome}/crate/qs-token";
  # Gemini API key (billed AI Studio project): crate lets Gemini choose its
  # picks when this file exists.
  sops.secrets.crate_gemini_key.path = "${config.xdg.configHome}/crate/gemini-key";
}
