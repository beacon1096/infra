{ config, lib, pkgs, ... }:

let
  cfg = config.services.thorBasalt;
  runtimeDir = "/run/thor-basalt";
  run = pkgs.writeShellApplication {
    name = "thor-basalt-run";
    runtimeInputs = with pkgs; [ coreutils docker gawk jq python3 ];
    text = builtins.readFile ./basalt/run.sh;
  };
  guard = pkgs.writeShellApplication {
    name = "thor-basalt-memwatch";
    runtimeInputs = with pkgs; [ coreutils gawk systemd ];
    text = builtins.readFile ./flash-next/memwatch.sh;
  };
  otherUnits = [
    "thor-inference.service"
    "thor-inference-experiment.service"
    "thor-inference-memwatch.service"
    "thor-inference-experiment-memwatch.service"
    "thor-inference-healthcheck.service"
    "thor-inference-healthcheck.timer"
    "thor-flash-next.service"
    "thor-flash-next-memwatch.service"
    "thor-tensorfold.service"
    "thor-tensorfold-memwatch.service"
  ];
in
{
  options.services.thorBasalt = {
    parallel = lib.mkOption {
      type = lib.types.ints.between 1 8;
      default = 8;
      description = "Maximum concurrent sequences served by Thor Basalt.";
    };
    servedModelName = lib.mkOption {
      type = lib.types.str;
      default = "Muse-Glimmer-1.5-30B-NVFP4";
      description = "OpenAI model alias exposed by Thor Basalt.";
    };
    uncensoredModelName = lib.mkOption {
      type = lib.types.str;
      default = "Muse-Glimmer-1.5-30B-NVFP4-uncensored";
      description = "OpenAI model alias exposed by Thor Basalt with the decode-only refusal-direction control vector.";
    };
  };

  config.systemd.services = {
    thor-basalt = {
      description = "Thor Muse-Glimmer-1.5-30B Basalt v0.12.0 NVFP4 native (explicit start only)";
      requires = [ "docker.service" "thor-basalt-memwatch.service" ];
      bindsTo = [ "thor-basalt-memwatch.service" ];
      after = [ "docker.service" "thor-basalt-memwatch.service" ] ++ otherUnits;
      conflicts = otherUnits;
      environment = {
        MODEL_ROOT = "/var/lib/thor-inference/basalt/muse-glimmer-1.5-30b-nvfp4";
        CACHE_DIR = "/var/lib/thor-basalt";
        RUNTIME_DIR = runtimeDir;
        PARALLEL = toString cfg.parallel;
        PORT = toString config.services.thorInference.proxyPort;
        SERVED_MODEL_NAME = cfg.servedModelName;
        UNCENSORED_MODEL_NAME = cfg.uncensoredModelName;
      };
      serviceConfig = {
        Type = "exec";
        ExecStart = "${run}/bin/thor-basalt-run";
        ExecStop = "${run}/bin/thor-basalt-run cleanup";
        ExecStopPost = "${run}/bin/thor-basalt-run cleanup";
        Restart = "no";
        TimeoutStartSec = 60;
        TimeoutStopSec = 45;
        StateDirectory = "thor-basalt";
        StateDirectoryMode = "0700";
        RuntimeDirectory = "thor-basalt";
        RuntimeDirectoryMode = "0700";
        RuntimeDirectoryPreserve = "yes";
      };
    };
    thor-basalt-memwatch = {
      description = "Host memory stop guard for Thor Basalt";
      partOf = [ "thor-basalt.service" ];
      unitConfig.StopWhenUnneeded = true;
      serviceConfig = {
        ExecStart = "${guard}/bin/thor-basalt-memwatch thor-basalt.service ${runtimeDir}";
        Restart = "no";
        RuntimeDirectory = "thor-basalt";
        RuntimeDirectoryMode = "0700";
        RuntimeDirectoryPreserve = "yes";
      };
    };
  };
}
