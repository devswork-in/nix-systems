{ pkgs, lib, userConfig, inputs, ... }:

{
  imports = [
    # Import desktop profile (provides common desktop configuration)
    ../../profiles/desktop.nix

    # System-specific modules
    ./ollama.nix
    ./hardware.nix
    ../../modules/core/vars/omnix.nix
    ./hibernation.nix
    ./fileSystems.nix

    # Core session management
    ../../modules/core/session-manager.nix
    ../../modules/core/services/rtk-setup.nix

    # Omnix services
    inputs.nix-index-database.nixosModules.default
    ../../modules/apps/nectarlink.nix
    ../../modules/desktop-utils/packages/google-chrome-on-demand.nix
    ../../modules/services/steam.nix
    # ../../modules/services/virtManager.nix # Disabled on Omnix (~1.04 GiB); re-enable when local VMs are needed
    ../../modules/desktops/wayland/niri
    ../../modules/desktop-utils/services.nix
    ../../modules/desktop-utils/plymouth.nix
    ../../modules/desktop-utils/tlp.nix
    ../../modules/desktop-utils/performance-optimization.nix
    # ../../modules/apps/kiro
    # ../../modules/apps/voquill
  ];

  disabledModules = [
    ../../modules/apps/appimages/orca.nix
    ../../modules/core/packages/libclang.nix
    ../../modules/core/packages/nix-index.nix
    ../../modules/desktop-utils/packages/comma.nix
    ../../modules/desktop-utils/packages/google-chrome.nix
    ../../modules/desktop-utils/packages/oci.nix
    ../../modules/desktop-utils/packages/vlc.nix
  ];

  programs.nix-index-database.comma.enable = true;
  programs.nix-index.package =
    (import inputs.nix-index-database { inherit pkgs; }).nix-index-with-small-db;

  # Drop prettybat on Omnix (pulls rustc + rustc-bootstrap + clang-tools);
  # keep the remaining bat-extras and run prettybat on demand via comma.
  programs.bat.extraPackages = lib.mkForce (with pkgs.bat-extras; [
    batgrep
    batman
    batwatch
    batdiff
  ]);

  # Disable GDM - using TTY auto-login with session-manager
  services.displayManager.gdm.enable = lib.mkForce false;

  # Orca is excluded on Omnix; disable speech-dispatcher to drop mbrola-voices (~700 MiB)
  services.speechd.enable = lib.mkForce false;

  # System-specific hostname (overrides profile default)
  networking.hostName = "omnix";

  nix.settings.min-free = 10 * 1024 * 1024 * 1024;
  nix.settings.max-free = 20 * 1024 * 1024 * 1024;
  # Retain more rollback generations while testing mainline kernels (/boot has 1.7 GiB free)
  nix.gc.options = "--delete-older-than 14d";
  boot.loader.systemd-boot.configurationLimit = 5;

  # Ignore DHCP DNS servers to bypass stale local/ISP records
  # This forces use of global nameservers (8.8.8.8, etc.) defined in desktop profile
  networking.networkmanager.dns = "none";
  networking.networkmanager.wifi.powersave = false;

  # Local caching resolver: serves stale answers while the hotspot link stalls,
  # so short outages don't surface as "could not resolve host".
  services.unbound = {
    enable = true;
    settings = {
      server = {
        interface = [ "127.0.0.1" "::1" ];
        prefetch = true;
        serve-expired = true;
        serve-expired-ttl = 86400;
      };
      forward-zone = [{
        name = ".";
        forward-addr = [ "8.8.8.8" "9.9.9.9" "1.1.1.1" "8.8.4.4" ];
      }];
    };
  };

  nix.settings = {
    # Bound local build contention; cached substitutes remain preferred.
    max-jobs = 2;
    cores = 4;
    download-attempts = 10;
    connect-timeout = 30;
  };

  # Tailscale's DNS proxy goes stale after suspend/resume on hotspot links and
  # breaks all lookups. Use the global nameservers; tailnet names are pinned below.
  services.tailscale = {
    enable = true;
    extraSetFlags = [ "--accept-dns=false" ];
  };

  # The public record for llm.devswork.in is blocked by Phoenix's nginx;
  # clients on the tailnet must resolve it to Phoenix's tailnet address.
  networking.hosts."100.72.57.14" = [ "llm.devswork.in" "windmill.devswork.in" ];

  # System-specific packages
  environment.systemPackages = with pkgs; [ gparted ntfs3g ];

  # Performance optimizations for faster app launches
  systemd.services = {
    # Reduce systemd timeout for faster boot/shutdown
    systemd-user-sessions.serviceConfig.TimeoutStartSec = "5s";
  };

  # Enable fstrim for SSD performance
  services.fstrim.enable = true;

  boot.kernelPackages = inputs.nixpkgs-kernel.legacyPackages.${pkgs.stdenv.hostPlatform.system}.linuxPackages_testing;

  # Enable QEMU binfmt emulation for cross-architecture builds (e.g., aarch64)
  # Required for building phoenix-arm (aarch64-linux) images on omnix (x86_64-linux)
  boot.binfmt.emulatedSystems = [ "aarch64-linux" ];

  # Full kernel preemption for lower desktop latency (snappier apps, less input lag)
  boot.kernelParams = [ "preempt=full" ];

  # Note: amd-pstate-epp only supports 'performance' and 'powersave' governors.
  # Actual performance is controlled by EPP preference in TLP config.

  # programs.voquill.enable = true;

  # Omnix is an AMD/Niri system. Keep X11 and Intel-only thermald off here,
  # without changing the dormant Intel desktop configuration.
  services.xserver.enable = lib.mkForce false;
  services.xserver.displayManager.sx.enable = lib.mkForce false;
  services.thermald.enable = lib.mkForce false;

  # System-specific user groups (extends profile groups)
  users.users.${userConfig.user.name}.extraGroups = [ "input" ];

  # Optimize I/O scheduler for faster app loading
  services.udev.extraRules = ''
    # Set I/O scheduler to none for NVMe (best for NVMe SSDs - faster app loading)
    ACTION=="add|change", KERNEL=="nvme[0-9]n[0-9]", ATTR{queue/scheduler}="none"

    # Ensure input devices are accessible for fusuma gestures
    KERNEL=="event*", SUBSYSTEM=="input", MODE="0660", GROUP="input"
  '';

  # Enable performance optimizations with balanced profile
  performance-optimization = {
    enable = true;
    profile = "responsive"; # Options: "balanced", "responsive", "quiet"
  };

  # Disable KSM (memory dedup for VMs) — not needed without VMs, saves boot time
  systemd.services.ksm-enable.enable = lib.mkForce false;

  security.sudo.extraRules = [
    {
      users = [ userConfig.user.name ];
      commands = [
        {
          command = "/run/current-system/sw/bin/tee /sys/firmware/acpi/platform_profile";
          options = [ "NOPASSWD" ];
        }
      ];
    }
  ];
}
