{ config, ... }:
{
  # The mini is always on: it serves DNS for the home network.
  power = {
    sleep.computer = "never";
    restartAfterPowerFailure = true;
  };

  # bcrypt hash of the AdGuard Home web password, read by the daemon at start.
  sops.secrets.adguard_password_hash = { };

  # AdGuard Home: DNS for the whole home network. Web UI on :3000.
  services.adguardhome = {
    enable = true;
    user = "jim";
    passwordHashFile = config.sops.secrets.adguard_password_hash.path;
    settings = {
      # adguardhome 1.0.0's schema; nixpkgs' passthru.schema_version still says
      # 34. The module's build check fails if this drifts from the package.
      schema_version = 35;
      http.address = "0.0.0.0:3000";
      dns = {
        bind_hosts = [ "0.0.0.0" ];
        port = 53;
        upstream_dns = [
          "https://dns.quad9.net/dns-query"
          "https://security.cloudflare-dns.com/dns-query"
          "[/localdomain/]192.168.1.1"
        ];
        local_ptr_upstreams = [ "192.168.1.1" ];
        bootstrap_dns = [ "9.9.9.9" "149.112.112.112" "1.1.1.2" "1.0.0.2" ];
        cache_optimistic = true;
        ratelimit = 0;
      };
      filters = [
        {
          enabled = true;
          url = "https://adguardteam.github.io/HostlistsRegistry/assets/filter_1.txt";
          name = "AdGuard DNS filter";
          id = 1;
        }
        {
          enabled = true;
          url = "https://cdn.jsdelivr.net/gh/hagezi/dns-blocklists@latest/adblock/pro.txt";
          name = "HaGeZi Multi PRO";
          id = 2;
        }
      ];
      # Allowlist for the kids' school laptops' GoGuardian.
      user_rules = [
        "@@||goguardian.com^"
        "@@||ws-goguardian.pusher.com^"
      ];
      filtering = {
        safebrowsing_enabled = true;
        parental_enabled = true;
      };
      dhcp.enabled = false;
    };
  };
}
