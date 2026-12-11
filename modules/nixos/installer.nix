# NixOS Installer ISO — system-level configuration (`nix build .#installer-iso`).
{ lib
, pkgs
, modulesPath
, ...
}:

{
  imports = [
    "${modulesPath}/installer/cd-dvd/installation-cd-minimal.nix"
    # Public installer dependencies only; avoid modules/common which wires host secrets.
    ../../modules/common/nix.nix
    ../../modules/common/packages.nix
    ../../modules/common/nix-mirror-cn.nix
  ];

  isoImage.squashfsCompression = "zstd -Xcompression-level 6";

  # Coffee Lake-H IMC (8086:3e20) ECC reporting: mainline ie31200_edac lacks this ID.
  boot.kernelPatches = [
    {
      name = "ie31200-cflh-3e20";
      patch = ./patches/ie31200-cflh-ecc.patch;
      structuredExtraConfig = with lib.kernel; {
        EDAC = yes;
        EDAC_IE31200 = yes;
      };
    }
  ];

  environment.systemPackages = with pkgs; [
    pciutils
    dmidecode
    edac-utils
  ];

  networking.hostName = "nixos-installer";
  networking.networkmanager.enable = true;
  networking.wireless.enable = lib.mkForce false;

  users.users.nixos = {
    isNormalUser = true;
    extraGroups = [
      "wheel"
      "networkmanager"
    ];
  };
  security.sudo.wheelNeedsPassword = false;

  users.users.root = {
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGzeQXE4+OHN5k3aVjsJ4rfW4Luy5W+ckm0gh2bbkpmM cardno:20_499_295"
      "ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBFGl/aWJSeQ2utkndM7mOOmp9FHdvj4ViG1RQGiHLhB36HWXBvQuxYzdlYTniwVTZLf6qutvOpLh/kVTwaHWuj0= beacon@msi-claw"
    ];
  };

  services.openssh = {
    enable = true;
    settings = {
      PermitRootLogin = "prohibit-password";
      PasswordAuthentication = false;
    };
  };

  systemd.services.nix-daemon.environment = {
    GOPROXY = "https://goproxy.cn,direct";
  };

  services.getty.autologinUser = lib.mkForce "nixos";
  system.stateVersion = "25.05";
}
