# nixbuilder — shared config for the Harvester NixOS build/runner nodes.
#
# Three near-identical VMs on the Harvester HCI cluster (VLAN 1096 /
# 172.16.101.0/24, DHCP-reserved on the RB5009 by MAC). Each runs a Forgejo
# Actions runner (label nix-builder:host) and builds Nix locally instead of
# offloading. Per-host wrappers only set networking.hostName.
{
  config,
  lib,
  ...
}:

let
  maintenanceSchedules = {
    nixbuilder-01 = {
      drain = "Sun,Wed *-*-* 15:00:00";
      maintain = "Mon,Thu *-*-* 03:15:00";
      resume = "Mon,Thu *-*-* 04:25:00";
    };
    nixbuilder-02 = {
      drain = "Mon,Thu *-*-* 15:00:00";
      maintain = "Tue,Fri *-*-* 03:15:00";
      resume = "Tue,Fri *-*-* 04:25:00";
    };
    nixbuilder-03 = {
      drain = "Tue,Fri *-*-* 15:00:00";
      maintain = "Wed,Sat *-*-* 03:15:00";
      resume = "Wed,Sat *-*-* 04:25:00";
    };
  };
  maintenanceSchedule = maintenanceSchedules.${config.networking.hostName};
in
{
  imports = [
    ../common/configuration.nix
    ../../../modules/common/attic-cache.nix
    ../../../modules/nixos/comin.nix
    ../../../modules/nixos/forgejo-runner.nix
    ./disko.nix
  ];

  # ── Networking ──────────────────────────────────────────────
  # DHCP on the single virtio NIC; the RB5009 hands out the reserved
  # 172.16.101.3x address keyed on the pinned VM MAC.
  systemd.network = {
    enable = true;
    networks."10-lan" = {
      matchConfig.Type = "ether";
      networkConfig = {
        DHCP = "yes";
        IPv6AcceptRA = true;
      };
      linkConfig.RequiredForOnline = "routable";
    };
  };

  services.qemuGuest.enable = true;

  networking.hosts."172.16.20.11" = [
    "forgejo.beaco.works"
    "nix.beaco.works"
  ];

  # ── Build role ──────────────────────────────────────────────
  # These nodes ARE builders: compile locally, never offload.
  nix = {
    distributedBuilds = lib.mkForce false;
    settings = {
      # Forgejo and Attic currently traverse Cloudflare from this VLAN;
      # large HTTP/2 transfers intermittently reset mid-stream.
      http2 = false;
      max-jobs = lib.mkForce "auto";
      trusted-users = [
        "root"
        "beacon"
      ];
    };
  };
  environment.etc.gitconfig.text = ''
    [http]
      version = HTTP/1.1
  '';

  # ── Forgejo Actions runner ──────────────────────────────────
  beacoworks.forgejoRunner = {
    enable = true;
    labels = [ "nix-builder:host" ];
    maintenance = maintenanceSchedule;
  };

  beacoworks.comin.enable = lib.mkDefault false;

  # ── Sops ────────────────────────────────────────────────────
  sops.age.sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" ];
}
