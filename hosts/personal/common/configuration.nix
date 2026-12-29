# Personal — shared system configuration for all Beacon's Macs
{ pkgs, config, lib, ... }:

{
  imports = [
    ../../../modules/common
    ../../../modules/common/nix-mirror-cn.nix
    ../../../modules/darwin
    ../../../modules/darwin/agent-host-docs.nix
  ];

  # Extra packages (base packages are in modules/common/packages.nix)
  # vscode and python3 are now in shared modules (modules/home/tools.nix and modules/common/packages.nix)
  environment.systemPackages = [ ];

  # Homebrew GUI apps
  homebrew.casks = [
    "parsec"
    "orbstack"
    "warp"
  ];

  # Touch ID & Apple Watch for sudo
  security.pam.services.sudo_local.touchIdAuth = true;
  security.pam.services.sudo_local.watchIdAuth = true;

  # Primary user
  system.primaryUser = "beacon";

  users.users.beacon = {
    name = "beacon";
    home = "/Users/beacon";
  };

  sops.secrets."personal/git/email" = {
    sopsFile = ../../../secrets/personal/git.yaml;
  };

  # Shared beacon1096 PAT for `tea` (see modules/home/forgejo.nix). Declared
  # only when the encrypted file is present so the tree evaluates before the
  # secret is added; the operator creates secrets/personal/forgejo.yaml.
  sops.secrets."personal/forgejo/token" =
    lib.mkIf (builtins.pathExists ../../../secrets/personal/forgejo.yaml) {
      sopsFile = ../../../secrets/personal/forgejo.yaml;
      owner = "beacon";
      mode = "0400";
    };

  sops.templates."git-personal.inc" = {
    owner = "beacon";
    mode = "0400";
    content = ''
      [user]
          email = ${config.sops.placeholder."personal/git/email"}
    '';
  };

  environment.etc."git-personal.inc".source = config.sops.templates."git-personal.inc".path;
}
