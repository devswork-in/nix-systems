# Complete server configuration
# Servers use nix-repo-sync for user configs.
{ userConfig, pkgs, ... }:

{
  # Keep the server role intentionally smaller than the desktop core.
  imports = [
    ../core/networking
    ../core/services.nix
    ../core/packages/direnv.nix
  ];

  # Server packages
  environment.systemPackages = with pkgs; [
    # Core utilities
    wget
    htop
    github-cli
    nnn
    starship
    aria2
    fzf
    ripgrep
    jq
    eva
    unzip
    fd
    progress
    duf
    gdu
    dig
    entr
    glow
    fff
    axel
    python3
    tree
    lsof
    
    # bat and extras (omit prettybat to avoid pulling rustc/clang/llvm)
    bat
    bat-extras.batgrep
    bat-extras.batman
    bat-extras.batwatch
    bat-extras.batdiff
    
    # neovim
    neovim
    luajit
    
    # mcfly for shell history
    mcfly
  ];

  # Enable neovim with vim alias (native NixOS)
  programs.neovim = {
    enable = true;
    viAlias = true;
    vimAlias = true;
  };
}
