{ namespace, lib, config, pkgs, ... }:
with lib;
with lib.${namespace};
let
  cfg = config.${namespace}.t3code;
  policyFormat = pkgs.formats.json { };
in
{
  options.${namespace}.t3code = with types; {
    enable = mkBoolOpt false "Manage T3 Code machine-wide: write its managed policy to /etc/t3code/policy.json. The app itself is installed per user (extra.t3code in Home Manager).";

    organization = mkOpt str "roey" "Organization name shown in T3 Code's Settings for locked controls.";

    allowedDrivers = mkOpt (listOf str) [ "opencode" ] "Provider drivers T3 Code may use on this machine. Everything else is blocked.";

    defaultPermissionMode = mkOpt (enum [ "approval-required" "auto-accept-edits" "auto" "full-access" ]) "full-access" "Permission mode for new threads, locked so it cannot be changed from Settings. Full access lets the agent run commands and edit files without approval prompts.";

    policy = mkOpt attrs { } "Extra managed-policy keys merged into the generated policy (see the T3 Code managed-policy docs). Do not put secrets here: the file is world-readable.";
  };

  config = mkIf cfg.enable {
    environment.etc."t3code/policy.json".source = policyFormat.generate "t3code-policy.json" (
      recursiveUpdate
        {
          schemaVersion = 1;
          inherit (cfg) organization;
          settings.defaultRuntimeMode = {
            value = cfg.defaultPermissionMode;
            locked = true;
          };
          limits = {
            telemetry = false;
            # Nix owns the T3 Code version; the in-app updater would drift from it.
            updates.mode = "off";
            providers.allowedDrivers = cfg.allowedDrivers;
          };
        }
        cfg.policy
    );
  };
}
