# Hyprland — Home Manager user configuration
#
# Keybindings, animations, waybar, app launcher, notifications, etc.
# This module is opt-in: import it in nixos-home.nix for desktop hosts.
{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:

let
  unstablePkgs = import inputs.nixpkgs-unstable {
    system = pkgs.stdenv.hostPlatform.system;
  };
  rimeWanxiang = unstablePkgs.callPackage ../../packages/rime-wanxiang { };
  migrateFcitxConfig = pkgs.writeShellScript "migrate-fcitx-config" ''
    set -eu
    config_dir="$1"
    if [ ! -L "$config_dir" ]; then
      exit 0
    fi
    case "$(readlink -f "$config_dir")" in
      /nix/store/*) ;;
      *) echo "Refusing to replace unmanaged Fcitx configuration symlink" >&2; exit 1 ;;
    esac
    staging=$(mktemp -d "$config_dir.migrate.XXXXXX")
    trap 'rm -rf "$staging"' EXIT
    cp -aL "$config_dir/." "$staging/"
    chmod -R u+w "$staging"
    rm "$config_dir"
    mv "$staging" "$config_dir"
  '';
  surfacePro8Display = "desc:LG Display 0x06B1 0x002127A1";
  xiaomi4kDisplay = "desc:Xiaomi Corporation Mi Monitor 5877500072985";
  mkBind = keys: dispatcher: {
    _args = [
      keys
      (lib.generators.mkLuaInline dispatcher)
    ];
  };
  mkBindOpts = keys: dispatcher: opts: {
    _args = [
      keys
      (lib.generators.mkLuaInline dispatcher)
      opts
    ];
  };
in
{
  imports = [ ./desktop-theme.nix ];

  wayland.windowManager.hyprland = {
    enable = true;
    configType = "lua";
    settings = {
      monitor = lib.mkMerge [
        [
          {
            output = surfacePro8Display;
            mode = "preferred";
            position = "auto";
            scale = 1.5;
          }
          {
            output = xiaomi4kDisplay;
            mode = "3840x2160@60";
            position = "auto";
            scale = 1.5;
          }
        ]
        (lib.mkAfter [
          {
            output = "";
            mode = "preferred";
            position = "auto";
            scale = 1;
          }
        ])
      ];

      config = {
        # WeChat uses X11; let Qt render at the display scale instead of stretching its pixels.
        xwayland.force_zero_scaling = true;

        general = {
          gaps_in = 4;
          gaps_out = 8;
          border_size = 2;
          col = {
            active_border = {
              colors = [
                "rgba(88c0d0ff)"
                "rgba(81a1c1ff)"
              ];
              angle = 45;
            };
            inactive_border = "rgba(3b4252aa)";
          };
          layout = "dwindle";
          allow_tearing = true;
        };

        misc = {
          vrr = 2;
        };

        decoration = {
          rounding = 10;
          blur = {
            enabled = true;
            size = 6;
            passes = 2;
            new_optimizations = true;
          };
          shadow = {
            enabled = true;
            range = 12;
            render_power = 3;
            color = "rgba(1a1a1aee)";
          };
        };

        animations = {
          enabled = true;
        };

        input = {
          kb_layout = "us";
          follow_mouse = 1;
          touchpad = {
            natural_scroll = true;
            tap_to_click = true;
            drag_lock = true;
            disable_while_typing = true;
          };
          sensitivity = 0;
        };

        dwindle = {
          preserve_split = true;
        };
      };

      curve = [
        {
          _args = [
            "easeOut"
            {
              type = "bezier";
              points = [
                [ 0.16 1 ]
                [ 0.3 1 ]
              ];
            }
          ];
        }
        {
          _args = [
            "easeInOut"
            {
              type = "bezier";
              points = [
                [ 0.45 0 ]
                [ 0.55 1 ]
              ];
            }
          ];
        }
        {
          _args = [
            "spring"
            {
              type = "bezier";
              points = [
                [ 0.5 1.2 ]
                [ 0.3 1 ]
              ];
            }
          ];
        }
      ];

      animation = [
        {
          leaf = "windows";
          enabled = true;
          speed = 4;
          bezier = "spring";
          style = "slide";
        }
        {
          leaf = "windowsOut";
          enabled = true;
          speed = 4;
          bezier = "easeOut";
          style = "slide";
        }
        {
          leaf = "fade";
          enabled = true;
          speed = 3;
          bezier = "easeOut";
        }
        {
          leaf = "workspaces";
          enabled = true;
          speed = 4;
          bezier = "easeInOut";
          style = "slide";
        }
        {
          leaf = "border";
          enabled = true;
          speed = 5;
          bezier = "easeOut";
        }
      ];

      gesture = [
        {
          fingers = 3;
          direction = "horizontal";
          action = "workspace";
        }
      ];

      bind = [
        (mkBind "SUPER + Q" "hl.dsp.window.close()")
        (mkBind "SUPER + F" "hl.dsp.window.fullscreen()")
        (mkBind "SUPER + Space" ''hl.dsp.window.float({ action = "toggle" })'')
        (mkBind "SUPER + P" "hl.dsp.window.pseudo()")
        (mkBind "SUPER + S" ''hl.dsp.layout("togglesplit")'')

        (mkBind "SUPER + Return" ''hl.dsp.exec_cmd("foot")'')
        (mkBind "SUPER + D" ''hl.dsp.exec_cmd("wofi --show drun")'')
        (mkBind "SUPER + E" ''hl.dsp.exec_cmd("strata")'')

        (mkBind "SUPER + H" ''hl.dsp.focus({ direction = "left" })'')
        (mkBind "SUPER + L" ''hl.dsp.focus({ direction = "right" })'')
        (mkBind "SUPER + K" ''hl.dsp.focus({ direction = "up" })'')
        (mkBind "SUPER + J" ''hl.dsp.focus({ direction = "down" })'')

        (mkBind "SUPER + SHIFT + H" ''hl.dsp.window.move({ direction = "left" })'')
        (mkBind "SUPER + SHIFT + L" ''hl.dsp.window.move({ direction = "right" })'')
        (mkBind "SUPER + SHIFT + K" ''hl.dsp.window.move({ direction = "up" })'')
        (mkBind "SUPER + SHIFT + J" ''hl.dsp.window.move({ direction = "down" })'')
      ]
      ++ map (n: mkBind "SUPER + ${toString n}" "hl.dsp.focus({ workspace = ${toString n} })") (
        lib.range 1 9
      )
      ++ map (n: mkBind "SUPER + SHIFT + ${toString n}" "hl.dsp.window.move({ workspace = ${toString n} })") (
        lib.range 1 9
      )
      ++ [
        (mkBind "Print" ''hl.dsp.exec_cmd("grimblast --freeze save area - | swappy -f -")'')
        (mkBind "SUPER + SHIFT + S" ''hl.dsp.exec_cmd("grimblast --freeze save area - | swappy -f -")'')
        (mkBind "SHIFT + Print" ''hl.dsp.exec_cmd("grimblast copy screen")'')
        (mkBind "SUPER + Print" ''hl.dsp.exec_cmd("grimblast copy active")'')
        (mkBind "SUPER + SHIFT + A" ''hl.dsp.exec_cmd("grimblast --freeze copy area")'')

        (mkBind "SUPER + SHIFT + Escape" ''hl.dsp.exec_cmd("hyprlock")'')

        (mkBind "SUPER + SHIFT + E" "hl.dsp.exit()")

        (mkBind "SUPER + CONTROL + Down" ''hl.dsp.exec_cmd("brightnessctl -c backlight set 5%-")'')
        (mkBind "SUPER + CONTROL + Up" ''hl.dsp.exec_cmd("brightnessctl -c backlight set 5%+")'')

        (mkBindOpts "SUPER + mouse:272" "hl.dsp.window.drag()" { mouse = true; })
        (mkBindOpts "SUPER + mouse:273" "hl.dsp.window.resize()" { mouse = true; })

        (mkBindOpts "XF86AudioRaiseVolume" ''hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%+")'' {
          locked = true;
          repeating = true;
        })
        (mkBindOpts "XF86AudioLowerVolume" ''hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-")'' {
          locked = true;
          repeating = true;
        })
        # Use evdev keycodes for brightness to avoid keysym variations across devices.
        (mkBindOpts "code:233" ''hl.dsp.exec_cmd("brightnessctl -c backlight set 5%+")'' {
          locked = true;
          repeating = true;
        })
        (mkBindOpts "code:232" ''hl.dsp.exec_cmd("brightnessctl -c backlight set 5%-")'' {
          locked = true;
          repeating = true;
        })
        (mkBindOpts "XF86AudioMute" ''hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle")'' {
          locked = true;
        })
        (mkBindOpts "XF86AudioPlay" ''hl.dsp.exec_cmd("playerctl play-pause")'' {
          locked = true;
        })
        (mkBindOpts "XF86AudioNext" ''hl.dsp.exec_cmd("playerctl next")'' {
          locked = true;
        })
        (mkBindOpts "XF86AudioPrev" ''hl.dsp.exec_cmd("playerctl previous")'' {
          locked = true;
        })
      ];

      window_rule = [
        {
          name = "float-pavucontrol";
          match.class = "^(pavucontrol)$";
          float = true;
        }
        {
          name = "float-blueman-manager";
          match.class = "^(blueman-manager)$";
          float = true;
        }
        {
          name = "float-nm-connection-editor";
          match.class = "^(nm-connection-editor)$";
          float = true;
        }
        {
          name = "float-picture-in-picture";
          match.title = "^(Picture-in-Picture)$";
          float = true;
        }
        {
          name = "float-polkit-kde-agent";
          match.class = "^(org.kde.polkit-kde-authentication-agent-1)$";
          float = true;
        }
        {
          name = "immediate-steam-apps";
          match.class = "^(steam_app_).*$";
          immediate = true;
        }
        {
          name = "immediate-gamescope";
          match.class = "^(gamescope)$";
          immediate = true;
        }
      ];

      on = [
        {
          _args = [
            "hyprland.start"
            (lib.generators.mkLuaInline ''
              function()
                hl.exec_cmd("mako")
                hl.exec_cmd("hyprpaper")
                hl.exec_cmd("fcitx5 -d")
              end'')
          ];
        }
      ];
    };
  };

  # ── Waybar (status bar) ─────────────────────────────────────
  programs.waybar = {
    enable = true;
    systemd = {
      enable = true;
      targets = [ "hyprland-session.target" ];
    };
    settings = {
      mainBar = {
        layer = "top";
        position = "top";
        height = 32;
        modules-left = [
          "hyprland/workspaces"
          "hyprland/window"
        ];
        modules-center = [ "clock" ];
        modules-right = [
          "custom/yubikey"
          "custom/hostname"
          "pulseaudio"
          "network"
          "battery"
          "tray"
        ];

        clock = {
          format = "{:%H:%M}";
          tooltip-format = "{:%Y-%m-%d %A}";
        };
        battery = {
          format = "BAT {capacity}%";
          states = {
            warning = 20;
            critical = 10;
          };
        };
        network = {
          format-wifi = "WiFi {signalStrength}%";
          format-ethernet = "LAN {ifname}";
          format-disconnected = "NET down";
          tooltip-format = "{essid} ({signalStrength}%)";
        };
        pulseaudio = {
          format = "VOL {volume}%";
          format-muted = "VOL muted";
          tooltip-format = "{desc} ({volume}%)";
          on-click = "${pkgs.pavucontrol}/bin/pavucontrol";
        };
        "custom/yubikey" = {
          exec = "${pkgs.python3}/bin/python3 -u ${./yubikey-waybar.py} ${pkgs.pipewire}/bin/pw-play";
          return-type = "json";
          restart-interval = 2;
        };
        "custom/hostname" = {
          exec = "${pkgs.coreutils}/bin/uname -n";
          interval = "once";
          tooltip = false;
        };
        tray = {
          spacing = 8;
        };
      };
    };
    style = ''
      * {
        font-family: "JetBrainsMono Nerd Font", sans-serif;
        font-size: 13px;
      }
      window#waybar {
        background-color: rgba(43, 48, 59, 0.85);
        color: #d8dee9;
        border-bottom: 2px solid rgba(136, 192, 208, 0.5);
      }
      #workspaces button {
        padding: 0 6px;
        color: #d8dee9;
        border-bottom: 2px solid transparent;
      }
      #workspaces button.active {
        color: #88c0d0;
        border-bottom: 2px solid #88c0d0;
      }
      #clock, #battery, #network, #pulseaudio, #custom-hostname, #tray {
        padding: 0 10px;
      }
      #custom-hostname { color: #88c0d0; }
      #battery.warning { color: #ebcb8b; }
      #battery.critical { color: #bf616a; }
      #custom-yubikey { padding: 0 10px; }
      #custom-yubikey.idle { color: #616e88; }
      #custom-yubikey.waiting { color: #2e3440; background-color: #ebcb8b; }
    '';
  };

  # ── Notification daemon ─────────────────────────────────────
  services.mako = {
    enable = true;
    settings = {
      default-timeout = 5000;
      border-radius = 8;
      background-color = "#2e3440";
      text-color = "#d8dee9";
      border-color = "#88c0d0";
    };
  };

  # ── App launcher ────────────────────────────────────────────
  programs.wofi = {
    enable = true;
    settings = {
      show = "drun";
      allow_images = true;
      insensitive = true;
    };
    style = ''
      window {
        background-color: rgba(46, 52, 64, 0.95);
        border-radius: 10px;
        border: 2px solid #88c0d0;
      }
      #input {
        background-color: #3b4252;
        color: #d8dee9;
        border-radius: 8px;
        padding: 8px;
        margin: 8px;
      }
      #entry:selected {
        background-color: #88c0d0;
        color: #2e3440;
        border-radius: 6px;
      }
    '';
  };

  # ── Terminal emulator ───────────────────────────────────────
  programs.foot = {
    enable = true;
    settings = {
      main = {
        font = "JetBrainsMono Nerd Font:size=11";
      };
      "colors-dark" = {
        # Nord theme
        background = "2e3440";
        foreground = "d8dee9";
        regular0 = "3b4252";
        regular1 = "bf616a";
        regular2 = "a3be8c";
        regular3 = "ebcb8b";
        regular4 = "81a1c1";
        regular5 = "b48ead";
        regular6 = "88c0d0";
        regular7 = "e5e9f0";
        bright0 = "4c566a";
        bright1 = "bf616a";
        bright2 = "a3be8c";
        bright3 = "ebcb8b";
        bright4 = "81a1c1";
        bright5 = "b48ead";
        bright6 = "8fbcbb";
        bright7 = "eceff4";
      };
    };
  };

  # ── Desktop utilities ───────────────────────────────────────
  home.packages = with pkgs; [
    # Screen lock
    hyprlock

    # Wallpaper
    hyprpaper
  ];

  # ── Input Method ────────────────────────────────────────────
  i18n.inputMethod = {
    enable = true;
    type = "fcitx5";
    # Keep fcitx5-gtk aligned with stable pkgs' GLib/GTK3 so gtk3-immodule.cache
    # (and stable GTK apps) do not fail with a GLib micro-version mismatch.
    fcitx5.fcitx5-with-addons = unstablePkgs.qt6Packages.fcitx5-with-addons.override {
      fcitx5-gtk = pkgs.fcitx5-gtk;
    };
    fcitx5.waylandFrontend = true;
    fcitx5.addons = [
      unstablePkgs.qt6Packages.fcitx5-chinese-addons
      pkgs.fcitx5-gtk
      (unstablePkgs.fcitx5-rime.override { rimeDataPkgs = [ rimeWanxiang ]; })
    ];
    fcitx5.settings = {
      globalOptions = {
        Behavior = {
          ShareInputState = "All";
        };
      };
      inputMethod = {
        "Groups/0" = {
          Name = "Default";
          "Default Layout" = "us";
          DefaultIM = "keyboard-us";
        };
        "Groups/0/Items/0" = {
          Name = "keyboard-us";
          Layout = "";
        };
        "Groups/0/Items/1" = {
          Name = "pinyin";
          Layout = "";
        };
        "Groups/0/Items/2" = {
          Name = "rime";
          Layout = "";
        };
        GroupOrder = {
          "0" = "Default";
        };
      };
    };
  };

  xdg.configFile.fcitx5 = {
    recursive = true;
    force = true;
  };

  home.activation.fcitxWritableConfig =
    lib.hm.dag.entryBetween [ "linkGeneration" ] [ "writeBoundary" ]
      ''
        run ${migrateFcitxConfig} ${lib.escapeShellArg "${config.xdg.configHome}/fcitx5"}
      '';

}
