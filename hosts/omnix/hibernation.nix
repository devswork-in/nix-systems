{ pkgs, lib, config, userConfig, ... }:

let
  offsetFile = /var/lib/nixos/resume-offset;
  # filefrag reports the wrong physical offset on btrfs.
  offsetCommand =
    if config.fileSystems."/".fsType == "btrfs" then
      ''${pkgs.btrfs-progs}/bin/btrfs inspect-internal map-swapfile -r "$SWAP_FILE"''
    else
      ''${pkgs.e2fsprogs}/bin/filefrag -v "$SWAP_FILE" | ${pkgs.gawk}/bin/awk '{if($1=="0:"){print $4}}' | ${pkgs.gnused}/bin/sed 's/\.\.//' '';
  # Safely read file, handling missing/empty cases
  fileContent = if builtins.pathExists offsetFile then builtins.readFile offsetFile else "";
  # Remove whitespace/newlines which might break verification
  cleanContent = lib.replaceStrings ["\n" " " "\r"] ["" "" ""] fileContent;
  # Default to 0 if empty or invalid
  resumeOffset = if cleanContent == "" then 0 else lib.toInt cleanContent;
  elanSnapshot = pkgs.writeShellScript "elan-snapshot" ''
    echo "ELAN snapshot: $1"
    ${pkgs.gnugrep}/bin/grep -H . \
      /sys/bus/acpi/devices/ELAN06FA:00/status \
      /sys/bus/acpi/devices/ELAN06FA:00/power_state \
      /sys/bus/platform/devices/AMDI0010:00/power/control \
      /sys/bus/platform/devices/AMDI0010:00/power/runtime_status || true
    ${pkgs.coreutils}/bin/ls -ld \
      /sys/bus/i2c/devices/i2c-ELAN06FA:00 \
      /sys/bus/i2c/devices/i2c-ELAN06FA:00/driver || true
    ${pkgs.gnugrep}/bin/grep 'ELAN06FA' /proc/bus/input/devices || true
  '';
