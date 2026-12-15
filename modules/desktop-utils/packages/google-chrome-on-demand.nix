{ config, pkgs, ... }:
let
  chromeLauncher = pkgs.writeShellApplication {
    name = "google-chrome-stable";
    runtimeInputs = [ config.nix.package ];
    text = ''
      export NIXPKGS_ALLOW_UNFREE=1
      exec nix run --impure nixpkgs#google-chrome -- "$@"
    '';
  };

  chromeDesktop = pkgs.makeDesktopItem {
    name = "google-chrome";
    desktopName = "Google Chrome";
    genericName = "Web Browser";
    comment = "Access the Internet (on-demand via Nix)";
    exec = "google-chrome-stable %U";
    icon = "google-chrome";
    terminal = false;
    type = "Application";
    categories = [ "Network" "WebBrowser" ];
    startupWMClass = "google-chrome";
    mimeTypes = [
      "text/html"
      "x-scheme-handler/http"
      "x-scheme-handler/https"
    ];
    actions = {
      new-window = {
        name = "New Window";
        exec = "google-chrome-stable";
      };
      new-private-window = {
        name = "New Incognito Window";
        exec = "google-chrome-stable --incognito";
      };
    };
  };

  chromeOnDemand = pkgs.symlinkJoin {
    name = "google-chrome-on-demand";
    paths = [
      chromeLauncher
      chromeDesktop
    ];
    postBuild = ''
      ln -s google-chrome-stable "$out/bin/google-chrome"
    '';
  };
in
{
  environment.systemPackages = [ chromeOnDemand ];
}
