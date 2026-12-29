# Stands in for the private inputs (crate, office-daemon, workbench) in CI, which
# has no access to those repos. Each package is an empty command with the real
# name, except default, which crate and workbench share.
{
  inputs.nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";

  outputs = { nixpkgs, ... }: {
    packages = nixpkgs.lib.genAttrs [ "aarch64-darwin" "x86_64-linux" ] (
      system:
      let
        stub = name: nixpkgs.legacyPackages.${system}.writeShellScriptBin name "exit 1";
      in
      {
        default = stub "crate";
        office = stub "office";
        officebar = stub "officebar";
        officemcp = stub "officemcp";
      }
    );
  };
}
