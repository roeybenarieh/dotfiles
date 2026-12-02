{ namespace, lib, config, pkgs, inputs, ... }:
with lib;
with lib.${namespace};
let
  cfg = config.${namespace}.t3code;
  # nixpkgs is on 0.1.8, which has no T3 Connect. llm-agents tracks newer releases.
  llmAgents = inputs.llm-agents-nix.packages.${pkgs.stdenv.hostPlatform.system};
  # The package prefixes PATH with its own provider CLIs, including OpenCode
  # 1.x, which wins over ours and shows "limited compatibility" (T3 Code wants
  # OpenCode >= 2.0.18). Only OpenCode is allowed (extra.t3code on NixOS), so
  # the wrapper gets just our OpenCode.
  t3code = llmAgents.t3code.override {
    providerPackages = [ config.programs.opencode.package ];
  };
in
{
  options.${namespace}.t3code = with types; {
    enable = mkBoolOpt false "Install the `t3` CLI. Sign in with T3 Connect from Settings → Sharing & access.";

    desktop = mkBoolOpt false "Also install the T3 Code desktop app (`t3code-desktop`). The `t3code` package is CLI and server only.";

    server = {
      enable = mkBoolOpt false "Run `t3 serve` as a user service so other machines can drive this machine's coding agents through T3 Connect.";
      port = mkOpt port 3773 "Port `t3 serve` listens on (localhost only; T3 Connect handles remote access).";
      lan = mkBoolOpt false "Listen on LAN and Tailscale addresses. Off means T3 Connect is the only remote path.";
    };
  };

  # Server setup (T3 Connect only), one time per server:
  #
  # 1. Rebuild, so this module writes ~/.t3/service.env (T3CODE_LAN=false) and
  #    installs the t3code user service:
  #      just rebuild
  # 2. Sign in to T3 Connect with LAN access off. `--headless` prints a URL and
  #    code to open on any device. Leave it running until it says it signed in:
  #      t3 up --connect --no-lan --headless
  # 3. `t3 up` replaces ~/.config/systemd/user/t3code.service with its own
  #    launcher and restarts the service. That unit has no PATH for provider CLIs
  #    (opencode), so rebuild once more to put the Nix unit back. The unit is
  #    forced below, so Home Manager overwrites the file `t3 up` wrote. The
  #    sign-in is stored in ~/.t3 and survives:
  #      just rebuild
  #      systemctl --user restart t3code.service          # a switch does not restart it
  #      readlink ~/.config/systemd/user/t3code.service   # should point into /nix/store
  # 4. Check that the server is only reachable through T3 Connect:
  #      t3 status              # should show T3 Connect on, Local network off
  #      ss -ltn | grep 3773    # should show 127.0.0.1:3773 only
  #
  # Rerun step 3 after every `t3 up` or `t3 update`. To turn LAN access back on,
  # set `server.lan = true;` and rebuild.

  config = mkIf cfg.enable (mkMerge [
    {
      assertions = [{
        assertion = config.programs.opencode.enable;
        message = "extra.t3code requires programs.opencode (extra.opencode): its OpenCode is the only provider T3 Code gets.";
      }];

      home.packages = [ t3code ] ++ optional cfg.desktop t3code.desktop;
    }

    (mkIf cfg.server.enable {
      home.file.".t3/service.env" = {
        force = true;
        text = ''
          T3CODE_LAN=${boolToString cfg.server.lan}
          T3CODE_PORT=${toString cfg.server.port}
        '';
      };

      # `t3 up` writes its own unit at this path; take it back on every switch.
      xdg.configFile."systemd/user/t3code.service".force = true;

      systemd.user.services.t3code = {
        Unit = {
          Description = "T3 Code server";
          Wants = "network-online.target";
          After = "network-online.target";
        };
        Service = {
          # Systemd user services do not inherit the login PATH. Pin the exact
          # OpenCode package so the server uses the same binary as the policy.
          Environment = [
            "PATH=${makeBinPath [ config.programs.opencode.package ]}:${config.home.profileDirectory}/bin:/run/current-system/sw/bin:/run/wrappers/bin"
            "T3CODE_PORT=${toString cfg.server.port}"
            "T3CODE_LAN=${boolToString cfg.server.lan}"
          ];
          ExecStart = "${t3code}/bin/t3 serve";
          Restart = "on-failure";
          RestartSec = 10;
        };
        Install.WantedBy = [ "default.target" ];
      };
    })
  ]);
}
