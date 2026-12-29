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
  options.beacoworks.agentHost = {
    deviceSummary = lib.mkOption {
      type = lib.types.str;
      default = "";
      description = "Concise one-line description of this machine for generated agent docs.";
    };
    humanAttended = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Whether a human usually operates this machine directly and may have a YubiKey plugged in.";
    };
    extraDeviceNotes = lib.mkOption {
      type = lib.types.lines;
      default = "";
      description = "Host-specific recovery or hardware notes appended to device.md.";
    };
  };

  config = lib.mkIf hasBeaconAgentDocs {
    environment.etc."beacoworks/agent".source =
      config.home-manager.users.beacon.beacoworks.agent.docsPackage;

    environment.etc."motd".text = lib.mkDefault ''
      Host: ${hostName} (nix-darwin, ${pkgs.stdenv.hostPlatform.system})
      Agent docs: /etc/beacoworks/agent/INDEX.md
    '';
  };
}
