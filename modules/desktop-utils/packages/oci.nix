{ pkgs, ... }:
{
  environment.systemPackages = [ pkgs.oci-cli ];
}
