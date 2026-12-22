{ config, pkgs, ... }: {
  # Let external Vulkan loaders discover NixOS graphics drivers.
  environment.sessionVariables.XDG_DATA_DIRS = [ "/run/opengl-driver/share" ];

  environment.variables = {
    # VA-API driver for video acceleration (hardware decode/encode)
    LIBVA_DRIVER_NAME = "radeonsi";

    # Force RADV over AMDVLK if both are present (RADV is better for modern cards)
    AMD_VULKAN_ICD = "RADV";

    # Disable rtk telemetry
    RTK_TELEMETRY_DISABLED = "1";
  };
}
