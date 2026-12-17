{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.services.strataInference;
  runDir = "${cfg.dataDir}/runtime";
  logDir = "${cfg.dataDir}/logs";
  runConfig = "${runDir}/service.json";
  engineLog = "${logDir}/engine.log";

  serviceJson = pkgs.writeText "strata-service-template.json" (
    builtins.toJSON {
      exe = "${cfg.package}/bin/strata";
      cwd = cfg.dataDir;
      tokenizer = "${cfg.packDir}/tokenizer";
      model_name = cfg.modelName;
      host = cfg.host;
      port = cfg.port;
      gpu = cfg.gpu;
      open_browser = false;
      allowed_hosts = cfg.allowedHosts;
      log = engineLog;
      env = {
        CUDA_VISIBLE_DEVICES = toString cfg.gpu;
        CUDA_DEVICE_ORDER = "PCI_BUS_ID";
      }
      // cfg.extraEnv;
      args = [
        "--pack"
        cfg.packDir
        "--native"
        cfg.trunkFile
        "--native-dense-gguf"
        cfg.trunkFile
        "--ple-gguf"
        cfg.pleFile
        "--expert-profile"
        cfg.expertProfileFile
        "--mtp"
        cfg.mtpDir
        "--max-context"
        (toString cfg.maxContext)
      ]
      ++ cfg.extraArgs;
    }
  );

  prepare = pkgs.writeShellScript "strata-inference-prepare" ''
    set -euo pipefail
    for p in \
      ${lib.escapeShellArg "${cfg.packDir}/dense.bin"} \
      ${lib.escapeShellArg "${cfg.packDir}/tokenizer/tokenizer.json"} \
      ${lib.escapeShellArg cfg.trunkFile} \
      ${lib.escapeShellArg cfg.pleFile} \
      ${lib.escapeShellArg cfg.expertProfileFile} \
      ${lib.escapeShellArg "${cfg.mtpDir}/dense.bin"}; do
      test -e "$p" || { echo "missing required Strata artifact: $p" >&2; exit 1; }
    done
    ${lib.getBin config.hardware.nvidia.package}/bin/nvidia-smi >/dev/null
    ${pkgs.python3}/bin/python3 - ${lib.escapeShellArg cfg.host} ${toString cfg.port} <<'PY'
    import socket
    import sys

    host, port = sys.argv[1], int(sys.argv[2])
    with socket.socket() as sock:
        sock.settimeout(1)
        if sock.connect_ex((host, port)) == 0:
            raise SystemExit(f"Port {host}:{port} is already occupied; stop the manual Strata session first")
    PY
    ${pkgs.coreutils}/bin/mkdir -p ${lib.escapeShellArg runDir} ${lib.escapeShellArg logDir}
    ${pkgs.coreutils}/bin/install -m 0600 ${serviceJson} ${lib.escapeShellArg runConfig}
  '';

  ready = pkgs.writeShellScript "strata-inference-ready" ''
    exec ${pkgs.python3}/bin/python3 - ${lib.escapeShellArg cfg.host} ${toString cfg.port} ${toString cfg.maxContext} ${lib.escapeShellArg cfg.modelName} <<'PY'
    import json
    import sys
    import time
    import urllib.request

    host, port, max_ctx, model = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), sys.argv[4]
    deadline = time.monotonic() + 300
    while time.monotonic() < deadline:
        try:
            with urllib.request.urlopen(f"http://{host}:{port}/health", timeout=3) as reply:
                state = json.load(reply)
            if (
                state.get("loaded") is True
                and state.get("max_context") == max_ctx
                and state.get("model") == model
            ):
                raise SystemExit(0)
        except (OSError, ValueError):
            pass
        time.sleep(2)
    raise SystemExit(f"Strata did not load {model} at context {max_ctx} within 300 seconds")
    PY
  '';
