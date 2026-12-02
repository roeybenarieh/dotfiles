{ namespace, lib, config, pkgs, ... }:

with lib;
with lib.${namespace};
let
  cfg = config.${namespace}.syncthing;
  home = config.users.users.${cfg.user}.home;
in
{
  # Before enabling, generate a persistent identity on each machine as the
  # service user (reuse an existing identity instead of generating another):
  #
  # nix shell nixpkgs#syncthing -c syncthing generate --home="$HOME/.local/state/syncthing"
  # nix shell nixpkgs#syncthing -c syncthing device-id --home="$HOME/.local/state/syncthing"
  #
  # Exchange the public device IDs. Preserve the identity directory across
  # reinstalls; keep key.pem private and out of Git and the Nix store.
  options.${namespace}.syncthing = {
    enable = mkBoolOpt false "Synchronize folders with a trusted Tailscale peer.";
    user = mkOpt types.str "" "Local user running Syncthing.";
    folders = mkOpt (types.listOf (types.submodule {
      options = {
        id = mkOpt types.str "" "Folder ID, identical on both devices.";
        path = mkOpt types.str "" "Absolute local folder path.";
      };
    })) [ ] "Folders to synchronize.";
    ignoredDirectories = mkOpt (types.listOf types.str) [ ".git" ".venv" ]
      "Directory name patterns ignored in every synchronized folder.";
    peer = {
      name = mkOpt types.str "" "Name of the remote Syncthing device.";
      deviceId = mkOpt types.str "" "Public device ID of the remote Syncthing device.";
      address = mkOpt types.str "" "TCP address of the peer on Tailscale.";
    };
    versioning = {
      enable = mkBoolOpt true "Keep older versions of remotely changed or deleted files.";
      keep = mkOpt types.ints.positive 10 "Number of versions to keep per file.";
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = config.services.tailscale.enable;
        message = "extra.syncthing requires Tailscale.";
      }
      {
        assertion = cfg.user != "" && cfg.folders != [ ]
          && all (folder: folder.id != "" && hasPrefix "/" folder.path) cfg.folders
          && length (unique (map (folder: folder.id) cfg.folders)) == length cfg.folders
          && cfg.peer.name != "" && cfg.peer.deviceId != "" && cfg.peer.address != "";
        message = "extra.syncthing requires a user, folders with unique IDs and absolute paths, and peer details.";
      }
    ];

    services.syncthing = {
      enable = true;
      user = cfg.user;
      group = config.users.users.${cfg.user}.group;
      dataDir = home;
      configDir = "${home}/.local/state/syncthing";
      guiAddress = "127.0.0.1:8384";
      openDefaultPorts = false;
      overrideDevices = true;
      overrideFolders = true;
      settings = {
        devices.${cfg.peer.name} = {
          id = cfg.peer.deviceId;
          addresses = [ cfg.peer.address ];
        };
        folders = listToAttrs (map (folder: nameValuePair folder.id {
          inherit (folder) path;
          devices = [ cfg.peer.name ];
          type = "sendreceive";
          versioning = mkIf cfg.versioning.enable {
            type = "simple";
            params.keep = toString cfg.versioning.keep;
          };
        }) cfg.folders);
        options = {
          listenAddresses = [ "tcp://0.0.0.0:22000" ];
          globalAnnounceEnabled = false;
          localAnnounceEnabled = false;
          relaysEnabled = false;
          natEnabled = false;
        };
      };
    };

    # Install ignores before Syncthing starts, so the initial scan cannot
    # transfer excluded files before the configuration updater runs.
    systemd.services.syncthing.serviceConfig.ExecStartPre = pkgs.writeShellScript "syncthing-ignored-directories" ''
      set -eu
      for folder in ${escapeShellArgs (map (folder: folder.path) cfg.folders)}; do
        ${pkgs.coreutils}/bin/mkdir -p -- "$folder"
        ignore="$folder/.stignore"
        tmp="$(${pkgs.coreutils}/bin/mktemp "$folder/.stignore.XXXXXXXX")"
        first=""
        if [ -f "$ignore" ]; then
          first="$(${pkgs.coreutils}/bin/head -n 1 -- "$ignore")"
        fi
        if [[ "$first" == '#escape='* ]]; then
          printf '%s\n' "$first" > "$tmp"
        fi
        printf '%s\n' '// BEGIN nix-managed ignored directories' >> "$tmp"
        ${optionalString (cfg.ignoredDirectories != [ ]) ''
          printf '%s\n' ${escapeShellArgs cfg.ignoredDirectories} >> "$tmp"
        ''}
        printf '%s\n' '// END nix-managed ignored directories' >> "$tmp"
        if [ -f "$ignore" ]; then
          ${pkgs.gawk}/bin/awk '
            NR == 1 && /^#escape=/ { next }
            $0 == "// BEGIN nix-managed ignored directories" { managed = 1; next }
            $0 == "// END nix-managed ignored directories" { managed = 0; next }
            !managed { print }
            END { if (managed) exit 1 }
          ' "$ignore" >> "$tmp"
        fi
        ${pkgs.coreutils}/bin/mv -f -- "$tmp" "$ignore"
      done
    '';

    networking.firewall.interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts = [ 22000 ];
  };
}
