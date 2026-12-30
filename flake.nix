{
  description = "Thoreinstein's dotfiles flake";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";

    # Platform management
    nix-darwin = {
      url = "github:LnL7/nix-darwin";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Neovim configuration
    nixvim = {
      url = "github:nix-community/nixvim";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Secrets
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # officebar and officemcp, for officed. Private repo: fetched over SSH
    # with the user's agent when the flake is evaluated.
    office-daemon = {
      url = "git+ssh://git@github.com/thoreinstein/office_daemon";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # crate, the album recommender. Private repo: fetched over SSH like
    # office-daemon.
    crate = {
      url = "git+ssh://git@github.com/thoreinstein/crate";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # wb, the ticket-to-worktree CLI. Private repo: fetched over SSH like
    # office-daemon.
    workbench = {
      url = "git+ssh://git@github.com/thoreinstein/workbench";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Quality Control
    git-hooks = {
      url = "github:cachix/git-hooks.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    { self
    , nixpkgs
    , nix-darwin
    , home-manager
    , nixvim
    , sops-nix
    , git-hooks
    , ...
    }@inputs:
    let
      systems = [
        "aarch64-darwin"
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems = nixpkgs.lib.genAttrs systems;

      # hostname -> username
      hosts = {
        "Jims-Mac-mini" = "myers";
        "mac-1QFL40HG" = "jimmyers";
        "Jims-MacBook-Air" = "myers";
      };

      mkDarwinHost =
        hostname: username:
        nix-darwin.lib.darwinSystem {
          system = "aarch64-darwin";
          modules = [
            ./modules/darwin
            sops-nix.darwinModules.sops
            home-manager.darwinModules.home-manager
            {
              home-manager = {
                backupFileExtension = "bak";
                useGlobalPkgs = true;
                useUserPackages = true;
                users.${username}.imports = [
                  ./modules/home
                  ./modules/home/darwin.nix
                  ./hosts/${hostname}.nix
                ];
                sharedModules = [
                  nixvim.homeModules.nixvim
                  sops-nix.homeManagerModules.sops
                ];
                extraSpecialArgs = {
                  inherit inputs username;
                  homeDirectory = "/Users/${username}";
                };
              };
            }
          ]
          # Per-host system config, for the hosts that have any.
          ++ nixpkgs.lib.optional (builtins.pathExists ./hosts/darwin/${hostname}.nix) ./hosts/darwin/${hostname}.nix;
          specialArgs = {
            inherit inputs username;
            homeDirectory = "/Users/${username}";
          };
        };
    in
    {
      # Formatter for your nix files, available via 'nix fmt'
      formatter = forAllSystems (system: nixpkgs.legacyPackages.${system}.nixpkgs-fmt);

      # Pre-commit hooks configuration
      checks = forAllSystems (
        system:
        {
          script-tests =
            let
              pkgs = nixpkgs.legacyPackages.${system};
            in
            pkgs.runCommand "script-tests"
              {
                nativeBuildInputs = with pkgs; [ bash git jq gnugrep gnused coreutils gawk tmux flock nodejs_24 ];
              } ''
              mkdir -p test-bin
              cp ${./bin/.bin/ts} test-bin/ts
              cp ${./bin/.bin/test_ts.sh} test-bin/test_ts.sh
              bash test-bin/test_ts.sh
              cp ${./bin/.bin/git-bypass-guard} test-bin/git-bypass-guard
              cp ${./bin/.bin/test_git_bypass_guard.sh} test-bin/test_git_bypass_guard.sh
              bash test-bin/test_git_bypass_guard.sh
              cp ${./bin/.bin/claude-work-guard} test-bin/claude-work-guard
              cp ${./bin/.bin/test_claude_work_guard.sh} test-bin/test_claude_work_guard.sh
              bash test-bin/test_claude_work_guard.sh
              cp ${./bin/.bin/tslot} test-bin/tslot
              cp ${./bin/.bin/test_tslot.sh} test-bin/test_tslot.sh
              bash test-bin/test_tslot.sh
              # The test imports ../src/sessions.ts, so keep that layout.
              mkdir -p raycast/src raycast/test
              cp ${./raycast/tmux-sessions/src/sessions.ts} raycast/src/sessions.ts
              cp ${./raycast/tmux-sessions/test/sessions.test.ts} raycast/test/sessions.test.ts
              node --test raycast/test/sessions.test.ts
              touch $out
            '';

          pi-guard-tests =
            let
              pkgs = nixpkgs.legacyPackages.${system};
            in
            pkgs.runCommand "pi-guard-tests"
              {
                nativeBuildInputs = with pkgs; [ bash nodejs jq ];
              } ''
              # The folder, not the file: pi-guard.ts imports ./judge.ts.
              bash ${./modules/home/pi/test_pi_guard.sh} ${./modules/home/pi}/pi-guard.ts
              bash ${./modules/home/pi/test_pi_notify.sh} ${./modules/home/pi/pi-notify.ts}
              bash ${./modules/home/pi/test_pi_claims.sh} ${./modules/home/pi/pi-claims.ts}
              bash ${./modules/home/pi/test_pi_doctor.sh} ${./modules/home/pi/pi-doctor.ts}
              bash ${./modules/home/pi}/history/test_guard_history.sh
              bash ${./modules/home/pi}/history/test_replay.sh
              bash ${./modules/home/pi/test_judge.sh} ${./modules/home/pi}
              touch $out
            '';

          pre-commit-check = git-hooks.lib.${system}.run {
            src = ./.;
            # pre-commit's test suite pulls in dotnet, go, cargo, cabal and
            # coursier. doCheck drops those inputs, env drops DOTNET_ROOT (which
            # keeps dotnet on its own), and pytestCheckHook ignores doCheck here.
            # When a nixpkgs bump lands before the cache has pre-commit, that
            # means building .NET from source just to enter the devShell.
            package = nixpkgs.legacyPackages.${system}.pre-commit.overridePythonAttrs (_: {
              doCheck = false;
              dontUsePytestCheck = true;
              env = { };
            });
            hooks = {
              nixpkgs-fmt.enable = true;
              statix.enable = true;
              deadnix.enable = true;
              shellcheck.enable = true;
              actionlint.enable = true;
            };
          };
        }
        # Builds chicago with its whole home, so modules/home stays portable. This also
        # runs every package's own build checks (shellcheck on bin/, recall's go tests).
        // nixpkgs.lib.optionalAttrs (system == "x86_64-linux") {
          chicago = self.nixosConfigurations.chicago.config.system.build.toplevel;
        }
        # darwinConfigurations only exist for aarch64-darwin.
        // nixpkgs.lib.optionalAttrs (system == "aarch64-darwin") {
          pi-config =
            let
              pkgs = nixpkgs.legacyPackages.${system};
              # Compare the actual emitted home.file artifacts, not the
              # `settings` / `models` option values in isolation. The
              # module's config is behind `mkIf cfg.enable`, and keys off
              # `cfg.configDir`, so reading the option values directly
              # would stay green even if `enable = false`, `configDir`
              # changed, or `context` were deleted — none of which would
              # actually land in ~/.pi/agent/. Deriving the home.file key
              # from configDir (rather than hardcoding a path) means this
              # fails loudly in all of those cases instead.
              #
              # Every golden is a snapshot of an emitted artifact, AGENTS.md
              # included. Comparing that file against modules/home/pi/AGENTS.md
              # compares a store path with itself and always passes; a
              # snapshot makes a content change show up as a golden diff.
              piFile =
                host: user: name:
                let
                  hm = self.darwinConfigurations.${host}.config.home-manager.users.${user};
                in
                hm.home.file."${hm.programs.pi-coding-agent.configDir}/${name}".source;
              # Hosts that run pi, plus any with goldens: turning pi off on one of
              # those still fails the check.
              piHosts = nixpkgs.lib.filterAttrs
                (host: user: builtins.pathExists (./tests/pi + "/${host}")
                || self.darwinConfigurations.${host}.config.home-manager.users.${user}.programs.pi-coding-agent.enable)
                hosts;
              comparisons = nixpkgs.lib.concatStrings (nixpkgs.lib.mapAttrsToList
                (host: user: nixpkgs.lib.concatMapStrings
                  (name: ''
                    compare ${./tests/pi + "/${host}/${name}"} ${piFile host user name} "${host} ${name}"
                  '')
                  [ "settings.json" "models.json" "AGENTS.md" ])
                piHosts);
            in
            pkgs.runCommand "pi-config-golden" { } ''
                fail=0
              compare() {
                if diff -u "$1" "$2"; then
                  echo "ok   $3"
                else
                  echo "FAIL $3"
                  fail=1
                fi
              }
              ${comparisons}
              if [ "$fail" -ne 0 ]; then
                echo "pi config drifted from tests/pi goldens. See tests/pi/README.md to regenerate."
                exit 1
              fi
                touch $out
            '';
        }
      );

      # Devshell for bootstrapping
      devShells = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in
        {
          default = pkgs.mkShell {
            inherit (self.checks.${system}.pre-commit-check) shellHook;
            packages = with pkgs; [
              deadnix
              jq
              nixpkgs-fmt
              prettier
              shellcheck
              statix
            ];
          };
        }
      );

      # nix-darwin configurations
      darwinConfigurations = nixpkgs.lib.mapAttrs mkDarwinHost hosts;

      # Gaming PC
      nixosConfigurations.chicago =
        let
          specialArgs = {
            inherit inputs;
            username = "myers";
            homeDirectory = "/home/myers";
          };
        in
        nixpkgs.lib.nixosSystem {
          system = "x86_64-linux";
          inherit specialArgs;
          modules = [
            ./hosts/nixos/chicago.nix
            home-manager.nixosModules.home-manager
            {
              home-manager = {
                backupFileExtension = "bak";
                useGlobalPkgs = true;
                useUserPackages = true;
                users.${specialArgs.username}.imports = [
                  ./modules/home
                  ./modules/home/linux.nix
                ];
                sharedModules = [
                  nixvim.homeModules.nixvim
                  sops-nix.homeManagerModules.sops
                ];
                extraSpecialArgs = specialArgs;
              };
            }
          ];
        };
    };
}