in
{
  options.services.strataInference = {
    enable = lib.mkEnableOption "Strata local LLM inference server";

    package = lib.mkOption {
      type = lib.types.package;
      description = "Strata engine and server package providing bin/strata and bin/strata-server.";
    };

    description = lib.mkOption {
      type = lib.types.str;
      default = "Strata local LLM inference server";
      description = "Systemd unit description.";
    };

    user = lib.mkOption {
      type = lib.types.str;
      default = "beacon";
      description = "System user running the Strata inference service.";
    };

    group = lib.mkOption {
      type = lib.types.str;
      default = "users";
      description = "System group running the Strata inference service.";
    };

    dataDir = lib.mkOption {
      type = lib.types.str;
      default = "/opt/strata";
      description = "Managed root directory holding Strata weights, packs, runtime config, and logs.";
    };

    packDir = lib.mkOption {
      type = lib.types.str;
      description = "Path to the Strata native pack directory (containing dense.bin and tokenizer/).";
    };

    trunkFile = lib.mkOption {
      type = lib.types.str;
      description = "Path to the prepared trunk GGUF passed to --native and --native-dense-gguf.";
    };

    pleFile = lib.mkOption {
      type = lib.types.str;
      description = "Path to the Engram/PLE GGUF passed to --ple-gguf.";
    };

    mtpDir = lib.mkOption {
      type = lib.types.str;
      description = "Path to the extracted MTP runtime directory passed to --mtp.";
    };

    expertProfileFile = lib.mkOption {
      type = lib.types.str;
      description = "Path to the ranked expert profile binary passed to --expert-profile.";
    };

    modelName = lib.mkOption {
      type = lib.types.str;
      default = "qwen4-35b-a3b-gsq-iq3_xxs";
      description = "Served OpenAI model identifier reported by /v1/models and /health.";
    };

    maxContext = lib.mkOption {
      type = lib.types.int;
      default = 262144;
      description = "Maximum context length passed to --max-context.";
    };

    gpu = lib.mkOption {
      type = lib.types.int;
      default = 0;
      description = "CUDA device index (PCI_BUS_ID ordering).";
    };

    host = lib.mkOption {
      type = lib.types.str;
      default = "127.0.0.1";
      description = "Loopback bind address for the Strata HTTP server.";
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 8080;
      description = "Loopback TCP port for the Strata HTTP server.";
    };

    allowedHosts = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Extra HTTP Host headers accepted by Strata DNS-rebinding checks.";
    };

    extraArgs = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Additional CLI arguments appended to the strata engine invocation.";
    };

    extraEnv = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
      description = "Additional environment variables merged into the Strata engine config.";
    };

    memoryHigh = lib.mkOption {
      type = lib.types.str;
      default = "40G";
      description = "systemd MemoryHigh limit for strata-inference.service.";
    };

    memoryMax = lib.mkOption {
      type = lib.types.str;
      default = "44G";
      description = "systemd MemoryMax hard limit for strata-inference.service.";
    };

    enableTailnetProxy = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Expose the loopback Strata port over Tailscale Serve TCP.";
    };

    tailnetPort = lib.mkOption {
      type = lib.types.port;
      default = 8889;
      description = "Tailscale Serve TCP port forwarding to the local Strata HTTP server.";
    };
  };

  config = lib.mkIf cfg.enable {
    systemd.tmpfiles.rules = [
      "d ${cfg.dataDir} 0755 ${cfg.user} ${cfg.group} -"
      "d ${cfg.dataDir}/models 0755 ${cfg.user} ${cfg.group} -"
      "d ${cfg.dataDir}/weights 0755 ${cfg.user} ${cfg.group} -"
      "d ${cfg.dataDir}/derived 0755 ${cfg.user} ${cfg.group} -"
      "d ${runDir} 0750 ${cfg.user} ${cfg.group} -"
      "d ${logDir} 0750 ${cfg.user} ${cfg.group} -"
    ];

    systemd.services.strata-inference = {
      description = cfg.description;
      wantedBy = [ "multi-user.target" ];
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      path = [ pkgs.coreutils ];
      serviceConfig = {
        Type = "exec";
        User = cfg.user;
        Group = cfg.group;
        SupplementaryGroups = [
          "video"
          "render"
        ];
        WorkingDirectory = "${cfg.package}/share/strata/terminal";
        Environment = [
          "HOME=/home/${cfg.user}"
          "PYTHONDONTWRITEBYTECODE=1"
          "LD_LIBRARY_PATH=/run/opengl-driver/lib"
        ];
        ExecStartPre = prepare;
        ExecStart = lib.escapeShellArgs [
          "${cfg.package}/bin/strata-server"
          "--engine"
          "strata"
          "--config"
          runConfig
          "--port"
          (toString cfg.port)
        ];
        ExecStartPost = ready;
        Restart = "on-failure";
        RestartSec = 15;
        TimeoutStartSec = 360;
        TimeoutStopSec = 90;
        MemoryHigh = cfg.memoryHigh;
        MemoryMax = cfg.memoryMax;
        MemorySwapMax = 0;
        LimitMEMLOCK = "infinity";
        NoNewPrivileges = true;
        PrivateTmp = true;
        BindPaths = [ cfg.dataDir ];
        ReadWritePaths = [
          runDir
          logDir
        ];
        KillMode = "control-group";
      };
    };

    systemd.services.strata-tailnet-proxy = lib.mkIf cfg.enableTailnetProxy {
      description = "Tailnet TCP entry for Strata";
      wantedBy = [ "multi-user.target" ];
      requires = [
        "tailscaled.service"
        "strata-inference.service"
      ];
      after = [
        "tailscaled.service"
        "strata-inference.service"
      ];
      partOf = [
        "tailscaled.service"
        "strata-inference.service"
      ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "${config.services.tailscale.package}/bin/tailscale serve --bg --yes --tcp=${toString cfg.tailnetPort} tcp://${cfg.host}:${toString cfg.port}";
        ExecStop = "-${config.services.tailscale.package}/bin/tailscale serve --yes --tcp=${toString cfg.tailnetPort} off";
        Restart = "on-failure";
        RestartSec = 15;
      };
    };
  };
}
