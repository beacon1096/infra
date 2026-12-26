{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.beacoworks.forgejoRunner;
  runnerPackages = [
    config.nix.package
  ]
  ++ (with pkgs; [
    attic-client
    bash
    coreutils
    curl
    findutils
    gawk
    gitMinimal
    gnugrep
    gnused
    gnutar
    gzip
    jq
    nodejs
    openssh
    python3
    unzip
    wget
    xz
    zstd
  ]);
  runnerLabels = lib.concatStringsSep "," cfg.labels;
  runnerState = "/var/lib/forgejo-runner";
  maintenanceMarker = "/var/lib/forgejo-runner-maintenance";
  runnerService = "forgejo-runner.service";
  runnerConfig = (pkgs.formats.yaml { }).generate "forgejo-runner.yaml" {
    runner = {
      capacity = cfg.capacity;
      timeout = "12h";
      shutdown_timeout = "12h";
      fetch_timeout = "5m";
    };
    cache = {
      enabled = true;
    };
  };
  runnerStart = pkgs.writeShellScript "forgejo-runner-start" ''
    set -euo pipefail
    umask 077
    mkdir -p ${runnerState}
    cd ${runnerState}
    token="$(cat ${config.sops.secrets."forgejo/runner/token".path})"
    token_hash="$(${lib.getExe' pkgs.coreutils "sha256sum"} ${config.sops.secrets."forgejo/runner/token".path} | cut -d' ' -f1)"
    old_token_hash="$(cat .token-hash 2>/dev/null || true)"
    old_labels="$(cat .labels 2>/dev/null || true)"
    if [[ ! -e .runner || "$token_hash" != "$old_token_hash" || ${lib.escapeShellArg runnerLabels} != "$old_labels" ]]; then
      rm -f .runner
      ${lib.getExe pkgs.forgejo-runner} register --no-interactive \
        --instance https://forgejo.beaco.works \
        --token "$token" \
        --name ${lib.escapeShellArg config.networking.hostName} \
        --labels ${lib.escapeShellArg runnerLabels} \
        --config ${runnerConfig}
      printf '%s' "$token_hash" > .token-hash
      printf '%s' ${lib.escapeShellArg runnerLabels} > .labels
    fi

    exec ${lib.getExe pkgs.forgejo-runner} daemon --config ${runnerConfig}
  '';
in
{
  options.beacoworks.forgejoRunner = {
    enable = lib.mkEnableOption "Forgejo Actions host runner";

    labels = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        "nix-builder-aarch64-linux:host"
      ];
      description = "Runner labels registered with Forgejo Actions.";
    };

    capacity = lib.mkOption {
      type = lib.types.ints.positive;
      default = 1;
      description = "Maximum concurrent jobs executed by this runner.";
    };

    tokenSecretFile = lib.mkOption {
      type = lib.types.path;
      default = ../../secrets/shared/forgejo-runner.yaml;
      description = "SOPS file providing forgejo/runner/token.";
    };

    maintenance = {
      drain = lib.mkOption {
        type = lib.types.str;
        default = "Sat *-*-* 15:00:00";
        description = "Systemd OnCalendar schedule to drain the runner before store GC.";
      };
      maintain = lib.mkOption {
        type = lib.types.str;
        default = "Sun *-*-* 03:15:00";
        description = "Systemd OnCalendar schedule to run nix-collect-garbage and nix-store --optimise.";
      };
      resume = lib.mkOption {
        type = lib.types.str;
        default = "Sun *-*-* 04:25:00";
        description = "Systemd OnCalendar schedule to resume the runner after maintenance.";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    sops.secrets."forgejo/runner/token" = {
      sopsFile = cfg.tokenSecretFile;
      owner = "root";
      group = "root";
      mode = "0400";
    };

    environment.systemPackages = [ pkgs.forgejo-runner ];

    nix.gc.automatic = lib.mkForce false;
    nix.optimise.automatic = lib.mkForce false;

    systemd.services = {
      forgejo-runner = {
        description = "Forgejo Actions host runner";
        wantedBy = [ "multi-user.target" ];
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        unitConfig.ConditionPathExists = "!${maintenanceMarker}";
        path = runnerPackages;
        environment = {
          HOME = runnerState;
        };
        serviceConfig = {
          ExecStart = runnerStart;
          WorkingDirectory = runnerState;
          StateDirectory = "forgejo-runner";
          StateDirectoryMode = "0700";
          Restart = "always";
          RestartSec = "10s";
          KillMode = "mixed";
          TimeoutStopSec = "12h5m";
        };
      };

      forgejo-runner-drain = {
        description = "Drain the Forgejo runner before Nix store maintenance";
        serviceConfig = {
          Type = "oneshot";
          TimeoutStartSec = "12h10m";
        };
        path = [
          pkgs.coreutils
          pkgs.systemd
        ];
        script = ''
          install -m 000 /dev/null ${maintenanceMarker}
          systemctl stop ${runnerService}
        '';
      };

      forgejo-runner-store-maintenance = {
        description = "Garbage collect and optimise the Forgejo runner Nix store";
        serviceConfig = {
          Type = "oneshot";
          TimeoutStartSec = "1h";
          TimeoutStopSec = "5m";
        };
        path = [
          config.nix.package
          pkgs.coreutils
          pkgs.systemd
        ];
        script = ''
          runner_state="$(systemctl show --property=ActiveState --value ${runnerService})"
          if [ ! -e ${maintenanceMarker} ] || [ "$runner_state" != inactive ]; then
            echo "Skipping store maintenance: runner state is $runner_state"
            exit 0
          fi

          nix-collect-garbage --delete-older-than 7d
          nix-store --optimise
        '';
      };

      forgejo-runner-resume = {
        description = "Resume the Forgejo runner after Nix store maintenance";
        after = [ "forgejo-runner-store-maintenance.service" ];
        serviceConfig.Type = "oneshot";
        path = [
          pkgs.coreutils
          pkgs.systemd
        ];
        script = ''
          rm -f ${maintenanceMarker}
          systemctl start ${runnerService}
        '';
      };
    };

    systemd.timers = {
      forgejo-runner-drain = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = cfg.maintenance.drain;
          Persistent = false;
          RandomizedDelaySec = "0";
        };
      };
      forgejo-runner-store-maintenance = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = cfg.maintenance.maintain;
          Persistent = false;
          RandomizedDelaySec = "0";
        };
      };
      forgejo-runner-resume = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = cfg.maintenance.resume;
          Persistent = true;
          RandomizedDelaySec = "0";
        };
      };
    };
  };
}
