#!/usr/bin/env bash
#-------------------------------------------------------------------------------
# setup.sh
#
# This script performs the following tasks:
# 1. Dependency checks for required commands.
# 2. Clone nix-systems into /tmp and run partitioning from there.
# 3. Clone nix-systems into /mnt/etc/nixos after mounts are ready.
# 4. Fix permissions.
# 5. Running nixos-install against the specified flake.
#
# Usage: ./setup.sh <device> <flake> [--fs ext4|btrfs]
# btrfs is available for omnix only and installs the omnix-btrfs output.
#-------------------------------------------------------------------------------

set -o errexit
set -o nounset
set -o pipefail

#---------------------------------------
# Logging Functions
#---------------------------------------
log() {
  echo "[INFO]  $(date +'%F %T')  $*"
}

warn() {
  echo "[WARN]  $(date +'%F %T')  $*" >&2
}

err() {
  echo "[ERROR] $(date +'%F %T')  $*" >&2
  exit 1
}

#---------------------------------------
# Usage / Help
#---------------------------------------
usage() {
  echo "Usage: $0 <device> <flake> [--fs ext4|btrfs]"
  exit 1
}

#---------------------------------------
# Check script arguments
#---------------------------------------
FS=ext4
ARGS=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --fs) [[ $# -ge 2 ]] || usage; FS="$2"; shift 2 ;;
    *) ARGS+=("$1"); shift ;;
  esac
done

[[ ${#ARGS[@]} -eq 2 ]] || usage
[[ $FS == ext4 || $FS == btrfs ]] || usage

DEVICE="${ARGS[0]}"
FLAKE="${ARGS[1]}"

# Settle the flake output before anything destructive.
if [[ $FS == btrfs ]]; then
  case "$FLAKE" in
    omnix | omnix-btrfs) FLAKE=omnix-btrfs ;;
    *) err "No btrfs variant for '$FLAKE'" ;;
  esac
elif [[ $FLAKE == *-btrfs ]]; then
  err "'$FLAKE' needs --fs btrfs"
fi

#---------------------------------------
# Dependency Checks
#---------------------------------------
check_dependency() {
  local dep="$1"
  command -v "$dep" >/dev/null 2>&1 || err "Missing required command: '$dep' is not installed or not in PATH."
}

log "Performing dependency checks..."

DEPENDENCIES=("sudo" "git" "bash" "nixos-install")
for dep in "${DEPENDENCIES[@]}"; do
  check_dependency "$dep"
done

log "All dependencies are present."

#---------------------------------------
# Clone repo into /tmp for partitioning
#---------------------------------------
TMP_DIR="/tmp/nix-systems"

log "Cloning nix-systems repository into $TMP_DIR for partitioning..."

sudo rm -rf "$TMP_DIR"
if ! sudo git clone https://github.com/devswork-in/nix-systems "$TMP_DIR"; then
  err "Cloning of nix-systems into /tmp failed!"
fi

log "Repository cloned into /tmp successfully."

#---------------------------------------
# Run mkpart.sh from /tmp
#---------------------------------------
log "Running mkpart.sh on device: $DEVICE"

if ! sudo bash "$TMP_DIR/mkpart.sh" "$DEVICE" --fs "$FS" </dev/tty; then
  err "mkpart.sh failed."
fi

log "Partitioning with mkpart.sh completed."

#---------------------------------------
# Clone repo into /mnt/etc/nixos
#---------------------------------------
sudo mkdir -p "/mnt/etc"
TARGET_DIR="/mnt/etc/nixos"

log "Copy nixos config to $TARGET_DIR..."

sudo rm -rf "$TARGET_DIR"
if ! sudo cp -r $TMP_DIR "$TARGET_DIR"; then
  err "Copying to /mnt/etc/nixos failed!"
fi

log "Repository copied to /mnt/etc/nixos successfully."

#---------------------------------------
# Run nixos-install
#---------------------------------------
log "Running nixos-install with flake: $FLAKE"

export NIX_CONFIG_DIR="/etc/nixos"

if ! sudo -E nixos-install --flake "$TARGET_DIR"#"$FLAKE" --impure; then
  err "nixos-install failed!"
fi

#---------------------------------------
# Fix permissions so user can edit later
#---------------------------------------
log "Fixing permissions for the repo..."
sudo chown -R 1000:100 "$TARGET_DIR"

log "nixos-install completed successfully."

if ! sudo chown -R 1000:100 /mnt/home/*/.*; then
  err "Failed to fix permissions for dotfiles."
fi

log "Permissions fixed for dotfiles."
log "Setup completed successfully!"

exit 0

