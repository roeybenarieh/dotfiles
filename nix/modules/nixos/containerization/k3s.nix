{
  namespace,
  lib,
  config,
  ...
}:
with lib;
with lib.${namespace};
let
  cfg = config.${namespace}.containerization.k3s;
  k3sApiPort = 6443;
in
{
  options.${namespace}.containerization.k3s = with types; {
    enable = mkBoolOpt false "Whether or not to enable k3s.";
  };

  config = mkIf cfg.enable {
    users.groups.k3s = { };

    # The Kubernetes API (and its admin kubeconfig) is for the tailnet only. It listens
    # on every interface, so the firewall is what restricts it: open it on the Tailscale
    # interface alone and never in the global allow-list.
    networking.firewall.interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts =
      mkIf config.services.tailscale.enable
        [ k3sApiPort ];
    assertions = [
      {
        assertion = !(elem k3sApiPort config.networking.firewall.allowedTCPPorts);
        message = "The k3s API port ${toString k3sApiPort} must not be in networking.firewall.allowedTCPPorts; it is reachable only over the Tailscale interface.";
      }
    ];

    # kubeconfig at: /etc/rancher/k3s/k3s.yaml
    services.k3s = {
      enable = true;
      role = "server";
      extraFlags = toString [
        "--write-kubeconfig-mode 660" # change kubeconfig permissions
        "--write-kubeconfig-group k3s" # change kubeconfig group
      ];
    };
  };
}
