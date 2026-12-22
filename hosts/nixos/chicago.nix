# Gaming PC: Radeon RX 9070 XT, Plasma on Wayland, Steam.
{ lib, pkgs, username, homeDirectory, ... }:
{
  imports = [ ./chicago-hardware.nix ];

  networking = {
    hostName = "chicago";
    networkmanager.enable = true;
  };
  time.timeZone = "America/New_York";

  nix = {
    settings.experimental-features = [ "nix-command" "flakes" ];
    gc = {
      automatic = true;
      options = "--delete-older-than 30d";
    };
    optimise.automatic = true;
  };
  nixpkgs.config.allowUnfreePredicate = pkg: builtins.elem (lib.getName pkg) [
    "antigravity-cli"
    "claude-code"
    "obsidian"
    "rtk"
    "steam"
    "steam-unwrapped"
  ];

  # The GPU needs its firmware blobs; amdgpu and Mesa need nothing else.
  hardware.enableRedistributableFirmware = true;

  services = {
    desktopManager.plasma6.enable = true;
    displayManager.sddm.enable = true;
    # YubiKey: gpg.nix turns off scdaemon's own CCID driver, so it goes through pcscd.
    pcscd.enable = true;
    udev.packages = [ pkgs.yubikey-personalization ];
  };

  programs = {
    firefox.enable = true;
    gamemode.enable = true;
    gamescope.enable = true;
    # Lets prebuilt Linux binaries run (mise tools, npm packages).
    nix-ld.enable = true;
    steam.enable = true;
    zsh = {
      enable = true;
      enableCompletion = false; # home-manager handles compinit
    };
  };

  fonts.packages = [ pkgs.nerd-fonts.jetbrains-mono ];

  users.users.${username} = {
    isNormalUser = true;
    uid = 1000; # owns the files on /mnt/data
    home = homeDirectory;
    shell = pkgs.zsh;
    extraGroups = [ "gamemode" "networkmanager" "wheel" ];
  };

  # Plasma has no X11 session any more. This adds a second boot entry with Cinnamon on
  # X11, for games that won't run under Wayland or XWayland.
  specialisation.cinnamon.configuration = {
    services = {
      desktopManager = {
        plasma6.enable = lib.mkForce false;
        cinnamon.enable = true;
      };
      displayManager = {
        sddm.enable = lib.mkForce false;
        defaultSession = "cinnamon";
      };
      xserver = {
        enable = true;
        displayManager.lightdm.enable = true;
      };
      # gpg-agent is the SSH agent (modules/home/gpg.nix).
      gnome.gcr-ssh-agent.enable = false;
    };
  };

  # The release first installed; don't bump it on upgrades.
  system.stateVersion = "27.05";
}
