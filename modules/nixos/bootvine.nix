{ config, inputs, lib, ... }:

let
  useExternalBootvine = lib.versionOlder lib.trivial.release "26.11";
in
{
  imports = lib.optional useExternalBootvine inputs.bootvine.nixosModules.default;

  options.beacoworks.bootvine.enable = lib.mkEnableOption "the Bootvine boot screen";

  config = lib.mkIf config.beacoworks.bootvine.enable (
    lib.mkMerge [
      (lib.optionalAttrs useExternalBootvine {
        boot.initrd.systemd.enable = true;
      })
      {
        boot.consoleLogLevel = lib.mkDefault 3;

        services.bootvine = {
          enable = true;
          settings.timing.keep-final-frame-for = lib.mkDefault "500ms";
        };
      }
    ]
  );
}
