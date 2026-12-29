# nuc11 — fixed personal workstation (Intel NUC11 Extreme Kit / Titan RTX)
{ config, inputs, lib, pkgs, ... }:

{
  imports = [
    ../../../../modules/nixos/gitops-root-access.nix
    ../../../../modules/nixos/hyprland.nix
    ../../common/nixos-configuration.nix
    ./hardware-configuration.nix
    ./disko.nix
    ./strata.nix
    ../../../../modules/nixos/sunshine-igpu.nix
  ];

  networking.hostName = "nuc11";
  beacoworks.agentHost.deviceSummary = "Fixed personal workstation (Intel NUC11 Extreme, Titan RTX, Sunshine + Strata); usually accessed remotely from laptop, no YubiKey attached.";
  time.timeZone = "Asia/Shanghai";
  system.stateVersion = lib.mkForce "26.05";

  nixpkgs.overlays = [ inputs.nix-cachyos-kernel.overlays.pinned ];
  boot.kernelPackages = pkgs.cachyosKernels.linuxPackages-cachyos-latest-lto;

  sops.age.sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" ];

  hardware.nvidia = {
    package = config.boot.kernelPackages.nvidiaPackages.production;
    open = true;
    modesetting.enable = true;
  };
  services.xserver.videoDrivers = [ "nvidia" ];
  hardware.nvidia-container-toolkit.enable = true;
  virtualisation.docker.enable = true;

  programs.steam.enable = true;

  # Auto-login into Hyprland so Sunshine starts headless (nuc11 has no vPro).
  services.greetd.settings.initial_session = {
    command = lib.getExe' config.programs.hyprland.package "start-hyprland";
    user = "beacon";
  };

  boot.kernelParams = [ "intel_iommu=on" "iommu=pt" ];
  boot.kernelModules = [ "vfio" "vfio_iommu_type1" "vfio_pci" ];
  virtualisation.libvirtd.enable = true;
  users.users.beacon.extraGroups = [ "libvirtd" "uinput" ];

  # I225-LM WoL and ACPI wake sources otherwise power the host back on ~30s after shutdown.
  systemd.services.nuc11-disable-wake = {
    description = "Disable Wake-on-LAN and ACPI wake sources";
    wantedBy = [ "multi-user.target" ];
    after = [ "NetworkManager.service" ];
    wants = [ "NetworkManager.service" ];
    path = [ pkgs.coreutils pkgs.gnugrep pkgs.ethtool ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      for iface in /sys/class/net/*; do
        name=$(basename "$iface")
        [ -e "$iface/device" ] || continue
        ethtool -s "$name" wol d 2>/dev/null || true
      done
      for dev in XHCI TXHC TDM0 TDM1 TRP0 TRP1 TRP2 TRP3 AWAC RP19 RP20 PEG0 PEG1 PEG2; do
        if grep -qE "^[[:space:]]*''${dev}[[:space:]].*\*enabled" /proc/acpi/wakeup 2>/dev/null; then
          echo "$dev" > /proc/acpi/wakeup 2>/dev/null || true
        fi
      done
    '';
  };

  # Ethernet and Wi-Fi share a subnet: loose rpfilter + local ARP avoid false duplicates.
  networking.networkmanager.ethernet.macAddress = "permanent";
  networking.firewall.checkReversePath = "loose";
  boot.kernel.sysctl = {
    "net.ipv4.conf.all.arp_ignore" = 1;
    "net.ipv4.conf.default.arp_ignore" = 1;
    "net.ipv4.conf.all.arp_announce" = 2;
    "net.ipv4.conf.default.arp_announce" = 2;
  };

  environment.systemPackages = with pkgs; [
    dmidecode
    efibootmgr
    ethtool
    git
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
