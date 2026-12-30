{ inputs, pkgs, lib, ... }:

let
  hybridDisplayRecover = pkgs.writeShellApplication {
    name = "hybrid-display-recover";
    runtimeInputs = with pkgs; [
      coreutils
      findutils
      gawk
      gnugrep
      hyprland
      kbd
      procps
      systemd
      util-linux
    ];
    text = ''
      force=0
      for arg in "$@"; do
        case "$arg" in
          --force) force=1 ;;
          -h|--help)
            cat <<'EOF'
      Usage: sudo hybrid-display-recover [--force]

      Recover ThinkBook Plus Hybrid eDP-1 black screen after Android -> PC switch
      without restarting Hyprland or losing open windows.

      Without --force: runs Hyprland DPMS off/on first, then escalates to DRM
      connector off/detect + VT bounce only if kernel eDP/backlight stays off.
      With --force: runs DRM connector off/detect + VT bounce directly.
      EOF
            exit 0
            ;;
          *)
            echo "hybrid-display-recover: unknown argument: $arg" >&2
            exit 2
            ;;
        esac
      done

      if [ "$(id -u)" -ne 0 ]; then
        echo "hybrid-display-recover: root required (run: sudo hybrid-display-recover)" >&2
        exit 1
      fi

      test -d /run/user/1000/hypr || exit 0
      socketDir=$(find /run/user/1000/hypr -mindepth 1 -maxdepth 1 -type d -print -quit)
      test -n "$socketDir" || exit 0
      hyprSig="''${socketDir##*/}"

      shopt -s nullglob
      panels=(/sys/class/drm/card*-eDP-1)
      if [ "''${#panels[@]}" -ne 1 ]; then
        echo "hybrid-display-recover: expected 1 eDP-1 connector, found ''${#panels[@]}" >&2
        exit 1
      fi
      panelDir="''${panels[0]}"
      panelStatus="$panelDir/status"
      backlightDir="/sys/class/backlight/intel_backlight"

      run_hyprctl() {
        runuser -u beacon -- env \
          XDG_RUNTIME_DIR=/run/user/1000 \
          HYPRLAND_INSTANCE_SIGNATURE="$hyprSig" \
          timeout 6s hyprctl "$@"
      }

      panel_is_live() {
        local enabled dpms bl_power brightness actual
        enabled=$(cat "$panelDir/enabled" 2>/dev/null || true)
        dpms=$(cat "$panelDir/dpms" 2>/dev/null || true)
        [ "$enabled" = "enabled" ] && [ "$dpms" = "On" ] || return 1
        if [ -d "$backlightDir" ]; then
          bl_power=$(cat "$backlightDir/bl_power" 2>/dev/null || echo 4)
          brightness=$(cat "$backlightDir/brightness" 2>/dev/null || echo 0)
          actual=$(cat "$backlightDir/actual_brightness" 2>/dev/null || echo 0)
          [ "$bl_power" = "0" ] || return 1
          if [ "$brightness" != "0" ] && [ "$actual" = "0" ]; then
            return 1
          fi
        fi
        return 0
      }

      if [ "$force" -eq 0 ]; then
        run_hyprctl dispatch dpms off eDP-1 >/dev/null 2>&1 || true
        sleep 2
        run_hyprctl dispatch dpms on eDP-1 >/dev/null 2>&1 || true
        sleep 2
        if panel_is_live; then
          exit 0
        fi
      fi

      desktopVt=$(fgconsole 2>/dev/null || echo 1)
      case "$desktopVt" in
        ""|*[!0-9]*) desktopVt=1 ;;
      esac

      occupiedVts=$(loginctl list-sessions --no-legend 2>/dev/null | awk '{print $5}' || true)
      bounceVt=""
      for candidate in 2 3 4 5 6; do
        if [ "$candidate" != "$desktopVt" ] && ! printf '%s\n' "$occupiedVts" | grep -qx "tty$candidate"; then
          bounceVt="$candidate"
          break
        fi
      done
      if [ -z "$bounceVt" ]; then
        echo "hybrid-display-recover: no free VT available for bounce" >&2
        exit 1
      fi

      restore() {
        set +e
        printf 'detect\n' > "$panelStatus"
        chvt "$desktopVt"
      }
      trap restore EXIT
      trap 'exit 130' INT
      trap 'exit 143' TERM

      printf 'off\n' > "$panelStatus"
      chvt "$bounceVt"
      sleep 1
      chvt "$desktopVt"
      sleep 2

      printf 'detect\n' > "$panelStatus"
      chvt "$bounceVt"
      sleep 1
      chvt "$desktopVt"
      sleep 3

      if ! runuser -u beacon -- env XDG_RUNTIME_DIR=/run/user/1000 systemctl --user restart waybar.service >/dev/null 2>&1; then
        if pgrep -u beacon -x waybar >/dev/null 2>&1; then
          pkill -u beacon -x waybar || true
          sleep 1
          run_hyprctl dispatch exec waybar >/dev/null 2>&1 || true
        fi
      fi

      echo "eDP-1: status=$(cat "$panelStatus") enabled=$(cat "$panelDir/enabled") dpms=$(cat "$panelDir/dpms")"
      if [ -d "$backlightDir" ]; then
        echo "backlight: brightness=$(cat "$backlightDir/brightness") actual=$(cat "$backlightDir/actual_brightness") bl_power=$(cat "$backlightDir/bl_power")"
      fi
      panel_is_live
    '';
  };
in

