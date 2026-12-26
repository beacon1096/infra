# beacon-mac-mini-m4 — minimal maintenance fallback only.
# sing-box (TUN) + tailscale-userspace are added by the private flake.
# No forgejo-runner, comin, oMLX, home-manager, or CI/build role.
{ pkgs, ... }:

{
  imports = [
    ../../../modules/darwin/openssh.nix
  ];

  system.stateVersion = 6;

  nixpkgs.hostPlatform = "aarch64-darwin";
  nix.settings.trusted-users = [ "@admin" ];

  programs.zsh.enable = true;
  environment.systemPackages = with pkgs; [
    curl
    git
    jq
    ripgrep
    tmux
    vim
  ];

  networking.hostName = "beacon-mac-mini-m4";
  # GitOps + 运维 runtime root SSH access (BEACO-2).
  # macOS has no NixOS-style users.users.root.openssh option, so the key is
  # written by an activation script. The file is rewritten on each activation,
  # so rotation/removal stay declarative. Root key login must be verified on
  # the Mac (the root account may also need `dsenableroot`).
  services.openssh.extraConfig = ''
    PermitRootLogin prohibit-password
  '';

  system.activationScripts.extraActivation.text = ''
    install -d -m 700 /var/root/.ssh
    printf '%s\n' \
      'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGzeQXE4+OHN5k3aVjsJ4rfW4Luy5W+ckm0gh2bbkpmM cardno:20_499_295' \
      'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBwxZlOGdS5wy5dWPvAaI7d0dXt9+aGz+p8XTzZG+y6Q multica-gitops-push' \
      > /var/root/.ssh/authorized_keys
    chmod 600 /var/root/.ssh/authorized_keys
  '';
  networking.computerName = "beacon-mac-mini-m4";
  networking.localHostName = "beacon-mac-mini-m4";
  system.activationScripts.postActivation.text = ''
    /usr/bin/sed -i "" \
      -e '/forgejo\.beaco\.works/d' \
      -e '/nix\.beaco\.works/d' \
      /etc/hosts
    printf '%s\n' \
      '100.126.205.111 forgejo.beaco.works nix.beaco.works' \
      'fd7a:115c:a1e0::5832:cd70 forgejo.beaco.works nix.beaco.works' \
      >> /etc/hosts
    /usr/bin/dscacheutil -flushcache
  '';

  sops.age.sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" ];
}
