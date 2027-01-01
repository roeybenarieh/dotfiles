{ lib, config, osConfig ? { }, ... }:

with lib.extra;
{
  extra = {
    cli = enabled;
    git = enabled;
    zsh = enabled;
    software-development.ide.neovim = enabled;
    # AI agents, same set as the laptop's roey profile (minus desktop-only pieces).
    claude = {
      enable = true;
      statusLine = enabled;
    };
    codex = enabled;
    opencode = enabled;
    openchamber = {
      enable = osConfig.extra.openchamber.enable or false;
      apiOnly = osConfig.extra.openchamber.apiOnly or false;
      port = osConfig.extra.openchamber.port or 3210;
      httpsPort = osConfig.extra.openchamber.httpsPort or 3211;
      autoTrust = osConfig.extra.openchamber.autoTrust or true;
    };
    t3code = {
      enable = true;
      server.enable = true;
    };
  };

  home = {
    username = "remote";
    homeDirectory = "/home/remote";
    stateVersion = "24.05";
  };
  # options related to the fact that my stateVersion is old :-(
  programs = {
    git.signing.format = null;
    neovim.withRuby = false;
    firefox.configPath = "${config.xdg.configHome}/mozilla/firefox";
  };
}
