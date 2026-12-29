# nuc9 — personal portable desktop (Intel NUC9 vPro / NUC9VXQNX)
{ config, inputs, lib, pkgs, ... }:

{
  imports = [
    ../../../modules/nixos/gitops-root-access.nix
    ../common/nixos-configuration.nix
    ./hardware-configuration.nix
    ./disko.nix
    ./strata.nix
    ../../../modules/nixos/hyprland.nix
    ../../../modules/nixos/sunshine-igpu.nix
  ];

  networking.hostName = "nuc9";
  beacoworks.agentHost.deviceSummary = "Fixed personal workstation (Intel NUC9 vPro, RTX A2000, Sunshine + Strata); unattended, no YubiKey attached.";
  time.timeZone = "Asia/Shanghai";
  system.stateVersion = lib.mkForce "26.05";

  nixpkgs.overlays = [ inputs.nix-cachyos-kernel.overlays.pinned ];
  boot.kernelPackages = pkgs.cachyosKernels.linuxPackages-cachyos-latest-lto;

  sops.age.sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" ];

  hardware.enableRedistributableFirmware = true;

  # RTX A2000 12G (Ampere) alongside Coffee Lake-H iGPU (VAAPI handled by sunshine-igpu.nix).
  # Keep auto-login disabled (nuc9 has Intel vPro AMT).
  hardware.nvidia = {
    package = config.boot.kernelPackages.nvidiaPackages.production;
    open = true;
    modesetting.enable = true;
  };
  services.xserver.videoDrivers = [ "nvidia" ];
  users.users.beacon.extraGroups = [ "uinput" ];

  programs.steam.enable = true;

  zramSwap.enable = true;
  zramSwap.memoryPercent = 25;

  # Coffee Lake-H IMC (8086:3e20) ECC reporting: mainline ie31200_edac lacks this ID.
  boot.kernelPatches = [
    {
      name = "ie31200-cflh-3e20";
      patch = ../../../modules/nixos/patches/ie31200-cflh-ecc.patch;
      structuredExtraConfig = with lib.kernel; {
        EDAC = yes;
        EDAC_IE31200 = yes;
      };
    }
  ];

  environment.systemPackages = with pkgs; [
    efibootmgr
    ethtool
    gptfdisk
    jq
    nvme-cli
    pciutils
    ripgrep
    tcpdump
    tmux
    usbutils
  ];
}
