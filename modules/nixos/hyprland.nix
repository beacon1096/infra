# Opt-in Hyprland system configuration (user config lives in modules/home/hyprland.nix).
{ config, pkgs, lib, ... }:

{
  programs.hyprland.enable = true;
  programs.yubikey-touch-detector.enable = true;

  services.greetd = {
    enable = true;
    settings.default_session = {
      command = lib.mkIf
        (!config.programs.regreet.enable
          && !(config.beacoworks.nwg-hello.enable or false)
          && !(config.beacoworks.quickshell-greeter.enable or false))
        "${pkgs.tuigreet}/bin/tuigreet --time --remember --cmd Hyprland";
      user = "greeter";
    };
  };

  xdg.portal = {
    enable = true;
    extraPortals = [ pkgs.xdg-desktop-portal-hyprland ];
  };

  services.tumbler.enable = true;
  services.gnome.gnome-keyring.enable = true;
}
