{ namespace, lib, config, pkgs, ... }:

with lib;
with lib.${namespace};
let
  cfg = config.${namespace}.desktop.hyprland.windowSwitcher;
in
{
  options.${namespace}.desktop.hyprland.windowSwitcher = with types; {
    enable = mkBoolOpt false "Enable hyprshell GTK4 window switcher (Alt+Tab).";
  };

  config = mkIf cfg.enable {
    programs.hyprshell = {
      enable = true;
      # The flake's own package is compiled from source with crane (~300 crates);
      # nixpkgs ships the same version from cache.nixos.org.
      package = pkgs.hyprshell;
      settings.windows = {
        enable = true;
        switch = {
          enable = true;
          modifier = "alt";
          key = "Tab";
          filter_by = [ ];
        };
      };
    };
  };
}
