# Refuse to activate a layout that does not match the disk: it would not boot.
fsType:
{ pkgs, ... }: {
  system.preSwitchChecks.filesystemLayout = ''
    actual=$(${pkgs.util-linux}/bin/findmnt -no FSTYPE / || true)
    if [ -n "$actual" ] && [ "$actual" != ${fsType} ]; then
      echo "This configuration expects ${fsType} on /, but / is $actual." >&2
      echo "Use the matching flake output (omnix for ext4, omnix-btrfs for btrfs)." >&2
      exit 1
    fi
  '';
}
