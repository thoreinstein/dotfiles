# PLACEHOLDER: lets chicago evaluate and build before the real hardware is known.
# Replace this whole file with the output of `nixos-generate-config --show-hardware-config`,
# and keep the boot loader lines only if the box boots with UEFI.
{
  warnings = [ "chicago: hosts/nixos/chicago-hardware.nix is a placeholder; do not install from it." ];

  boot.loader = {
    systemd-boot.enable = true;
    efi.canTouchEfiVariables = true;
  };

  fileSystems = {
    "/" = {
      device = "/dev/disk/by-label/PLACEHOLDER-root";
      fsType = "ext4";
    };
    "/boot" = {
      device = "/dev/disk/by-label/PLACEHOLDER-boot";
      fsType = "vfat";
    };
  };
}
