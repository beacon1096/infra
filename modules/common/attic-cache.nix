# Attic binary cache configuration
{ lib, config, pkgs, ... }:

let
  atticHost = "nix.beaco.works";
  atticCacheUrl = "https://${atticHost}/nix-fleet";
  atticSecretFile = config.beacoworks.atticCache.secretFile;
  atticSecretExists = builtins.pathExists atticSecretFile;
in
{
  options.beacoworks.atticCache.secretFile = lib.mkOption {
    type = lib.types.path;
    default = ../../secrets/shared/attic.yaml;
    description = "SOPS file providing nix/attic/token for binary cache authentication.";
  };

  config = {
    sops.secrets = lib.mkIf atticSecretExists {
      "nix/attic/token" = {
        sopsFile = atticSecretFile;
        owner = "root";
        group = if pkgs.stdenv.isDarwin then "staff" else "root";
        mode = "0400";
      };
    };

    sops.templates = lib.mkIf atticSecretExists {
      "nix-attic.netrc" = {
        owner = "root";
        group = "wheel";
        mode = "0440";
        content = ''
          machine ${atticHost}
            login token
            password ${config.sops.placeholder."nix/attic/token"}
        '';
      };
    };

    nix.settings = {
      substituters = [ atticCacheUrl ];
      trusted-public-keys = [
        "nix-fleet:SFqnNaEmgQD5T6UUi6eWOrjBNe+6oPaDo0/1rH9u1ok="
      ];
    } // lib.optionalAttrs atticSecretExists {
      netrc-file = config.sops.templates."nix-attic.netrc".path;
    };
  };
}
