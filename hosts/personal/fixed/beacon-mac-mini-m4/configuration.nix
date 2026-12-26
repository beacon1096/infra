# beacon-mac-mini-m4 — Apple Mac mini (M4, 32GB, 10GbE) running Aurora Silicon NixOS.
{ inputs, lib, pkgs, ... }:

{
  imports = [
    ../../../../modules/nixos/gitops-root-access.nix
    ./hardware-configuration.nix
    ../../common/nixos-configuration.nix
    ../../../../modules/nixos/hyprland.nix
    ../../../../modules/nixos/comin.nix
    ../../../../modules/nixos/forgejo-runner.nix
  ];

  networking.hostName = "beacon-mac-mini-m4";
  time.timeZone = "Asia/Shanghai";
  system.stateVersion = lib.mkForce "26.05";

  # Keep Aurora's hardware, firmware, audio, graphics, and Stage 2 stack while
  # delegating the desktop session and greeter to our shared Hyprland profile.
  aurora.desktop = "minimal";
  aurora.openssh.startAtBoot = true;

  # Aurora boots via GRUB + aura Stage 2 on the ESP rather than systemd-boot.
  boot.loader.systemd-boot.enable = false;
  boot.loader.grub.enable = true;

  zramSwap = {
    enable = true;
    memoryPercent = 25;
  };

  # Native aarch64-linux builder; do not offload ARM builds to ms-r1 or cap local jobs to 0.
  beacoworks.remoteBuilder.enableArm = false;
  nix.settings.max-jobs = lib.mkForce "auto";

  # 10GbE (end0) and Wi-Fi (wld0) may share a subnet; keep ARP local and rpfilter loose.
  networking.networkmanager.ethernet.macAddress = "permanent";
  networking.firewall.checkReversePath = "loose";
  boot.kernel.sysctl = {
    "net.ipv4.conf.all.arp_ignore" = 1;
    "net.ipv4.conf.default.arp_ignore" = 1;
    "net.ipv4.conf.all.arp_announce" = 2;
    "net.ipv4.conf.default.arp_announce" = 2;
  };

  users.users.beacon.linger = true;

  beacoworks.forgejoRunner.enable = true;
  beacoworks.comin.enable = lib.mkDefault false;

  environment.systemPackages = with pkgs; [
    btrfs-progs
    ethtool
    nvme-cli
    pciutils
    tcpdump
    usbutils
  ];

  # Locked sops-nix still builds sops-install-secrets with buildGo125Module, which
  # Aurora's newer nixpkgs removed; reuse the static binary built by sops-nix's flake.
  sops.package = inputs.sops-nix.packages.${pkgs.stdenv.hostPlatform.system}.sops-install-secrets;
  sops.age.sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" ];
}
