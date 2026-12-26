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

  # Required for x86_64 Android SDK tools (aapt2, aidl, zipalign) in soma and tx builds.
  boot.binfmt.emulatedSystems = lib.mkIf (pkgs.stdenv.hostPlatform.system == "aarch64-linux") [ "x86_64-linux" ];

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
    cores = 0;
  };

  # Cap crash dumps on the 97 GiB root filesystem.
  systemd.coredump.settings.Coredump.MaxUse = lib.mkForce "256M";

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

  # Auto-spawn remote-control agents in tmux session `main` + codex daemon at boot (linger is enabled).
  systemd.user.services.agent-rc-tmux = let
    startAgentRc = pkgs.writeShellScript "agent-rc-bootstrap" ''
      set -euo pipefail
      agent_path="$HOME/.local/bin:$HOME/.npm-global/bin:$HOME/.bun/bin:/run/wrappers/bin:$HOME/.nix-profile/bin:/nix/profile/bin:$HOME/.local/state/nix/profile/bin:/etc/profiles/per-user/$USER/bin:/nix/var/nix/profiles/default/bin:/run/current-system/sw/bin"
      export PATH="$agent_path:$PATH"

      # Bounded wait for DNS on boot before spawning remote-control sessions.
      for _ in $(seq 1 20); do
        getent hosts api.anthropic.com >/dev/null 2>&1 && break
        sleep 1
      done

      ensure_window() {
        local name="$1"
        local cmd="$2"
        local shell_cmd="exec fish"
        if [ -n "$cmd" ]; then
          shell_cmd="$cmd; exec fish"
        fi
        if ! tmux has-session -t =main 2>/dev/null; then
          tmux new-session -d -s main -n "$name" "$shell_cmd"
          tmux set-environment -t =main PATH "$agent_path"
          return
        fi
        if ! tmux list-windows -t =main -F '#{window_name}' | grep -Fx "$name" >/dev/null; then
          tmux new-window -d -t =main -n "$name" "$shell_cmd"
        fi
      }

      if [ -x "$HOME/.local/bin/claude" ]; then
        ensure_window claude "'$HOME/.local/bin/claude' remote-control"
      fi
      for p in agy1 agy2 agy3 agy4; do
        if [ -x "$HOME/.local/bin/$p" ]; then
          ensure_window "$p" "'$HOME/.local/bin/$p' --remote-control"
        fi
      done
      ensure_window shell ""

      if command -v codex >/dev/null 2>&1; then
        codex app-server daemon start || true
      fi
    '';
  in {
    description = "Start remote-control agents in tmux and codex app-server daemon";
    wantedBy = [ "default.target" ];
    restartIfChanged = false;
    stopIfChanged = false;
    path = with pkgs; [ tmux bubblewrap coreutils fish gnugrep glibc.bin ];
    unitConfig.ConditionUser = userConfig.user.name;
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      Environment = "TMUX_TMPDIR=%t";
      ExecStart = startAgentRc;
    };
  };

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
  environment.systemPackages = with pkgs; [ just lazygit gnumake ];
}
