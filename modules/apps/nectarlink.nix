# NectarLink — Android and Linux PC integration (pinned v0.1.7, daily count disabled)
{ config, lib, pkgs, inputs, ... }:

let
  cfg = config.programs.nectarlink;
  system = pkgs.stdenv.hostPlatform.system;
  upstreamPkg = inputs.nectarlink.packages.${system}.default;

  nectarlinkWrapped = pkgs.symlinkJoin {
    name = "nectarlink-${upstreamPkg.version}";
    paths = [ upstreamPkg ];
    nativeBuildInputs = [ pkgs.makeBinaryWrapper ];
    postBuild = ''
      for bin in "$out/bin"/*; do
        if [ -f "$bin" ] && [ -x "$bin" ]; then
          wrapProgram "$bin" \
            --set NECTARLINK_NO_DAILY_COUNT 1
        fi
      done
    '';
    meta = upstreamPkg.meta or { };
  };
in
{
  options.programs.nectarlink = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Whether to enable NectarLink (wrapped with daily count telemetry disabled).";
    };

    package = lib.mkOption {
      type = lib.types.package;
      default = nectarlinkWrapped;
      description = "The NectarLink package to install.";
    };
  };

  config = lib.mkIf cfg.enable {
    nix.settings = {
      extra-substituters = [ "https://nectarlink.cachix.org" ];
      extra-trusted-public-keys = [
        "nectarlink.cachix.org-1:YG7lG+pV/KJHYYSPo5KInljxLHa335kGinnOLZd1zX4="
      ];
    };

    environment.systemPackages = [ cfg.package ];
  };
}
