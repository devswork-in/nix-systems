# Desktop-specific packages that build on common packages
{ pkgs, ... }:

{
  imports = [
    ../../core/packages # Import common packages
    ./comma.nix
    ./google-chrome.nix
    ./oci.nix
    ./vlc.nix
  ];

  # Add only desktop-specific packages
  environment.systemPackages = with pkgs; [
    # amp-cli
    bc
    bubblewrap
    openssl
    # koji
    nodejs
    (pre-commit.override {
      dotnet-sdk = pkgs.writeShellScriptBin "dotnet" "echo 'fake dotnet SDK for pre-commit override'";
    })
    # telegram-desktop
    ncftp
    capitaine-cursors
    fortune
    file
    nautilus
    go
    xcolor
    kitty
    # remmina
    # jmeter
    # yt-dlp # pulls in deno which requires local compilation
    ueberzug
    qbittorrent
    cmus
    conky
    gromit-mpx
    pup
    nixos-option
    screenkey
    libnotify
    ntfs3g
    efibootmgr
    websocat
    zathura
    xdotool # Required for fusuma touchpad gestures
    # (kodi.withPackages
    #   (p: with p; [ inputstream-adaptive pvr-iptvsimple inputstreamhelper ]))

    # LLM token optimization proxy
    (pkgs.callPackage ../../core/packages/rtk.nix {})

    # Polkit authentication agent
    pantheon.pantheon-agent-polkit
  ];
}
