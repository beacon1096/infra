{ config, lib, pkgs, ... }:

let
  cfg = config.beacoworks.quickshell-greeter;
  jsonFormat = pkgs.formats.json { };
  cachePath = "/var/cache/quickshell-greeter/cache.json";

  greeterAssets = pkgs.runCommand "quickshell-greeter-assets" { } ''
    mkdir -p "$out/icons"
    cp ${./quickshell-greeter/shell.qml} "$out/shell.qml"
    cp ${./quickshell-greeter/icons/sleep.svg} "$out/icons/sleep.svg"
    cp ${./quickshell-greeter/icons/reboot.svg} "$out/icons/reboot.svg"
    cp ${./quickshell-greeter/icons/poweroff.svg} "$out/icons/poweroff.svg"
  '';

  greeterConfig = jsonFormat.generate "quickshell-greeter.json" {
    background = cfg.background;
    panelFraction = cfg.panelFraction;
    showWelcome = cfg.showWelcome;
    defaultUser = cfg.defaultUser;
    defaultSession = cfg.defaultSession;
    envVars = cfg.envVars;
    sessionDirs = [
      {
        path = "${config.services.displayManager.sessionData.desktops}/share/wayland-sessions";
        isX11 = false;
      }
      {
        path = "${config.services.displayManager.sessionData.desktops}/share/xsessions";
        isX11 = true;
      }
    ];
  };

  greeterSession = pkgs.writeShellScript "quickshell-greeter-session" ''
    runtime_dir="''${XDG_RUNTIME_DIR:-/tmp}/quickshell-greeter"
    mkdir -p "$runtime_dir"
    runtime_json="$runtime_dir/runtime.json"
    ${pkgs.python3}/bin/python3 ${./quickshell-greeter/prepare-runtime.py} \
      ${greeterConfig} \
      ${lib.escapeShellArg cachePath} \
      "$runtime_json"

    status=0
    BEACOWORKS_GREETER_RUNTIME="$runtime_json" \
      QS_NO_RELOAD_POPUP=1 \
      QT_QPA_PLATFORM=wayland \
      ${lib.getExe cfg.package} --no-duplicate -p ${greeterAssets}/shell.qml "$@" || status=$?
    ${pkgs.sway}/bin/swaymsg exit
    exit "$status"
  '';

  swayConfig = pkgs.writeText "quickshell-greeter-sway.conf" ''
    xwayland disable
    output * scale ${toString cfg.outputScale}
    ${lib.optionalString (cfg.outputMode != "") "output * mode ${builtins.toJSON cfg.outputMode}"}
    seat seat0 xcursor_theme Adwaita 24
    exec ${greeterSession}
  '';

  greeterCommand = pkgs.writeShellScript "quickshell-greeter" ''
    export PATH=${lib.makeBinPath [ pkgs.coreutils pkgs.systemd pkgs.sway ]}:"$PATH"
    export XDG_SESSION_TYPE=wayland
    export XDG_CACHE_HOME=/var/cache/quickshell-greeter
    export XDG_CONFIG_HOME="''${XDG_RUNTIME_DIR:-/tmp}/quickshell-greeter"
    mkdir -p "$XDG_CONFIG_HOME"
    ${lib.optionalString (cfg.drmDevices != [ ]) ''
      # wlroots splits WLR_DRM_DEVICES on ':', so resolve symlinks (including PCI by-path) to /dev/dri/cardN.
      resolved_drm_devices=()
      for drm_device in ${lib.escapeShellArgs cfg.drmDevices}; do
        if resolved_device=$(readlink -f "$drm_device") && [ -e "$resolved_device" ]; then
          resolved_drm_devices+=("$resolved_device")
        fi
      done
      if [ "''${#resolved_drm_devices[@]}" -gt 0 ]; then
        WLR_DRM_DEVICES=$(IFS=:; printf '%s' "''${resolved_drm_devices[*]}")
        export WLR_DRM_DEVICES
      fi
    ''}
    exec ${pkgs.dbus}/bin/dbus-run-session ${pkgs.sway}/bin/sway ${lib.escapeShellArgs cfg.swayExtraArgs} --config ${swayConfig}
  '';
in
{
  options.beacoworks.quickshell-greeter = {
    enable = lib.mkEnableOption "the Quickshell sidebar greeter for greetd";

    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.quickshell;
      defaultText = lib.literalExpression "pkgs.quickshell";
      description = "Quickshell package used to run the greeter.";
    };

    background = lib.mkOption {
      type = lib.types.str;
      example = "/var/lib/beacon-appearance/current/img0155-pixel.png";
      description = "Absolute runtime background path readable by the greeter user.";
    };

    panelFraction = lib.mkOption {
      type = lib.types.addCheck lib.types.number (value: value > 0 && value < 1);
      default = 0.342;
      description = "Fraction of the output's logical width occupied by the left sidebar panel.";
    };

    outputScale = lib.mkOption {
      type = lib.types.addCheck lib.types.number (value: value > 0);
      default = 1.0;
      description = "Sway output scale used by the greeter.";
    };

    outputMode = lib.mkOption {
      type = lib.types.str;
      default = "";
      example = "2880x1920";
      description = "Sway output mode; an empty value keeps the preferred mode.";
    };

    swayExtraArgs = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = lib.optional (lib.elem "nvidia" config.services.xserver.videoDrivers) "--unsupported-gpu";
      defaultText = lib.literalExpression ''lib.optional (lib.elem "nvidia" config.services.xserver.videoDrivers) "--unsupported-gpu"'';
      description = "Additional Sway arguments; acknowledge NVIDIA drivers to suppress the greeter warning.";
    };

    drmDevices = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "/dev/dri/by-path/pci-0000:00:02.0-card" ];
      description = "Ordered DRM card paths exported to Sway via WLR_DRM_DEVICES (symlinks are resolved at launch so PCI by-path colons are not split).";
    };

    defaultUser = lib.mkOption {
      type = lib.types.str;
      default = "";
      description = "User name selected when the greeter has no saved choice (empty selects lowest UID >= 1000).";
    };

    defaultSession = lib.mkOption {
      type = lib.types.str;
      default = "Hyprland";
      description = "Session name selected when the greeter has no saved choice.";
    };

    showWelcome = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Show the welcome label above the clock.";
    };

    envVars = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Extra KEY=VALUE environment entries passed to greetd start_session.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = lib.hasPrefix "/" cfg.background;
        message = "beacoworks.quickshell-greeter.background must be an absolute runtime path.";
      }
      {
        assertion = !(config.beacoworks.nwg-hello.enable or false);
        message = "beacoworks.quickshell-greeter and beacoworks.nwg-hello cannot both be enabled.";
      }
    ];

    environment.systemPackages = [ cfg.package pkgs.adwaita-icon-theme ];
    fonts.packages = [ pkgs.dejavu_fonts ];

    services.greetd = {
      enable = true;
      settings.default_session = {
        command = toString greeterCommand;
        user = "greeter";
      };
    };

    systemd.tmpfiles.rules = [
      "d /var/cache/quickshell-greeter 0750 greeter greeter - -"
      "f ${cachePath} 0600 greeter greeter - {}"
    ];
  };
}
