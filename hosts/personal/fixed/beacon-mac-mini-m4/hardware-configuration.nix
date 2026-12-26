# Hardware filesystem layout provisioned by the Aurora Silicon installer on Mac mini (M4, Mac16,10).
{ lib, ... }:

{
  nixpkgs.hostPlatform = lib.mkDefault "aarch64-linux";

  fileSystems."/" = {
    device = "/dev/disk/by-uuid/8e3c084b-44d8-5293-a753-ae3288c9274b";
    fsType = "btrfs";
    options = [
      "subvol=root"
      "compress=zstd:1"
    ];
  };

  fileSystems."/home" = {
    device = "/dev/disk/by-uuid/8e3c084b-44d8-5293-a753-ae3288c9274b";
    fsType = "btrfs";
    options = [
      "subvol=home"
      "compress=zstd:1"
    ];
  };

  fileSystems."/boot" = {
    device = "/dev/disk/by-uuid/41dc57cf-2d07-50f9-ba96-7c95cde85ada";
    fsType = "ext4";
  };

  fileSystems."/boot/efi" = {
    device = "/dev/disk/by-uuid/1FE0-7AA4";
    fsType = "vfat";
  };

  boot.loader.efi.efiSysMountPoint = "/boot/efi";
}
