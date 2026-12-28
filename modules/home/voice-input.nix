{ config, lib, pkgs, ... }:

let
  cfg = config.beacon.voiceInput;
  voiceInput = pkgs.writeShellApplication {
    name = "voice-input";
    runtimeInputs = with pkgs; [ python3 pipewire hyprland libnotify wtype wl-clipboard ];
    text = ''
      exec python3 ${./voice-input.py} "$@"
    '';
  };
in
{
  options.beacon.voiceInput = {
    enable = lib.mkEnableOption "on-demand speech input in Hyprland";
    configFile = lib.mkOption {
      type = lib.types.str;
      description = "Runtime JSON file containing base_url, api_key, model and optional language; must not be in the Nix store.";
    };
    shortcut = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "SUPER + SHIFT + F23";
      description = "Hyprland Lua key combination for toggling recording on key release.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = pkgs.stdenv.hostPlatform.isLinux && config.wayland.windowManager.hyprland.enable;
        message = "beacon.voiceInput requires Linux with Hyprland.";
      }
      {
        assertion = lib.hasPrefix "/" cfg.configFile && !(lib.hasPrefix builtins.storeDir cfg.configFile);
        message = "beacon.voiceInput.configFile must be an absolute runtime path outside the Nix store.";
      }
    ];

    home.packages = [ voiceInput ];
    wayland.windowManager.hyprland.settings.bind = lib.optional (cfg.shortcut != null) {
      _args = [
        cfg.shortcut
        (lib.generators.mkLuaInline "hl.dsp.exec_cmd(${lib.generators.toLua { } "${voiceInput}/bin/voice-input toggle"})")
        { release = true; }
      ];
    };

    systemd.user.services.voice-input = {
      Unit = {
        Description = "On-demand speech input";
        After = [ "graphical-session.target" ];
        PartOf = [ "graphical-session.target" ];
      };
      Service = {
        ExecStart = "${voiceInput}/bin/voice-input serve --config ${lib.escapeShellArg cfg.configFile}";
        Restart = "on-failure";
        RestartSec = 2;
        RuntimeDirectory = "beacon-voice-input";
        RuntimeDirectoryMode = "0700";
        UMask = "0077";
        KillMode = "control-group";
        TimeoutStopSec = 5;
        NoNewPrivileges = true;
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };
  };
}
