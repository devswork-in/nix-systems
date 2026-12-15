{ pkgs, ... }:
{
  #ref https://discourse.nixos.org/t/google-chrome-not-working-after-recent-nixos-rebuild/43746/8
  environment.systemPackages = [ pkgs.google-chrome ];
}
