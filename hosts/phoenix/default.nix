{ config, pkgs, lib, userConfig, ... }:

{
  imports = [
    ../../profiles/server.nix
    ./hardware.nix
    ./gateway.nix
    ../../modules/services/website/website.nix
    ../../modules/services/website/tailscale-dns.nix
  ];

  networking.hostName = "phoenix";

  # No x86 emulation needed on this server.
  boot.binfmt.emulatedSystems = lib.mkForce [];

  # Docker is not needed; the gateway runs as native systemd services.
  virtualisation.docker.enable = lib.mkForce false;
  virtualisation.docker.enableOnBoot = lib.mkForce false;
  virtualisation.docker.autoPrune.enable = lib.mkForce false;

  users.users.${userConfig.user.name} = {
    extraGroups = lib.mkForce [ "wheel" ];
    # Keep a user manager so switch-to-configuration can reload user units.
    linger = true;
  };

  # Storage and CPU safeguards: require >= 8 GiB free and cap parallel build jobs.
  nix.settings = {
    min-free = 8 * 1024 * 1024 * 1024;
    max-free = 15 * 1024 * 1024 * 1024;
    max-jobs = 2;
    cores = 2;
  };

  # Cap crash dumps on the 45 GiB root filesystem.
  systemd.coredump.settings.Coredump.MaxUse = lib.mkForce "256M";

  # Keep only 3 generations; GC weekly.
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 3d";
  };

  # Keep tmux reproducible without enabling the full dotfile sync service.
  systemd.tmpfiles.rules = [
    "L+ ${config.users.users.${userConfig.user.name}.home}/.tmux.conf - - - - ${../../modules/core/configs/common/tmux.conf}"
  ];

  # Other dotfiles remain manually managed on this host.
  services.nix-repo-sync.enable = lib.mkForce false;
  systemd.timers.nix-repo-sync.wantedBy = lib.mkForce [ ];

  # Prefer in-memory zram swap on 23 GiB RAM and enable BBR + fq pacing for LLM streaming.
  zramSwap = {
    algorithm = "zstd";
    memoryPercent = 25;
  };
  boot.kernelModules = [ "tcp_bbr" ];
  boot.kernel.sysctl = {
    "net.core.default_qdisc" = "fq";
    "net.ipv4.tcp_congestion_control" = "bbr";
    "vm.swappiness" = 10;
  };

  # Extend module defaults: overriding them removes essential login/system tools.
  environment.systemPackages = with pkgs; [ just ];
}
