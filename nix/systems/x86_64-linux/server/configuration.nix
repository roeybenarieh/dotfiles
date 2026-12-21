{ pkgs, namespace, lib, ... }:

with lib.${namespace};
{
  imports = [
    ./hardware-extra.nix
  ];

  ${namespace} = {
    networking.hostName = "server";
    containerization.k3s = enabled;
    ssh = enabled;
    remote-user = enabled;
    tailscale = {
      enable = true;
      operator = "remote";
      trustTailscale = true;
    };
    opencode-serve.enable = true;
    t3code = {
      enable = true;
      organization = "roey";
    };
    syncthing = {
      enable = true;
      user = "remote";
      folders = [
        { id = "documents"; path = "/home/remote/Documents"; }
        { id = "dotfiles"; path = "/home/remote/.dotfiles"; }
      ];
      peer = {
        name = "laptop";
        deviceId = "VJU6QD2-PQU4UGW-CF5GWHB-YHKA7CZ-QGSMYPS-MVT3GAX-BG7DRSC-QCDQ4QU";
        address = "tcp://100.122.121.95:22000";
      };
    };
    opencode-manager = {
      enable = true;
      trustedOrigins = [ "http://server:5003" "http://localhost:5003" ];
      servers = [
        {
          name = "laptop";
          url = "http://100.122.121.95:4096";
          username = "opencode";
          passwordFile = "/home/remote/.config/opencode-manager/laptop-password";
        }
        {
          name = "server";
          url = "http://127.0.0.1:4096";
          passwordFile = "/home/remote/.config/opencode-manager/server-password";
        }
      ];
    };
    # tmux
  };

  # Do not build the "roey" home-manager configuration on this system.
  snowfallorg.users.roey = {
    create = false;
    home.enable = false;
  };

  # This value determines the NixOS release from which the default
  # settings for stateful data, like file locations and database versions
  # on your system were taken. It‘s perfectly fine and recommended to leave
  # this value at the release version of the first install of this system.
  # Before changing this value read the documentation for this option
  # (e.g. man configuration.nix or on https://nixos.org/nixos/options.html).
  system.stateVersion = "25.05"; # Did you read the comment?
}
