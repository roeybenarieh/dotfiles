{ namespace, lib, config, pkgs, ... }:

with lib;
with lib.${namespace};

let
  cfg = config.${namespace}.desktop.hyprland;
in
{
  options.${namespace}.desktop.hyprland = with types; {
    enable = mkBoolOpt false "Whether or not to enable Hyprland Wayland compositor.";
  };

  config = mkIf cfg.enable {
    programs.hyprland = {
      enable = true;
      withUWSM = true;
    };
    services.displayManager.defaultSession = "hyprland-uwsm";

    # "Open With" dialog. The GTK portal's chooser only lists apps registered
    # for the exact link or file type, so for anything unregistered (e.g. a
    # t3code:// sign-in redirect) it is empty, and its "Find More in Software"
    # button runs a gnome-software that does not exist here. KDE's chooser
    # lists matching apps and lets you browse every installed app, then opens
    # the link with the one you pick. Only AppChooser is routed to it; every
    # other portal interface keeps the hyprland/gtk defaults.
    xdg.portal = {
      extraPortals = [ pkgs.kdePackages.xdg-desktop-portal-kde ];
      config.hyprland = {
        default = [ "hyprland" "gtk" ];
        "org.freedesktop.impl.portal.AppChooser" = [ "kde" ];
      };
    };

    # Keep the compositor alive when a child process (e.g. a runaway `nix build`)
    # is OOM-killed; the default OOMPolicy=stop tears down the whole session.
    systemd.user.services."wayland-wm@".serviceConfig.OOMPolicy = "continue";

    snowfallorg.users.roey.home.config.${namespace}.desktop.hyprland = mkForce {
      enable = true;
      systemd.enable = !config.programs.hyprland.withUWSM;
    };
  };
}
