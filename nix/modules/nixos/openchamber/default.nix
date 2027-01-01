{ namespace, lib, config, ... }:
with lib;
with lib.${namespace};
let cfg = config.${namespace}.openchamber;
in {
  options.${namespace}.openchamber = with types; {
    enable = mkBoolOpt false
      "Enable OpenChamber and its private Tailscale HTTPS endpoint.";
    apiOnly = mkBoolOpt false "Only serve the API on this machine.";
    port = mkOpt port 3210 "OpenChamber's loopback HTTP port.";
    httpsPort = mkOpt port 3211 "Private Tailscale Serve HTTPS port.";
    autoTrust = mkBoolOpt true
      "Approve OpenChamber's folder trust prompts automatically.";
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = config.services.tailscale.enable;
        message = "extra.openchamber requires Tailscale.";
      }
      {
        assertion = config.${namespace}.tailscale.operator != null;
        message =
          "extra.openchamber requires a Tailscale operator for its user service.";
      }
    ];

    networking.firewall.interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts =
      [ cfg.httpsPort ];
  };
}
