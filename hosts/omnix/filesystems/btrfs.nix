# btrfs layout: one pool with subvolumes (flake output `omnix-btrfs`).
# Partitioned by `mkpart.sh <disk> --fs btrfs`.
let
  subvol = name: {
    device = "/dev/nvme0n1p2";
    fsType = "btrfs";
    options = [ "subvol=${name}" "compress=zstd" "noatime" ];
  };
in
{
  imports = [
    ../../../modules/core/common/swap.nix
    (import ./check.nix "btrfs")
  ];

  # Own subvolume: swapfiles cannot live in a snapshotted or compressed one.
  swap.path = "/swap/swapfile";
  swap.size = 16384;
  boot.resumeDevice = "/dev/nvme0n1p2";

  fileSystems = {
    "/boot" = {
      device = "/dev/nvme0n1p1";
      fsType = "vfat";
      options = [ "umask=0077" ];
    };
    "/" = subvol "@";
    "/home" = subvol "@home";
    "/nix" = subvol "@nix";
    "/swap" = subvol "@swap";
  };
}
