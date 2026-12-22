# Ryzen 7 9800X3D, UEFI. NixOS is on the 1TB Samsung 980 PRO; its filesystems are found by
# the labels set when formatting it (README.md, "Install chicago"). The 2TB WD SN850X holds
# data and games and is never formatted.
{
  boot = {
    initrd.availableKernelModules = [ "ahci" "nvme" "sd_mod" "usb_storage" "usbhid" "xhci_pci" ];
    kernelModules = [ "kvm-amd" ];
    loader = {
      systemd-boot.enable = true;
      efi.canTouchEfiVariables = true;
    };
  };

  hardware.cpu.amd.updateMicrocode = true;

  fileSystems = {
    "/" = {
      device = "/dev/disk/by-label/nixos";
      fsType = "ext4";
    };
    "/boot" = {
      device = "/dev/disk/by-label/NIXBOOT";
      fsType = "vfat";
      options = [ "umask=0077" ];
    };
    "/mnt/data" = {
      device = "/dev/disk/by-uuid/f4dde30f-459e-4a68-9a18-dcda5e87f04e";
      fsType = "ext4";
      # Boot even if this disk is missing.
      options = [ "nofail" ];
    };
  };
}
