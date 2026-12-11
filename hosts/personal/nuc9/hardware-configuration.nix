# nuc9 — hardware-specific config
#
# Intel NUC9 vPro (NUC9VXQNX), Xeon E-2286M (Coffee Lake-H, 8C/16T),
# 48 GiB DDR4-2667 (current: 16 GiB + 32 GiB), ZHITAI Ti600 1 TB NVMe,
# Intel I219-LM + I210 + 4x AR8151 Gigabit, AX200 Wi-Fi 6, Thunderbolt 3.
#
# Generated from `nixos-generate-config --show-hardware-config` on the live
# installer (2026-10-08); fileSystems/swap entries removed (disko + zram own them).
{ config, lib, modulesPath, ... }:

{
  imports = [
    (modulesPath + "/installer/scan/not-detected.nix")
  ];

  boot.initrd.availableKernelModules = [
    "xhci_pci"
    "ahci"
    "nvme"
    "usbhid"
    "usb_storage"
    "sd_mod"
  ];
  boot.initrd.kernelModules = [ ];
  boot.kernelModules = [ "kvm-intel" ];
  boot.extraModulePackages = [ ];

  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
  hardware.cpu.intel.updateMicrocode = lib.mkDefault config.hardware.enableRedistributableFirmware;
}
