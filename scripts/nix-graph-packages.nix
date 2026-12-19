# Evaluated with `nix eval --apply` by `just explore-dependencies --all-systems`.
# For a NixOS or Home Manager configuration, prints one line per package it installs:
# "drv <drvPath>" when the package evaluates, "skip <name>" when it does not.
c:
let
  cfg = c.config;
  users = cfg.home-manager.users or { };
  installed =
    (cfg.environment.systemPackages or [ ])
    ++ (cfg.home.packages or [ ])
    ++ builtins.concatLists (map (u: users.${u}.home.packages) (builtins.attrNames users));
  line = p:
    let r = builtins.tryEval p.drvPath;
    in if r.success then "drv ${r.value}" else "skip ${p.name or "?"}";
in
builtins.concatStringsSep "\n" (map line installed)
