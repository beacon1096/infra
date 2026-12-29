{ config, inputs, lib, pkgs, ... }:

let
  cfg = config.beacon.rea;
  isLinux = pkgs.stdenv.hostPlatform.isLinux;
  hasApktool = pkgs.stdenv.hostPlatform.isx86_64;

  rawReaPackage =
    if isLinux then
      inputs.rea.packages.${pkgs.stdenv.hostPlatform.system}.rea or null
    else
      null;

  # Upstream morluto/rea's nix/toolchain.nix leaves #!/usr/bin/env node in npm/npx/node-gyp,
  # which fails in sandboxed builds where /usr/bin/env does not exist.
  defaultReaPackage =
    if rawReaPackage != null then
      rawReaPackage.override {
        nodejs = rawReaPackage.nodejs.overrideAttrs (old: {
          postInstall = (old.postInstall or "") + ''
            for script in \
              "$out/lib/node_modules/npm/bin/npm-cli.js" \
              "$out/lib/node_modules/npm/bin/npx-cli.js" \
              "$out/lib/node_modules/npm/node_modules/node-gyp/bin/node-gyp.js"; do
              substituteInPlace "$script" \
                --replace-fail '#!/usr/bin/env node' "#!$out/bin/node"
            done
          '';
        });
      }
    else
      null;

  unstablePkgs = import inputs.nixpkgs-unstable {
    system = pkgs.stdenv.hostPlatform.system;
    config = pkgs.config;
  };

  jadxHeadlessMcpJar = pkgs.fetchurl {
    url = "https://github.com/1013503897/jadx-headless-mcp/releases/download/v0.8.0/jadx-headless-mcp-0.8.0-all.jar";
    sha256 = "4b9a01c23845c123c217840182d2b5f2c26a7ca20dec3d08810b310fc80a2372";
  };

  defaultToolchainPackages =
    (with unstablePkgs; [
      ghidra
      jdk25
      rizin
      gdb
      binutils
      binwalk
      wabt
      yara-x
      file
      wireshark-cli
      util-linux
      mitmproxy
      jadx
    ])
    ++ lib.optional hasApktool unstablePkgs.apktool;

  toolchainBinPath = lib.makeBinPath (defaultToolchainPackages ++ cfg.extraPackages);

  reaEnvDefaults =
    {
      GHIDRA_INSTALL_DIR = "${unstablePkgs.ghidra}/lib/ghidra";
      JAVA_HOME = "${unstablePkgs.jdk25.home}";
      REA_WABT_BIN_DIRECTORY = "${unstablePkgs.wabt}/bin";
      REA_JADX_MCP_JAR = "${jadxHeadlessMcpJar}";
    }
    // lib.optionalAttrs hasApktool {
      REA_APKTOOL_COMMAND = "${unstablePkgs.apktool}/bin/apktool";
    };

  reaWrapperArgs =
    [
      "--suffix"
      "PATH"
      ":"
      toolchainBinPath
    ]
    ++ lib.concatLists (
      lib.mapAttrsToList (name: value: [
        "--set-default"
        name
        value
      ]) reaEnvDefaults
    );

  reaWrapped = pkgs.symlinkJoin {
    name = "rea-wrapped-${cfg.package.version or "0"}";
    paths = [ cfg.package ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      for bin in rea rea-agents; do
        if [ -e "$out/bin/$bin" ]; then
          rm "$out/bin/$bin"
          makeWrapper "${cfg.package}/bin/$bin" "$out/bin/$bin" \
            ${lib.escapeShellArgs reaWrapperArgs}
        fi
      done
    '';
  };

  reaSkillDir = "${cfg.package}/lib/node_modules/rea-agents/skills";

  reaGuidanceFile = pkgs.writeText "rea-nix-guidance.md" ''
    # REA Reverse-Engineering Session

    - The REA MCP server (`rea`) is already attached to this session with preinstalled providers: `ghidra`, `rizin`, `gdb`, `objdump`, `binwalk`, `wabt`, `yr`, `file`, `tshark`, `capinfos`, `mitmdump`, `jadx`${lib.optionalString hasApktool ", `apktool`"}.
    - If a task requires an external tool that is not preinstalled (for example `unblob`, `sigrok-cli`, `adb`, or `pwntools`), do not modify NixOS configuration. Invoke the equivalent REA CLI command with `nix shell nixpkgs#<pkg> --command rea <subcommand> ...` (or `nix run nixpkgs#<pkg> -- ...`), because the already-running `rea mcp` server keeps its startup `PATH`.
  '';

  piReaExtension = pkgs.writeText "pi-rea-extension.ts" ''
    export default function (pi) {
      pi.registerMcpServer("rea", {
        command: ${builtins.toJSON "${reaWrapped}/bin/rea"},
        args: ["mcp"],
        timeout: 450,
        description: "Reverse Engineer Anything (REA) static/dynamic analysis and decompilation MCP server",
      });
    }
  '';

  reaPi = pkgs.writeShellScriptBin "rea-pi" ''
    case "''${1:-}" in
      install|remove|uninstall|update|list|config|auth|mcp|-h|--help|-v|--version)
        exec "${config.beacon.pi.package}/bin/pi" "$@"
        ;;
      *)
        exec "${config.beacon.pi.package}/bin/pi" \
          -e "${piReaExtension}" \
          --skill "${reaSkillDir}" \
          --append-system-prompt "${reaGuidanceFile}" \
          "$@"
        ;;
    esac
  '';

  opencodeReaConfig = pkgs.writeText "opencode-rea.json" (
    builtins.toJSON {
      "$schema" = "https://opencode.ai/config.json";
      mcp.servers.rea = {
        type = "local";
        command = [
          "${reaWrapped}/bin/rea"
          "mcp"
        ];
        timeout = 450000;
      };
      skills = [ reaSkillDir ];
      instructions = [ "${reaGuidanceFile}" ];
    }
  );

  reaOpencode = pkgs.writeShellScriptBin "rea-opencode" ''
    export OPENCODE_CONFIG="${opencodeReaConfig}"
    case "''${1:-}" in
      serve|acp|upgrade|update|uninstall|service|pair|machine|-h|--help|-v|--version)
        exec "${config.programs.opencode.package}/bin/opencode" "$@"
        ;;
    esac
    for arg in "$@"; do
      case "$arg" in
        --standalone|--server|--server=*)
          exec "${config.programs.opencode.package}/bin/opencode" "$@"
          ;;
      esac
    done
    exec "${config.programs.opencode.package}/bin/opencode" --standalone "$@"
  '';
in
{
  options.beacon.rea = {
    enable = lib.mkEnableOption "REA reverse-engineering MCP and client wrappers";
    package = lib.mkOption {
      type = lib.types.nullOr lib.types.package;
      default = defaultReaPackage;
      description = "REA CLI and MCP server package.";
    };
    extraPackages = lib.mkOption {
      type = lib.types.listOf lib.types.package;
      default = [ ];
      description = "Additional toolchain packages appended to the wrapped REA PATH.";
    };
  };

  config = lib.mkIf (cfg.enable && isLinux && cfg.package != null) {
    home.packages =
      [ reaWrapped ]
      ++ lib.optional config.beacon.pi.enable reaPi
      ++ lib.optional config.programs.opencode.enable reaOpencode;
  };
}
