{ lib, pkgs, ... }:

let
  authorizedKeys = [
    "ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBFGl/aWJSeQ2utkndM7mOOmp9FHdvj4ViG1RQGiHLhB36HWXBvQuxYzdlYTniwVTZLf6qutvOpLh/kVTwaHWuj0= beacon@msi-claw"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGzeQXE4+OHN5k3aVjsJ4rfW4Luy5W+ckm0gh2bbkpmM cardno:20_499_295"
  ];
in
{
  imports = [
    ../../../../modules/nixos/gitops-root-access.nix
    ./fan-control.nix
    ./hardware-configuration.nix
    ./inference.nix
    ./flash-next.nix
    ./tensorfold.nix
    ./basalt.nix
    ../../../../modules/nixos/hyprland.nix
  ];

  networking.hostName = "thor";
  networking.networkmanager.enable = true;
  networking.networkmanager.ethernet.macAddress = "permanent";
  networking.useDHCP = lib.mkDefault true;
  # Ethernet and Wi-Fi on the same subnet can receive replies over different interfaces.
  networking.firewall.checkReversePath = "loose";

  # Keep each interface's ARP replies local to avoid NetworkManager false duplicate detection.
  # Enable TCP MTU probing to recover from Tailscale-over-Tailscale PMTU 1280 blackholes.
  boot.kernel.sysctl = {
    "net.ipv4.conf.all.arp_ignore" = 1;
    "net.ipv4.conf.default.arp_ignore" = 1;
    "net.ipv4.conf.all.arp_announce" = 2;
    "net.ipv4.conf.default.arp_announce" = 2;
    "net.ipv4.tcp_mtu_probing" = 1;
  };

  services.tailscale.enable = true;

  # Temporary PMTU safeguard: keep tailscale0 at MTU 1200 across reboots and tailscaled
  # restarts while Thor <-> Wanxiang traverses the 1280-byte subnet-routed underlay.
  services.udev.extraRules = ''
    ACTION=="add", SUBSYSTEM=="net", KERNEL=="tailscale0", RUN+="${pkgs.iproute2}/bin/ip link set dev tailscale0 mtu 1200"
  '';
  systemd.services.thor-tailscale-mtu = {
    description = "Keep Thor tailscale0 MTU at 1200 to avoid PMTU 1280 blackhole";
    after = [ "tailscaled.service" ];
    wants = [ "tailscaled.service" ];
    partOf = [ "tailscaled.service" ];
    wantedBy = [ "multi-user.target" "tailscaled.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = pkgs.writeShellScript "thor-tailscale-mtu" ''
        for _ in $(${pkgs.coreutils}/bin/seq 1 30); do
          if ${pkgs.iproute2}/bin/ip link show dev tailscale0 >/dev/null 2>&1; then
            exec ${pkgs.iproute2}/bin/ip link set dev tailscale0 mtu 1200
          fi
          ${pkgs.coreutils}/bin/sleep 1
        done
        echo "tailscale0 did not appear within 30s" >&2
        exit 1
      '';
    };
  };

  services.openssh = {
    enable = true;
    openFirewall = true;
    settings = {
      PermitRootLogin = "prohibit-password";
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
    };
  };

  users.users.root.openssh.authorizedKeys.keys = authorizedKeys;
  users.mutableUsers = true;
  users.users.beacon = {
    isNormalUser = true;
    description = "Beacon Zhang";
    extraGroups = [ "networkmanager" "wheel" "video" "input" ];
    openssh.authorizedKeys.keys = authorizedKeys;
  };
  users.users.nixos = {
    isNormalUser = true;
    extraGroups = [ "networkmanager" "wheel" ];
    openssh.authorizedKeys.keys = authorizedKeys;
  };
  users.groups.debug = { };
  security.sudo.wheelNeedsPassword = false;
  security.polkit.enable = true;
  security.rtkit.enable = true;
  security.pam.services.hyprlock = { };
  programs.firefox.enable = true;

  services.pipewire = {
    enable = true;
    alsa.enable = true;
    pulse.enable = true;
  };

  fonts.packages = with pkgs; [
    nerd-fonts.jetbrains-mono
    noto-fonts-cjk-sans
    noto-fonts-color-emoji
  ];

  home-manager = {
    useGlobalPkgs = true;
    useUserPackages = true;
    users.beacon = {
      imports = [
        ../../../../modules/home/hyprland.nix
        ../../../../modules/home/desktop-tools.nix
      ];
      home.stateVersion = "26.05";
      wayland.windowManager.hyprland.settings = {
        monitor = lib.mkForce [
          {
            output = "";
            mode = "preferred";
            position = "auto";
            scale = 1;
          }
        ];
      };
    };
  };

  virtualisation.docker.enable = true;
  hardware.nvidia-container-toolkit.enable = true;

  environment.systemPackages = with pkgs; [
    efibootmgr
    ethtool
    git
    gptfdisk
    jq
    lvm2
    nvme-cli
    pciutils
    ripgrep
    tcpdump
    tmux
    usbutils
  ];

  zramSwap.enable = true;
  zramSwap.memoryPercent = 25;
  time.timeZone = "Asia/Shanghai";
  nix.settings.experimental-features = [ "nix-command" "flakes" ];
  system.stateVersion = "26.05";
}
