{ config, pkgs, lib, userConfig, inputs, ... }:

let
  skwd = inputs.skwd-wall.packages.${pkgs.stdenv.hostPlatform.system};
  syncWallpaper = pkgs.writeShellScript "sync-wallpaper" ''
    set -euo pipefail
    case "''${1:-}" in
      *.png|*.jpg|*.jpeg|*.webp)
        if [ -f "$1" ]; then
          ${pkgs.coreutils}/bin/ln -sfn -- "$1" "$HOME/.current_wallpaper"
        fi
        ;;
    esac
  '';
in
{

  # Import common Wayland components and Niri-specific modules
  imports = [
    ../common/environment.nix
    ../common/swaylock.nix
    ../common/waybar
    ../common/swaync
    ./environment.nix
    ./session-start.nix
    ../../../core/packages/walker.nix
    ../../../desktop-utils/gtk-config.nix
  ];

  # Enable shared Wayland components
  wayland.swaylock = {
    enable = true;
  };
  wayland.waybar.enable = true;
  wayland.swaync.enable = true;

  # Niri compositor
  programs.niri.enable = true;

  systemd.user.services.walker = {
    description = "Walker launcher background service";
    path = [ config.services.elephant.package ];
    partOf = [ "graphical-session.target" ];
    after = [ "graphical-session.target" ];
    wantedBy = [ "graphical-session.target" ];
    serviceConfig = {
      ExecStart = "${lib.getExe config.programs.walker.package} --gapplication-service";
      Restart = "on-failure";
      RestartSec = 1;
      Environment = [ "GSK_RENDERER=cairo" ];
    };
  };

  systemd.user.paths.walker-config = {
    description = "Watch editable Walker configuration";
    wantedBy = [ "graphical-session.target" ];
    partOf = [ "graphical-session.target" ];
    pathConfig = {
      PathChanged = [
        "%h/.config/walker/config.toml"
        "%h/.config/walker/themes/gruvbox/style.css"
        "%h/.config/walker/themes/gruvbox/layout.xml"
        "%h/.config/walker/themes/gruvbox/item_desktopapplications.xml"
      ];
      Unit = "walker-config-reload.service";
    };
  };

  systemd.user.services.walker-config-reload = {
    description = "Reload Walker after configuration edits";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${pkgs.systemd}/bin/systemctl --user try-restart walker.service";
    };
  };

  # Bluetooth
  hardware.bluetooth = {
    enable = true;
    powerOnBoot = true;
  };
  services.blueman.enable = true;

  systemd.services.bluetooth-rfkill-unblock = {
    description = "Unblock Bluetooth before BlueZ starts";
    before = [ "bluetooth.service" ];
    wantedBy = [ "bluetooth.target" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${pkgs.util-linux}/bin/rfkill unblock bluetooth";
    };
  };

  systemd.user.services.skwd-walld = {
    description = "Wallpaper backend";
    partOf = [ "graphical-session.target" ];
    after = [ "graphical-session.target" ];
    wants = [ "wallpaper-sync.service" ];
    path = [ skwd.skwd-paper ];
    serviceConfig = {
      ExecStart = "${skwd.skwd-deck}/bin/skwd-walld";
      Restart = "on-failure";
    };
  };

  systemd.user.services.wallpaper-sync = {
    description = "Synchronize wallpaper for screen locking";
    partOf = [ "skwd-walld.service" ];
    after = [ "skwd-walld.service" ];
    path = [ pkgs.util-linux pkgs.bash ];
    serviceConfig = {
      ExecStart = "${skwd.skwd-deck}/bin/skwd-helm watch --exec '${syncWallpaper} %path%'";
      Restart = "on-failure";
      RestartSec = 1;
    };
  };

  # System packages (Niri-specific and general Wayland tools)
  environment.systemPackages = with pkgs; [
    imv
    wlr-randr
    # flameshot
    gromit-mpx
    screenkey
    swaybg
    brightnessctl
    playerctl
    blueman
    swayosd
    xwayland-satellite
    imagemagick
    (pkgs.callPackage ../../../core/packages/swiv.nix {})
    (pkgs.callPackage ../../../core/packages/niri-sidebar.nix {})
    skwd.skwd-wall-v2
    skwd.skwd-deck
    skwd.skwd-paper
    (pkgs.writeShellScriptBin "wallpaper-start" ''
      set -euo pipefail
      dir="''${XDG_CONFIG_HOME:-$HOME/.config}/skwd-wall-v2"
      ${pkgs.coreutils}/bin/mkdir -p "$dir" "$HOME/Wallpapers"
      if [ ! -e "$dir/config.json" ]; then
        ${pkgs.jq}/bin/jq -n --arg path "$HOME/Wallpapers" '{paths: {wallpaper: $path}}' > "$dir/config.json"
      fi
      ${pkgs.systemd}/bin/systemctl --user start skwd-walld.service
      for attempt in {1..50}; do
        if ${skwd.skwd-deck}/bin/skwd-helm list --json > /dev/null 2>&1; then
          ${pkgs.systemd}/bin/systemctl --user start wallpaper-sync.service
          exit 0
        fi
        ${pkgs.coreutils}/bin/sleep 0.1
      done
      echo "Wallpaper backend did not become ready" >&2
      exit 1
    '')
    (pkgs.writeShellScriptBin "random-wallpaper" ''
      set -euo pipefail
      wallpaper-start
      exec ${skwd.skwd-deck}/bin/skwd-helm random --type static
    '')
    (pkgs.writeShellScriptBin "wallpaper-selector" ''
      set -euo pipefail
      wallpaper-start
      if ${skwd.skwd-deck}/bin/skwd-helm ui toggle > /dev/null 2>&1; then
        exit 0
      fi
      exec ${skwd.skwd-wall-v2}/bin/skwd-wall-v2
    '')
    inputs.livewall.packages.${pkgs.stdenv.hostPlatform.system}.default
    niri
    networkmanagerapplet
    pavucontrol
  ];
}
