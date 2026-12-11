# nuc11 — disk layout
#
# UEFI boot (GPT)
# /dev/nvme0n1  2.0 TB KIOXIA EXCERIA PRO NVMe (compute element M.2)
#
#   4G    ESP    EF00   /boot (FAT32)
#   ~2T   root   btrfs  subvolumes: @, @home, @nix
#
# No swap and no zram: system RAM is the expert arena for the planned
# MoE inference workload, so it must stay available to userspace.
{
  disko.devices.disk.main = {
    type = "disk";
    device = "/dev/nvme0n1";
    content = {
      type = "gpt";
      partitions = {
        ESP = {
          priority = 1;
          name = "ESP";
          start = "1M";
          end = "4G";
          type = "EF00";
          content = {
            type = "filesystem";
            format = "vfat";
            mountpoint = "/boot";
            mountOptions = [ "fmask=0077" "dmask=0077" ];
          };
        };
        root = {
          size = "100%";
          content = {
            type = "btrfs";
            extraArgs = [ "-f" ];
            subvolumes = {
              "@" = {
                mountpoint = "/";
                mountOptions = [ "compress=zstd" ];
              };
              "@home" = {
                mountpoint = "/home";
                mountOptions = [ "compress=zstd" ];
              };
              "@nix" = {
                mountpoint = "/nix";
                mountOptions = [ "compress=zstd" "noatime" ];
              };
            };
          };
        };
      };
    };
  };
}
