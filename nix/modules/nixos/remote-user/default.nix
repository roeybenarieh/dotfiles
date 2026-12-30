{ namespace, lib, config, pkgs, ... }:

with lib;
with lib.${namespace};
let
  cfg = config.${namespace}.remote-user;
in
{
  options.${namespace}.remote-user = with types; {
    enable = mkBoolOpt false "Create the `remote` user that runs the server's headless services (OpenCode, OpenChamber, Syncthing).";
  };

  config = {
    # Snowfall creates a user and a Home Manager config for every home it finds, so turn both off unless enabled.
    snowfallorg.users.remote = {
      create = cfg.enable;
      home.enable = cfg.enable;
    };

    users.users.remote = mkIf cfg.enable {
      isNormalUser = true;
      linger = true; # Keep user services running without an open login session.
      uid = 1002; # Pin remote's uid to the value already on disk so it cannot drift between rebuilds.
      extraGroups = [
        "networkmanager"
        "wheel" # Enable ‘sudo’ for the user.
        "docker"
        "k3s"
      ];
      shell = pkgs.zsh;
    };
  };
}
