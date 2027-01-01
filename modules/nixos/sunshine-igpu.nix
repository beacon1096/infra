# Shared Intel iGPU VAAPI Sunshine configuration for dual-GPU NUC hosts
# (keeps the discrete NVIDIA GPU free for games/inference while auto-matching
# Moonlight client resolution on the shared HDMI dummy plugs).
{ config, lib, pkgs, ... }:

let
  sunshineHyprlandMode = pkgs.writeShellScript "sunshine-hyprland-mode" ''
    set -euo pipefail

    export PATH=${lib.makeBinPath [ pkgs.coreutils pkgs.findutils pkgs.jq pkgs.hyprland ]}:$PATH

    DUMMY_DESC="BBC HDP-V105 demoset-1"
    DEFAULT_MODE="1920x1080@120"
    DEFAULT_SCALE="1"

    runtime_dir="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
    hypr_dir="$runtime_dir/hypr"
    [ -d "$hypr_dir" ] || exit 0

    if [ -z "''${HYPRLAND_INSTANCE_SIGNATURE:-}" ]; then
      sig_dir=$(find "$hypr_dir" -mindepth 1 -maxdepth 1 -type d -print -quit)
      [ -n "$sig_dir" ] || exit 0
      export HYPRLAND_INSTANCE_SIGNATURE="''${sig_dir##*/}"
    fi
    export XDG_RUNTIME_DIR="$runtime_dir"

    # Only adjust resolution when the shared HDMI dummy plug is attached;
    # resolve its connector name (e.g. HDMI-A-1) so runtime hl.monitor overrides
    # static desc: rules in hyprland.lua, while leaving real monitors untouched.
    monitor_name=$(hyprctl monitors -j | jq -r --arg desc "$DUMMY_DESC" '.[] | select(.description == $desc) | .name' | head -n 1)
    [ -n "$monitor_name" ] || exit 0

    case "''${1:-}" in
      apply)
        width="''${SUNSHINE_CLIENT_WIDTH:-1920}"
        height="''${SUNSHINE_CLIENT_HEIGHT:-1080}"
        fps="''${SUNSHINE_CLIENT_FPS:-60}"

        [[ "$width" =~ ^[0-9]+$ ]] || width=1920
        [[ "$height" =~ ^[0-9]+$ ]] || height=1080
        [[ "$fps" =~ ^[0-9]+$ ]] || fps=60

        scale="1"
        if (( width > 1920 || height > 1080 )); then
          scale="1.5"
          # HDMI 2.0 dummy plug caps pixel clock at ~600 MHz; keep >1080p at <=60 Hz
          # so 2560x1440 / 2880x1800 / 3840x2160 lock cleanly without falling back.
          if (( fps > 60 )); then
            fps=60
          fi
        fi

        hyprctl eval "hl.monitor({ output = \"''${monitor_name}\", mode = \"''${width}x''${height}@''${fps}\", position = \"0x0\", scale = ''${scale} })" >/dev/null
        # Force an immediate compositor frame so Hyprland commits the DRM modeset
        # on an idle desktop before Sunshine starts KMS capture.
        hyprctl dispatch movecursor 10 10 >/dev/null || true
        sleep 0.2
        ;;
      reset)
        hyprctl eval "hl.monitor({ output = \"''${monitor_name}\", mode = \"''${DEFAULT_MODE}\", position = \"0x0\", scale = ''${DEFAULT_SCALE} })" >/dev/null
        hyprctl dispatch movecursor 10 10 >/dev/null || true
        ;;
    esac
  '';
in
{
  imports = [
    ./quickshell-greeter.nix
  ];

  # Pin compositors to the Intel iGPU even when BIOS marks the discrete GPU as boot_vga;
  # udev provides a colon-free symlink because Aquamarine splits AQ_DRM_DEVICES on ':'.
  services.udev.extraRules = ''
    ACTION!="remove", SUBSYSTEM=="drm", ENV{DEVTYPE}=="drm_minor", KERNEL=="card*", KERNELS=="0000:00:02.0", DRIVERS=="i915|xe", SYMLINK+="dri/intel-igpu"
  '';

  beacoworks.quickshell-greeter.drmDevices = lib.mkDefault [
    "/dev/dri/by-path/pci-0000:00:02.0-card"
  ];

  hardware.graphics = {
    enable = true;
    extraPackages = with pkgs; [
      intel-media-driver
    ];
  };

  services.sunshine = {
    enable = true;
    capSysAdmin = true;
    openFirewall = true;
    settings = {
      sunshine_name = lib.mkDefault config.networking.hostName;
      capture = "kms";
      encoder = "vaapi";
      adapter_name = lib.mkDefault "/dev/dri/by-path/pci-0000:00:02.0-render";
      # Workaround for LizardByte/Sunshine#5792 (auto=0 aborts Gen9.5 HEVC); remove once Sunshine includes #5797.
      vaapi_quality = lib.mkDefault "speed";
      upnp = "disabled";
      origin_web_ui_allowed = "pc";
      global_prep_cmd = builtins.toJSON [
        {
          do = "${sunshineHyprlandMode} apply";
          undo = "${sunshineHyprlandMode} reset";
        }
      ];
    };
    applications.apps = [{ name = "Desktop"; }];
  };

  # Apply the 1080p@120 default via connector name on Hyprland startup rather than
  # a static desc: monitor rule (static desc: rules in hyprland.lua take precedence
  # over runtime hl.monitor updates on Hyprland 0.55+).
  home-manager.users.beacon.wayland.windowManager.hyprland.settings = {
    env = [
      { _args = [ "AQ_DRM_DEVICES" "/dev/dri/intel-igpu" ]; }
    ];
    on = [
      {
        _args = [
          "hyprland.start"
          (lib.generators.mkLuaInline ''
            function()
              hl.exec_cmd(${lib.generators.toLua { } "${sunshineHyprlandMode} reset"})
            end'')
        ];
      }
    ];
  };
}
