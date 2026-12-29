{ config, pkgs, ... }:
{
  programs.gpg = {
    enable = true;

    settings = {
      # HM already defaults the drduh cipher/digest/compress/keyid prefs.
      # These are the settings that go beyond those defaults.
      no-greeting = true;
      require-secmem = true;
      armor = true;
      use-agent = true;
      throw-keyids = true;
    };

    scdaemonSettings = {
      disable-ccid = true;
    };

    dirmngrSettings = {
      keyserver = "hkps://keys.openpgp.org";
    };
  };

  services.gpg-agent = {
    enable = true;
    enableSshSupport = true;
    enableZshIntegration = true;
    defaultCacheTtl = 60;
    maxCacheTtl = 120;
  };

  # A running agent keeps its old pinentry path, which breaks once that path is
  # garbage-collected ("No pinentry").
  home.file."${config.programs.gpg.homedir}/gpg-agent.conf".onChange = ''
    ${config.programs.gpg.package}/bin/gpgconf --reload gpg-agent || true
  '';

  home.packages = with pkgs; [
    yubikey-manager
    yubikey-personalization
  ];
}
