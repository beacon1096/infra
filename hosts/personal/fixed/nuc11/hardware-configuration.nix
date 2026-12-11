# nuc11 — hardware-specific config
#
# Intel NUC11 Extreme Kit "Beast Canyon" (NUC11BTMi7)
# Intel Core i7-11700B (Tiger Lake-H, 8C/16T), 48 GiB DDR4-3200
# KIOXIA EXCERIA PRO 2 TB NVMe, Intel I225-LM 2.5GbE, AX210 Wi-Fi 6E
# GPU: NVIDIA Titan RTX 24 GB
{ config, lib, modulesPath, ... }:

{
  imports = [
    (modulesPath + "/installer/scan/not-detected.nix")
  ];

  boot.initrd.availableKernelModules = [
    "xhci_pci"
    "nvme"
    "ahci"
    "usbhid"
    "usb_storage"
    "sd_mod"
    "thunderbolt"
    "crc32c-cryptoapi"
  ];
  boot.kernelModules = [ "kvm-intel" ];

  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
  hardware.cpu.intel.updateMicrocode = lib.mkDefault config.hardware.enableRedistributableFirmware;
}
