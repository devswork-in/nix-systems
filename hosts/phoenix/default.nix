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

  # SSH logins land in tmux and close on detach. `and`: if tmux fails, keep the shell.
  programs.fish.interactiveShellInit = ''
    if set -q SSH_TTY; and not set -q TMUX
        tmux new-session -A -s main; and exec true
    end
  '';

  # One key per agent: jump to its window, or start it. F-keys pass through tuios, which owns Ctrl-b and Alt-1..9.
  programs.tmux.extraConfig = ''
    bind -n F1 new-window -S -c '#{pane_current_path}' -n claude claude
    bind -n F2 new-window -S -c '#{pane_current_path}' -n agy1 agy1
    bind -n F3 new-window -S -c '#{pane_current_path}' -n agy2 agy2
    bind -n F4 new-window -S -c '#{pane_current_path}' -n agy3 agy3
    bind -n F5 new-window -S -c '#{pane_current_path}' -n agy4 agy4
    bind -n F6 new-window -S -c '#{pane_current_path}' -n shell
    bind -n F12 detach-client
  '';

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
