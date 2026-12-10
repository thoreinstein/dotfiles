{ homeDirectory, ... }:
{
  # System secrets decrypt as root at activation to /run/secrets/<name>, with the
  # same age key the home-manager side uses (modules/home/sops.nix). Each is
  # declared where it's used: hosts/darwin/Jims-Mac-mini.nix.
  sops = {
    age = {
      keyFile = "${homeDirectory}/.config/sops/age/keys.txt";
      # Only the age key: don't also import the SSH host key.
      sshKeyPaths = [ ];
    };
    gnupg.sshKeyPaths = [ ];
    defaultSopsFile = ../../sops/secrets.yaml;
  };
}
