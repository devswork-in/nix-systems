# Base profile - Common configuration for all systems
# This profile contains settings shared across all NixOS systems

{ config, pkgs, lib, userConfig, inputs, ... }:

{
  # Nix settings common to all systems
  imports = [
    ../modules/services/docker
    ../modules/core/vars/default.nix
  ];

  nix = {
    settings = {
      # Enable flakes and nix-command
      experimental-features = [ "nix-command" "flakes" ];

      # Common binary caches
      substituters = [
        "file:///home/${userConfig.user.name}/.nix-cache"
        "https://cache.nixos.org"
        "https://nixpkgs.cachix.org"
        "https://nix-community.cachix.org"
        "https://cache.iog.io"
        "https://numtide.cachix.org"
        "https://creator54.cachix.org"
      ];

      # Trusted public keys for binary caches
      trusted-public-keys = [
        "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
        "nixpkgs.cachix.org-1:q91R6hxbwFvDqTSDKwDAV4T5PxqXGxswD8vhONFMeOE="
        "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
        "hydra.iohk.io:f/Ea+s+dFdN+3Y/G+FDgSq+a5NEWhJGzdjvKNGv0/EQ="
        "numtide.cachix.org-1:2ps1kLBUWjxIneOy1Ik6cQjb41X0iXVXeHigGmycPPE="
        "creator54.cachix.org-1:eDEBQDStJZAq8wWkBByuY3AFeVS1XvLxqAHmpik7QvY="
      ];

      # Automatically optimize store by hard-linking identical files
      auto-optimise-store = true;

      # Don't keep derivations after builds — saves store space and speeds path resolution
      keep-derivations = false;

      # Don't keep build outputs — reduces store bloat over time
      keep-outputs = false;

      # Optimize store by checking for duplicates more aggressively
      min-free = lib.mkDefault (1 * 1024 * 1024 * 1024); # 1GB — triggers GC when below
      max-free = lib.mkDefault (50 * 1024 * 1024 * 1024); # 50GB — stops GC when above

      # Trusted users for nix operations
      trusted-users = [ "root" userConfig.user.name ];

      # Increase download buffer to avoid "buffer is full" warnings
      download-buffer-size = 524288000;
    };
  };

  nixpkgs.overlays = [ inputs.nix-cachyos-kernel.overlays.pinned ];

  # nixpkgs.config.allowUnfree is set in lib/mkSystemConfig.nix

  # Enable fish shell globally
  programs.fish.enable = true;
  # Translate NixOS shell init to fish at build time; otherwise every
  # interactive shell spawns bash twice (~100 ms).
  programs.fish.useBabelfish = true;

  # Pi: keep the provider prompt cache for the long retention tier.
  environment.variables.PI_CACHE_RETENTION = "long";

  # A mkForce on environment.systemPackages once dropped fish and locked
  # Phoenix out: sshd and getty reject users whose login shell is missing.
  assertions = lib.mapAttrsToList (name: user: {
    assertion = !(lib.isDerivation user.shell)
      || lib.elem user.shell config.environment.systemPackages;
    message = "Login shell of user '${name}' (${user.shell.name}) is not in environment.systemPackages; logins and SSH would fail.";
  }) (lib.filterAttrs (_: u: u.isNormalUser || u.name == "root") config.users.users)
  ++ [{
    assertion = lib.all (p: lib.elem p config.environment.systemPackages)
      [ pkgs.coreutils-full pkgs.systemd pkgs.dbus ];
    message = "environment.systemPackages must retain coreutils, systemd and dbus; full package-list overrides break login and activation.";
  }];

  # Base packages for all systems
  environment.systemPackages = with pkgs; [
    git
    cachix
    vim
    fishPlugins.foreign-env
    openssh
    android-tools
  ];

  # Keep vim available as a fallback; shared variables select Neovim.
  programs.vim.enable = true;

  # Default timezone (can be overridden per-system)
  time.timeZone = lib.mkDefault "Asia/Kolkata";

  # Default locale (can be overridden per-system)
  i18n.defaultLocale = lib.mkDefault "en_US.UTF-8";

  # Journald optimization - rate limiting to reduce I/O overhead
  # Prevents log flooding from consuming disk I/O bandwidth
  services.journald = {
    rateLimitBurst = lib.mkDefault 500; # Messages per interval (default 200)
    rateLimitInterval = lib.mkDefault "30s"; # Rate limit window (default 30s)
    extraConfig = lib.mkDefault ''
      Storage=persistent
      Compress=yes
      SystemMaxUse=500M
      MaxRetentionSec=1month
      ForwardToConsole=no
    '';
  };

  # Built-in automatic cleanup for coredumps
  systemd.coredump.settings.Coredump = {
    Storage = "external";
    MaxUse = "1G";
    KeepFree = "10G";
  };

  # Ensure journal directory has correct permissions
  systemd.tmpfiles.rules = [
    "z /var/log/journal 2755 root systemd-journal - -"
  ];

  # Keep this at the release first used by these machines. It is not a package version.
  system.stateVersion = "23.11";

  # Ensure nix-repo-sync has access to git and ssh
  # Run it on a timer to avoid blocking boot
  systemd.services.nix-repo-sync = {
    path = with pkgs; [ git openssh ];
    wantedBy = lib.mkForce [ ]; # Don't start at boot
  };

  systemd.timers.nix-repo-sync = {
    wantedBy = [ "timers.target" ];
    timerConfig = lib.mkForce {
      OnCalendar = "weekly";
      Persistent = true;
      RandomizedDelaySec = "1h";
      Unit = "nix-repo-sync.service";
    };
  };

  # VM boots must not synchronize mutable user or server data.
  virtualisation.vmVariant = {
    services.nix-repo-sync.enable = lib.mkForce false;
    systemd.timers.nix-repo-sync.wantedBy = lib.mkForce [ ];
  };
}
