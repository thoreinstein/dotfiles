{ config, lib, pkgs, ... }:
let
  cfg = config.services.adguardhome;
  settingsFormat = pkgs.formats.yaml { };
  stateDir = "/var/lib/AdGuardHome";

  # pkgs.formats.yaml builds with runCommand, which skips checkPhase, so the
  # config is validated here instead. --check-config migrates the file it is
  # given to the binary's schema, so it runs on a copy, and a schema_version
  # the binary had to migrate fails the build.
  generated = settingsFormat.generate "AdGuardHome.yaml" cfg.settings;
  configFile = pkgs.runCommand "AdGuardHome.yaml" { } ''
    cp ${generated} check.yaml
    chmod u+w check.yaml
    ${lib.getExe cfg.package} --check-config --config "$PWD/check.yaml" --work-dir "$PWD"
    want=$(${lib.getExe pkgs.yq-go} .schema_version check.yaml)
    if [ "$want" != ${toString cfg.settings.schema_version} ]; then
      echo "services.adguardhome.settings.schema_version is ${toString cfg.settings.schema_version}; ${cfg.package.name} wants $want" >&2
      exit 1
    fi
    cp ${generated} $out
  '';

  # AdGuard Home rewrites its config, so it runs from a writable copy. The copy
  # is replaced on every start: changes made in the web UI last until the next
  # restart or rebuild. The web user's bcrypt hash is read from a root-only file
  # here so it never lands in the nix store.
  start = pkgs.writeShellScript "adguardhome-start" ''
    set -eu
    umask 077
    mkdir -p ${stateDir}
    cp ${configFile} ${stateDir}/AdGuardHome.yaml.new
    ${lib.optionalString (cfg.passwordHashFile != null) ''
      if [ ! -s ${cfg.passwordHashFile} ]; then
        echo "adguardhome: ${cfg.passwordHashFile} is missing or empty" >&2
        exit 1
      fi
      ADGUARD_HASH="$(cat ${cfg.passwordHashFile})" ${lib.getExe pkgs.yq-go} -i \
        '.users = [{"name": "${cfg.user}", "password": strenv(ADGUARD_HASH)}]' \
        ${stateDir}/AdGuardHome.yaml.new
    ''}
    mv ${stateDir}/AdGuardHome.yaml.new ${stateDir}/AdGuardHome.yaml
    exec ${lib.getExe cfg.package} --no-check-update \
      --work-dir ${stateDir} --config ${stateDir}/AdGuardHome.yaml
  '';
in
{
  # Modeled on NixOS's services.adguardhome; nix-darwin has none.
  options.services.adguardhome = with lib.types; {
    enable = lib.mkEnableOption "AdGuard Home network-wide ad blocker";

    package = lib.mkPackageOption pkgs "adguardhome" { };

    user = lib.mkOption {
      type = str;
      default = "admin";
      description = "Web interface user whose password hash comes from passwordHashFile.";
    };

    passwordHashFile = lib.mkOption {
      type = nullOr str;
      default = null;
      description = ''
        Root-readable file holding the bcrypt hash of the web user's password,
        read at service start. Null leaves `users` as set in settings.
      '';
    };

    settings = lib.mkOption {
      default = { };
      type = submodule {
        freeformType = settingsFormat.type;
        options = {
          schema_version = lib.mkOption {
            type = int;
            default = cfg.package.schema_version;
            defaultText = lib.literalExpression "cfg.package.schema_version";
            description = "Config schema version; defaults to the package's.";
          };
          http.address = lib.mkOption {
            type = str;
            default = "0.0.0.0:3000";
            description = "Web interface address, in host:port form.";
          };
        };
      };
      description = ''
        AdGuardHome.yaml contents. See
        <https://github.com/AdguardTeam/AdGuardHome/wiki/Configuration#configuration-file>.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    # A system daemon runs as root, which port 53 needs.
    launchd.daemons.adguardhome.serviceConfig = {
      Label = "com.thoreinstein.adguardhome";
      ProgramArguments = [ "${start}" ];
      RunAtLoad = true;
      KeepAlive = true;
      ThrottleInterval = 10;
      StandardOutPath = "/var/log/adguardhome.log";
      StandardErrorPath = "/var/log/adguardhome.log";
    };
  };
}
