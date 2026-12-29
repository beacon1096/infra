# Expose Home Manager generated agent docs under /etc/beacoworks/agent and SSH MOTD.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  hasBeaconAgentDocs =
    (config ? home-manager)
    && (config.home-manager.users ? beacon)
    && (lib.hasAttrByPath [ "beacoworks" "agent" "docsPackage" ] config.home-manager.users.beacon);
in
{
  config = lib.mkIf hasBeaconAgentDocs {
    environment.etc."beacoworks/agent".source =
      config.home-manager.users.beacon.beacoworks.agent.docsPackage;

    users.motd = lib.mkDefault ''
      Host: ${config.networking.hostName} (NixOS ${config.system.nixos.release}, ${pkgs.stdenv.hostPlatform.system})
      Agent docs: /etc/beacoworks/agent/INDEX.md
    '';
  };
}