{
  imports = [
    ./hardware-configuration.nix
    ../common/nixos-configuration.nix
    ../../../modules/nixos/hyprland.nix
    ../../../modules/nixos/tpm-ssh.nix
  ];

  networking.hostName = "thinkbook-plus-hybrid";
  beacoworks.agentHost = {
    deviceSummary = "Portable laptop (ThinkBook Plus Gen5 Hybrid); primary human-attended workstation.";
    humanAttended = true;
    extraDeviceNotes = ''
      ## Hybrid Tab Display Recovery

      After switching the detachable tablet from Android back to PC, i915/Aquamarine can leave `eDP-1` black with a stuck page flip (`Cannot commit when a page-flip is awaiting`). Hyprland `dpms on` may still report `ok` while kernel state stays `disabled` / `Off` / `bl_power=4`.

      - Check real kernel state before trusting `hyprctl`: `cat /sys/class/drm/card*-eDP-1/{status,enabled,dpms}` and `cat /sys/class/backlight/intel_backlight/{brightness,actual_brightness,bl_power}` (healthy: `connected` / `enabled` / `On`, `bl_power=0`, non-zero `actual_brightness`).
      - Auto-recovery runs on USB touchscreen reconnect (`04f3:42ea`) via `hybrid-display-resume.service`.
      - Manual recovery without killing Hyprland or open windows: `sudo hybrid-display-recover` (or `sudo hybrid-display-recover --force` to run the DRM `off`/`detect` + VT bounce directly and restart `waybar`).
      - Full diagnosis notes: `docs/inventory/mobile/thinkbook-plus-hybrid-display-recovery.md` in `infra`.
      - If a Type-C port or keyboard stops responding completely, perform a hardware power reset by holding the power button for over 60 seconds while powered on.
    '';
  };

  home-manager.users.beacon.imports = [
    ../../../modules/home/tpm-ssh.nix
  ];

  home-manager.users.beacon.beacoworks.agent.tools.hybrid-display-recover = {
    category = "ops";
    description = "Recover ThinkBook Plus Hybrid eDP-1 black screen after Android -> PC switch without killing Hyprland.";
    notes = ''
      Run as root: `sudo hybrid-display-recover` (fast DPMS check then automatic DRM `off`/`detect` + VT bounce fallback) or `sudo hybrid-display-recover --force`.
    '';
  };

  nixpkgs.overlays = [ inputs.nix-cachyos-kernel.overlays.pinned ];
  boot.kernelPackages = pkgs.cachyosKernels.linuxPackages-cachyos-latest-lto;

  # The Hybrid Tab can leave the i915 eDP link stuck in PSR2 after returning from Android.
  boot.kernelParams = [ "i915.enable_psr=0" ];
  beacoworks.remoteBuilder.sshKey = lib.mkDefault "/etc/ssh/ssh_host_ed25519_key";

  boot.kernelPatches = [
    {
      name = "thinkbook-plus-g5-hybrid-txnw2781";
      patch = pkgs.writeText "thinkbook-plus-g5-hybrid-txnw2781.patch" ''
        diff --git a/sound/hda/codecs/realtek/alc269.c b/sound/hda/codecs/realtek/alc269.c
        --- a/sound/hda/codecs/realtek/alc269.c
        +++ b/sound/hda/codecs/realtek/alc269.c
        @@ -7484 +7484 @@ static const struct hda_quirk alc269_fixup_tbl[] = {
        -	SND_PCI_QUIRK(0x17aa, 0x38fd, "ThinkBook plus Gen5 Hybrid", ALC287_FIXUP_TAS2781_I2C),
        +	SND_PCI_QUIRK(0x17aa, 0x38fd, "ThinkBook plus Gen5 Hybrid", ALC287_FIXUP_TXNW2781_I2C),
      '';
    }
  ];

  hardware.graphics = {
    enable = true;
    extraPackages = with pkgs; [ intel-media-driver ];
  };
  environment.sessionVariables.LIBVA_DRIVER_NAME = "iHD";

  programs.steam.enable = true;

  services.fprintd.enable = true;
  services.thermald.enable = true;
  services.power-profiles-daemon.enable = true;

  environment.systemPackages = [
    hybridDisplayRecover
    pkgs.moonlight-qt
    (inputs.beacon-nur-packages.packages.${pkgs.stdenv.hostPlatform.system}.bakaxl-bunny.override {
      wrapGAppsHook = pkgs.wrapGAppsHook3;
    })
    pkgs.wvkbd
  ];

  services.logind.settings.Login = {
    HandleLidSwitch = "suspend";
    HandleLidSwitchExternalPower = "lock";
  };

  home-manager.users.beacon.wayland.windowManager.hyprland.settings.monitor = lib.mkBefore [
    {
      output = "eDP-1";
      mode = "2880x1800@60";
      position = "0x0";
      scale = 1.5;
    }
  ];

  services.udev.extraRules = ''
    ACTION=="add", SUBSYSTEM=="usb", ATTR{idVendor}=="04f3", ATTR{idProduct}=="42ea", TAG+="systemd", ENV{SYSTEMD_WANTS}+="hybrid-display-resume.service"
  '';

  systemd.services.hybrid-display-resume = {
    description = "Restore the Hybrid Tab display after switching from Android";
    serviceConfig = {
      Type = "oneshot";
      TimeoutStartSec = "45s";
    };
    script = ''
      sleep 3
      exec ${lib.getExe hybridDisplayRecover}
    '';
  };
}
