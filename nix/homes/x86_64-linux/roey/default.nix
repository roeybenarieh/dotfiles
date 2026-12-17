{ lib, config, osConfig ? { }, ... }:

with lib.extra;
{
  extra = {
    cli = enabled;
    desktop.enable = osConfig.services.xserver.windowManager.qtile.enable or false;
    edge-device.enable = osConfig.extra.edge-device.enable or false;
    desktop.hyprland = {
      enable = true;
      ambxst = disabled;
      wayle = enabled;
      sessionRestore = enabled;
      voxtype = {
        enable = true;
        shortcut = "SUPER + D";
      };
    };
    entertainment = enabled;
    browser = {
      default_browser = "chromium";
      chromium = enabled;
      firefox = enabled; # sometime still usefull. (i.e. when connecting to wifi, firefox is the only one recognizing the internet provider connection website)
    };
    git = enabled;
    social = enabled;
    terminal = {
      enable = true;
      autofont = enabled;
    };
    tmux = disabled;
    tor = enabled;
    windows = enabled;
    zsh = enabled;
    networking = enabled;
    software-development = {
      containers = enabled;
      ide = {
        jetbrains = enabled;
        neovim = enabled;
        vscode = disabled;
      };
      languages = {
        go = enabled;
        python = enabled;
      };
    };
    game-dev = disabled;
    office = enabled;
    codex = enabled;
    opencode = {
      enable = true;
      server.enable = osConfig.extra.opencode-serve.enable or false;
    };
    ocm = enabled;
    claude = {
      enable = true;
      statusLine = enabled;
      litellm = {
        enable = false;
        masterKey = "sk-1234";
      };
    };
    omnigent = {
      enable = true;
      noAutoOpenBrowser = true;
      tailscale.enable = true;
    };
  };

  services.gnome-keyring.enable = osConfig.extra.desktop.keyring.enable or false;

  home = {
    username = "roey";
    homeDirectory = "/home/roey";
    stateVersion = "24.05";
  };
  # options related to the fact that my stateVersion is old :-(
  programs.git.signing.format = null;
  programs.neovim.withRuby = false;
  programs.firefox.configPath = "${config.xdg.configHome}/mozilla/firefox";
}
