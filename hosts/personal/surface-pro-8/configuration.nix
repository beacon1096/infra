# Surface Pro 8 — portable workstation (linux-surface kernel via nixos-hardware).
{ pkgs, ... }:

{
  imports = [
    ./hardware-configuration.nix
    ./disko.nix
    ../common/nixos-configuration.nix
    ../../../modules/nixos/bootvine.nix
    ../../../modules/nixos/hyprland.nix
    ../../../modules/nixos/tpm-sops.nix
    ../../../modules/nixos/tpm-ssh.nix
  ];

  home-manager.users.beacon.imports = [
    ../../../modules/home/tpm-ssh.nix
  ];

  networking.hostName = "surface-pro-8";
  beacoworks.agentHost = {
    deviceSummary = "Portable tablet workstation (Surface Pro 8, linux-surface kernel); human-attended.";
    humanAttended = true;
  };

  beacoworks.bootvine.enable = true;

  hardware.graphics.enable = true;
  hardware.graphics.extraPackages = with pkgs; [
    intel-media-driver
  ];
  environment.sessionVariables.LIBVA_DRIVER_NAME = "iHD";

  environment.systemPackages = with pkgs; [
    wvkbd
  ];

  services.thermald.enable = true;
  services.power-profiles-daemon.enable = true;
  virtualisation.vmware.host.enable = true;

  # Cap Intel pstate max performance to reduce sustained heat/noise.
  systemd.tmpfiles.rules = [
    "w /sys/devices/system/cpu/intel_pstate/max_perf_pct - - - - 75"
  ];

  services.logind.settings.Login = {
    HandleLidSwitch = "suspend";
    HandleLidSwitchExternalPower = "lock";
  };
}
