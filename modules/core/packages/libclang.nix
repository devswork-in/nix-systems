{ pkgs, ... }:
{
  environment.systemPackages = [ pkgs.libclang ];
}
