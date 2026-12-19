# Server profile - Common configuration for server systems
# This profile contains settings shared across all server NixOS systems

{ config, pkgs, lib, userConfig, flakeRoot, ... }:

{
  nixSystems.role = "server";

  # Import base profile
  imports = [ ./base.nix ../modules/core/vars/server.nix ];

  # Boot configuration for servers
  boot.tmp.cleanOnBoot = true;

  # Optimizations for headless server
  documentation = {
    enable = false;
    man.enable = false;
    nixos.enable = false;
  };
  programs.command-not-found.enable = false;

  # Enable nix-ld to execute unpatched dynamic binaries (e.g. agy CLI)
  programs.nix-ld = {
    enable = true;
    libraries = with pkgs; [
      stdenv.cc.cc
      zlib
    ];
  };

  # Optimize RAM with ZRAM
  zramSwap.enable = true;

  # Disable unnecessary hardware support
  services.printing.enable = false;
  services.pulseaudio.enable = false;

  # System packages
  environment.systemPackages = with pkgs; [
    bubblewrap
    kitty.terminfo
    nodejs
  ];

  # Networking configuration for servers
  networking = {
    firewall = {
      enable = lib.mkDefault true;
      # Allow Tailscale traffic and trusted interface
      trustedInterfaces = [ "tailscale0" ];
      checkReversePath = lib.mkForce "loose";
    };
    nameservers = lib.mkDefault [ "8.8.4.4" "8.8.8.8" "1.1.1.1" "9.9.9.9" ];
  };
  
  # Tailscale VPN
  services.tailscale = {
    enable = true;
    extraUpFlags = [ "--accept-dns" ];
  };

  # Server services
  services = {
    # SSH configuration
    openssh = {
      enable = true;
      settings = {
        PasswordAuthentication = false;
        KbdInteractiveAuthentication = false;
        PermitRootLogin = "prohibit-password";
      };
    };

    # Brute force protection
    fail2ban = {
      enable = true;
      maxretry = 3;
      ignoreIP = [
        "100.64.0.0/10" # Whitelist private Tailscale network
        "127.0.0.1/8"
        "::1"
      ];
    };

    # Journal configuration to limit disk usage
    journald.extraConfig = "SystemMaxUse=100M";
  };

  # Server substituters - prioritize official, stable binary caches
  nix.settings = {
    substituters = lib.mkForce [
      "https://cache.nixos.org"
      "https://nix-community.cachix.org"
      "https://creator54.cachix.org"
    ];
    trusted-public-keys = lib.mkForce [
      "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
      "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
      "creator54.cachix.org-1:eDEBQDStJZAq8wWkBByuY3AFeVS1XvLxqAHmpik7QvY="
    ];
  };

  # Nix garbage collection for servers
  # Enabled by default to keep disk usage low
  nix.gc = {
    automatic = lib.mkDefault true;
    dates = lib.mkDefault "daily";
    options = lib.mkDefault "--delete-older-than 7d";
  };

  # User configuration for servers
  users.users = {
    # Root user configuration
    root = {
      shell = pkgs.fish;
      hashedPassword = userConfig.user.hashedPassword;
      openssh.authorizedKeys.keys = userConfig.user.sshKeys;
    };

    # Regular user configuration
    "${userConfig.user.name}" = {
      shell = pkgs.fish;
      group = "users";
      extraGroups = [ "wheel" ];
      isNormalUser = true;
      hashedPassword = userConfig.user.hashedPassword;
      openssh.authorizedKeys.keys = userConfig.user.sshKeys;
    };
  };

  # Tmux configuration for servers
  programs.tmux = {
    enable = true;
    extraConfig = ''
      # Server tmux configuration
      set -g mouse on
      set -g status-bg colour235
    '';
  };

  # Configuration sync service (common + server syncs)
  services.nix-repo-sync = let
    syncConfig = import ../sync-config.nix {
      inherit (userConfig) user paths;
      inherit pkgs flakeRoot;
    };
  in {
    enable = lib.mkDefault true;
    user = userConfig.user.name;
    syncItems = lib.mkDefault ((syncConfig.common or [ ])
      ++ (syncConfig.server or [ ])
      ++ (syncConfig.${config.networking.hostName} or [ ]));
  };
}
