{ pkgs, namespace, lib, ... }:

with lib.${namespace};
{
  imports = [
    ./hardware-extra.nix
  ];

  ${namespace} = {
    networking.hostName = "server";
    containerization.k3s = enabled;
    docker = {
      enable = true;
      enableOnBoot = true;
    };
    ssh = enabled;
    remote-user = enabled;
    tailscale = {
      enable = true;
      operator = "remote";
      trustTailscale = true;
    };
    openchamber.enable = true;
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
    # tmux
  };

  # Docker runs the hive-* containers. It used to be enabled only as a side
  # effect of the OpenCode Manager module, so keep it on explicitly.
  virtualisation.docker.enable = true;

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
