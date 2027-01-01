{ namespace, lib, config, pkgs, inputs, ... }:
with lib;
with lib.${namespace};
let
  cfg = config.${namespace}.openchamber;
  dataDir = "${config.xdg.configHome}/openchamber";
  opencode = config.programs.opencode.package;
  # Upstream prefixes PATH with its own pinned OpenCode. Override it so both
  # the terminal and OpenChamber use the same version of the shared service.
  openchamber =
    inputs.openchamber.packages.${pkgs.stdenv.hostPlatform.system}.openchamber.override {
      opencodeCli = opencode;
    };
in {
  options.${namespace}.openchamber = with types; {
    enable = mkBoolOpt false
      "Run OpenChamber with the user's shared OpenCode service.";
    apiOnly = mkBoolOpt false
      "Only serve the API; use another machine's OpenChamber web UI.";
    port = mkOpt port 3210 "Loopback port for OpenChamber.";
    httpsPort = mkOpt port 3211 "Private Tailscale Serve HTTPS port.";
    tailscale =
      mkBoolOpt true "Publish the loopback service through Tailscale Serve.";
    autoTrust = mkBoolOpt true
      "Approve OpenChamber's folder trust prompts automatically.";
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = config.programs.opencode.enable;
        message =
          "extra.openchamber requires programs.opencode (extra.opencode).";
      }
      {
        assertion = versions.major (getVersion opencode) == "2"
          && versionAtLeast (getVersion opencode) "2.2.4";
        message =
          "extra.openchamber requires OpenCode 2.2.4 or newer in the 2.x series.";
      }
    ];

    home.packages = [ openchamber ];

    # OpenChamber materializes this directory on startup. Register it in the
    # Nix-managed OpenCode config rather than asking the UI to edit that file.
    programs.opencode.settings.plugins =
      mkAfter [ "${dataDir}/plugins/openchamber" ];

    # Start or reuse OpenCode before OpenChamber. `service start` discovers an
    # existing compatible background service. When it has to start one, the
    # daemon lands in this unit's cgroup, which systemd would kill on stop or
    # restart (every running session with it). KillMode=process spares it, and
    # keep-old stops Home Manager switches from touching this unit at all.
    systemd.user.services.openchamber-opencode = {
      Unit = {
        Description =
          "Ensure the shared OpenCode background service is running";
        X-SwitchMethod = "keep-old";
      };
      Service = {
        Type = "oneshot";
        ExecStart = "${opencode}/bin/opencode service start";
        Environment = [
          "PATH=${
            makeBinPath [ opencode ]
          }:${config.home.profileDirectory}/bin:/run/current-system/sw/bin:/run/wrappers/bin"
        ];
        WorkingDirectory = config.home.homeDirectory;
        RemainAfterExit = true;
        KillMode = "process";
        OOMPolicy = "continue";
      };
    };

    systemd.user.services.openchamber = {
      Unit = {
        Description = "OpenChamber web UI for the shared OpenCode service";
        # Home Manager may stop and start this unit instead of restarting it.
        # Re-request on start the units that Requires= stopped.
        Wants = [ "openchamber-opencode.service" "network-online.target" ]
          ++ optional cfg.tailscale "openchamber-tailscale.service"
          ++ optional cfg.autoTrust "openchamber-autotrust.service";
        After = [ "openchamber-opencode.service" "network-online.target" ];
      };
      Service = {
        Type = "simple";
        ExecStartPre = "${pkgs.python3}/bin/python3 ${./prepare.py} ${
            escapeShellArg dataDir
          }";
        ExecStart =
          "${openchamber}/bin/openchamber serve --host 127.0.0.1 --port ${
            toString cfg.port
          } --foreground${optionalString cfg.apiOnly " --api-only"}";
        Environment = [
          "PATH=${
            makeBinPath [ opencode ]
          }:${config.home.profileDirectory}/bin:/run/current-system/sw/bin:/run/wrappers/bin"
          "OPENCODE_BINARY=${opencode}/bin/opencode"
          "OPENCHAMBER_DATA_DIR=${dataDir}"
          "OPENCHAMBER_UI_PASSWORD_FILE=${dataDir}/ui-password"
        ];
        # Inherited overrides take precedence over the shared-service setting.
        UnsetEnvironment = [
          "OPENCODE_HOST"
          "OPENCODE_PORT"
          "OPENCODE_SKIP_START"
          "OPENCHAMBER_OPENCODE_PORT"
          "OPENCHAMBER_INTERNAL_PORT"
          "OPENCHAMBER_SKIP_OPENCODE_START"
        ];
        Restart = "on-failure";
        RestartSec = 10;
        # If OpenCode has to restart itself, it may be spawned from this unit.
        # Stopping the UI must not terminate that shared service or its turns.
        KillMode = "process";
        OOMPolicy = "continue";
      };
      Install.WantedBy = [ "default.target" ];
    };

    systemd.user.services.openchamber-tailscale = mkIf cfg.tailscale {
      Unit = {
        Description = "Publish OpenChamber privately over Tailscale HTTPS";
        Requires = [ "openchamber.service" ];
        After = [ "openchamber.service" "network-online.target" ];
        Wants = [ "network-online.target" ];
      };
      Service = {
        # Foreground Serve owns only this listener and removes it on stop;
        # do not leave a persistent proxy pointing at an unrelated future app.
        Type = "simple";
        ExecStart = "${pkgs.tailscale}/bin/tailscale serve --yes --https=${
            toString cfg.httpsPort
          } http://127.0.0.1:${toString cfg.port}";
        Restart = "always";
        RestartSec = 30;
      };
      Install.WantedBy = [ "default.target" ];
    };

    # Lets any checkout under the home directory start its MCP servers, plugins
    # and other configured commands without asking.
    systemd.user.services.openchamber-autotrust = mkIf cfg.autoTrust {
      Unit = {
        Description = "Approve OpenChamber's folder trust prompts";
        Requires = [ "openchamber.service" ];
        After = [ "openchamber.service" ];
      };
      Service = {
        Type = "simple";
        ExecStart = "${getExe pkgs.${namespace}.openchamber-autotrust} ${
            escapeShellArg dataDir
          } ${toString cfg.port}";
        Restart = "always";
        RestartSec = 10;
      };
      Install.WantedBy = [ "default.target" ];
    };
  };
}
