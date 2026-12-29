# Expose Home Manager generated agent docs under /etc/beacoworks/agent and SSH MOTD on macOS.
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
  hostName = config.networking.hostName or "darwin";
in
{
  config = lib.mkIf hasBeaconAgentDocs {
    environment.etc."beacoworks/agent".source =
      config.home-manager.users.beacon.beacoworks.agent.docsPackage;

    environment.etc."motd".text = lib.mkDefault ''
      Host: ${hostName} (nix-darwin, ${pkgs.stdenv.hostPlatform.system})
      Agent docs: /etc/beacoworks/agent/INDEX.md
    '';
  };
}
