# Default omnix layout: ext4 root and home (flake output `omnix`).
{
  imports = [
    ../../../modules/core/common/swap.nix
    (import ./check.nix "ext4")
  ];

  swap.size = 16384;
  boot.resumeDevice = "/dev/nvme0n1p3";

  fileSystems = {
    "/boot" = {
      device = "/dev/nvme0n1p1";
      fsType = "vfat";
      options = [ "umask=0077" ];
    };

    "/" = {
      device = "/dev/nvme0n1p2";
      fsType = "ext4";
      options = [ "noatime" ];
    };

    "/home" = {
      device = "/dev/nvme0n1p3";
      fsType = "ext4";
    };
  };
}