in
{
  boot = {
    kernelParams = [
      "resume_offset=${toString resumeOffset}"
      "zswap.enabled=0"
    ];
    kernelModules = [ "i2c_hid_acpi" ];
  };

  # systemd-hibernate and related sleep services run inside a restricted sandbox (ProtectHome=yes) by default.
  # Since our swapfile is located in /home, we MUST relax this sandbox so systemd can read the physical offset 
  # of the swapfile. Otherwise, `systemctl hibernate` fails instantly with "No such file or directory" 
  # because /home appears completely empty to the hibernation service.
  systemd.services = {
    systemd-hibernate.serviceConfig.ProtectHome = "read-only";
    systemd-suspend-then-hibernate.serviceConfig.ProtectHome = "read-only";
    systemd-hybrid-sleep.serviceConfig.ProtectHome = "read-only";
    systemd-logind.serviceConfig.ProtectHome = "read-only";
  };

  # Direct hibernation on lid close
  services.logind = {
    #https://wiki.archlinux.org/title/getty
    #NAutoVTs specifys no of tty's we can have
    settings.Login = {
      HandleLidSwitch = "hibernate";
      HandleLidSwitchDocked = "hibernate";
      HandleLidSwitchExternalPower = "hibernate";
      LidSwitchIgnoreInhibited = "yes";
      HoldoffTimeoutSec = "5s"; # Allow sleep shortly after wake (default 30s)
      HandlePowerKey = "suspend";
      IdleAction = "suspend";
      IdleActionSec = "2min";
      PowerKeyIgnoreInhibited = "yes";
      NAutoVTs = 1;
      KillUserProcesses = true; # on logout kill all user processes
    };
  };

  # Enable persistent logs to debug freeze/hibernate failures
  # (journal size limit set in profiles/base.nix)
  services.journald.storage = "persistent";
  
  # Ensure the directory exists with correct permissions
  systemd.tmpfiles.rules = [
    "d /var/log/journal 2755 root systemd-journal - -"
    # Snapshot allocation failed with ENOMEM despite ample disk swap. Ask the
    # kernel to reclaim as much memory as possible before copying the image.
    "w /sys/power/image_size - - - - 0"
  ];

  # Force hibernation after 15min of suspend (default is 2h or battery-based)
  # This MUST be in sleep.conf, NOT logind.conf
  systemd.sleep.settings.Sleep.HibernateDelaySec = "15min";
  systemd.sleep.settings.Sleep.HibernateMode = "shutdown";

  # Test controller runtime PM without changing its system sleep handling.
  services.udev.extraRules = ''
    ACTION=="add|bind", SUBSYSTEM=="platform", KERNEL=="AMDI0010:00", TEST=="power/control", ATTR{power/control}="on"
  '';

  # Keep the ELAN sleep workaround local; it does not fix ACPI disappearance.
  # powerDownCommands also runs at shutdown; this belongs only to sleep.
  systemd.services.sleep-actions.preStart = ''
    echo "Sleep telemetry: memory and swap state"
    ${pkgs.procps}/bin/free -h || true
    ${pkgs.util-linux}/bin/swapon --show || true
    if [ -f /sys/block/zram0/mm_stat ]; then
      echo "zram0 mm_stat: $(${pkgs.coreutils}/bin/cat /sys/block/zram0/mm_stat)"
    fi
    if [ -f /sys/power/image_size ]; then
      echo "image_size: $(${pkgs.coreutils}/bin/cat /sys/power/image_size)"
    fi

    # Experiment: keep the driver bound. Snapshots showed ELAN healthy after
    # unload but ACPI-absent at wake, so test whether the unload causes it.
    ${elanSnapshot} before-sleep
  '';

  # ExecStopPost also runs if the pre-sleep command fails. ExecStop does not.
  systemd.services.sleep-actions.postStop = ''
    echo "ELAN: restoring driver after sleep (result=$SERVICE_RESULT)"
    ${elanSnapshot} wake-before-reload
    ${pkgs.coreutils}/bin/sleep 1
    ${pkgs.kmod}/bin/modprobe i2c_hid_acpi

    touchpad_path=/sys/bus/i2c/devices/i2c-ELAN06FA:00
    for _ in $(${pkgs.coreutils}/bin/seq 1 10); do
      # After suspend-then-hibernate, module reload can leave ELAN unbound.
      # Explicit binding restored the input device without a reboot.
      if [ -d "$touchpad_path" ] && [ ! -e "$touchpad_path/driver" ]; then
        echo "ELAN: retrying touchpad driver bind"
        if ! echo i2c-ELAN06FA:00 > /sys/bus/i2c/drivers/i2c_hid_acpi/bind; then
          echo "ELAN: driver bind failed; retrying within resume window" >&2
        fi
      fi
      if ${pkgs.gnugrep}/bin/grep -q 'ELAN06FA:00.*Touchpad' /proc/bus/input/devices; then
        echo "ELAN: touchpad input device restored"
        ${elanSnapshot} recovery-success
        exit 0
      fi
      ${pkgs.coreutils}/bin/sleep 0.5
    done

    echo "ELAN: no touchpad input device after driver reload; ACPI status:" >&2
    ${elanSnapshot} recovery-failure
    ${pkgs.coreutils}/bin/cat /sys/bus/acpi/devices/ELAN06FA:00/status >&2 || true
    exit 1
  '';

  systemd.services.update-resume-offset = {
    description = "Automatically update resume-offset if swapfile offset changes";
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = pkgs.writeShellScript "update-resume-offset" ''
        OFFSET_FILE="/var/lib/nixos/resume-offset"
        SWAP_FILE="${config.swap.path}"
        
        if [ ! -f "$SWAP_FILE" ]; then
          exit 0
        fi
        
        # Create directory if it doesn't exist
        ${pkgs.coreutils}/bin/mkdir -p "$(${pkgs.coreutils}/bin/dirname "$OFFSET_FILE")"
        
        # Calculate offset using absolute paths
        ACTUAL_OFFSET=$(${offsetCommand})
        
        if [ -z "$ACTUAL_OFFSET" ]; then
            echo "Error: Failed to calculate swapfile offset"
            exit 1
        fi
        
        if [ ! -f "$OFFSET_FILE" ]; then
           # If file doesn't exist, create it and warn to rebuild
           echo "$ACTUAL_OFFSET" > "$OFFSET_FILE"
           echo "Created new resume-offset file at $OFFSET_FILE."
           echo "Please run 'sysrebuild' to apply the new kernel parameter."
           ${pkgs.coreutils}/bin/chown ${userConfig.user.name}:users "$OFFSET_FILE"
           ${pkgs.coreutils}/bin/chmod 644 "$OFFSET_FILE"
           exit 0
        fi
        
        CURRENT_STORED=$(${pkgs.coreutils}/bin/cat "$OFFSET_FILE")
        
        if [ "$ACTUAL_OFFSET" != "$CURRENT_STORED" ]; then
          echo "Updating resume offset from $CURRENT_STORED to $ACTUAL_OFFSET"
          echo "$ACTUAL_OFFSET" > "$OFFSET_FILE"
          echo "WARNING: $SWAP_FILE offset has changed and resume-offset was updated."
          echo "Please run 'sysrebuild' to apply the new kernel parameter."
        fi
        
        # Ensure user can read the file
        ${pkgs.coreutils}/bin/chown ${userConfig.user.name}:users "$OFFSET_FILE"
        ${pkgs.coreutils}/bin/chmod 644 "$OFFSET_FILE"
      '';
    };
  };

  # Notify if kernel TTM corruption warning occurred during resume
  systemd.services.ttm-resume-check = {
    description = "Check for GPU TTM corruption warnings after resume";
    after = [ "suspend.target" "hibernate.target" "hybrid-sleep.target" "suspend-then-hibernate.target" ];
    wantedBy = [ "suspend.target" "hibernate.target" "hybrid-sleep.target" "suspend-then-hibernate.target" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = pkgs.writeShellScript "ttm-resume-check" ''
        ${pkgs.coreutils}/bin/sleep 2
        if ${pkgs.util-linux}/bin/dmesg | ${pkgs.gnugrep}/bin/grep -q 'ttm_resource_add_bulk_move'; then
          user="${userConfig.user.name}"
          uid=$(${pkgs.coreutils}/bin/id -u "$user" 2>/dev/null || echo 1000)
          bus="/run/user/$uid/bus"
          if [ -e "$bus" ]; then
            ${pkgs.su}/bin/su "$user" -s ${pkgs.bash}/bin/bash -c \
              "DBUS_SESSION_BUS_ADDRESS=unix:path=$bus ${pkgs.libnotify}/bin/notify-send -u critical -a 'Kernel Warning' 'GPU TTM Warning Detected' 'A GPU memory bookkeeping error occurred during resume. Please save your work and reboot before the desktop freezes.'" || true
          fi
        fi
      '';
    };
  };
}
