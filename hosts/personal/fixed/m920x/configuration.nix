# m920x — fixed personal device
#
# Lenovo ThinkCentre M920x Tiny
# Intel i5-8600 (6C/6T), 32GB DDR4, NVIDIA Tesla P4
# Role: local home server, can also be used as desktop with monitor
{ lib
, pkgs
, inputs
, ...
}:

{
  imports = [
    ../../../../modules/nixos/gitops-root-access.nix
    ./hardware-configuration.nix
    ./disko.nix
    ../../common/nixos-configuration.nix
    ../../../../modules/nixos/hyprland.nix
    ../../../../modules/nixos/comin.nix
    ../../../../modules/nixos/tpm-ssh.nix
  ];

  home-manager.users.beacon.imports = [
    ../../../../modules/home/tpm-ssh.nix
  ];

  networking.hostName = "m920x";
  beacoworks.agentHost.deviceSummary = "Fixed home server (Lenovo M920x Tiny, Tesla P4); unattended, no YubiKey attached.";

  nixpkgs.overlays = [ inputs.nix-cachyos-kernel.overlays.pinned ];
  boot.kernelPackages = pkgs.cachyosKernels.linuxPackages-cachyos-server-lto;

  users.users.beacon.linger = true;

  # ── Networking ──────────────────────────────────────────────
  # Use systemd-networkd with DHCP on wired NIC
  networking.networkmanager.enable = lib.mkForce false;
  networking.useDHCP = lib.mkForce false;
  systemd.network.enable = true;
  systemd.network.networks."10-eno1" = {
    matchConfig.Name = "eno1";
    networkConfig.DHCP = "yes";
    linkConfig.RequiredForOnline = "routable";
  };

  # ── Firmware ────────────────────────────────────────────────
  hardware.enableRedistributableFirmware = true;

  # ── Sudo ────────────────────────────────────────────────────
  security.sudo.wheelNeedsPassword = lib.mkForce false;

  beacoworks.comin.enable = lib.mkDefault false;

  # ── Sops ────────────────────────────────────────────────────
  sops.age.sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" ];

  # ── Firewall ────────────────────────────────────────────────
  networking.firewall.allowedTCPPorts = [ 22 ];
}
