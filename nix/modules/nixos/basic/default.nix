
{ pkgs, namespace, lib, config, ... }:

with lib;
with lib.${namespace};
let
  cfg = config.${namespace}.basic;
in
{
  options.${namespace}.basic = with types; {
    enable = mkBoolOpt true "Whether or not to enable basic configuration.";
  };

  config = mkIf cfg.enable {
    ${namespace} = {
      i18n.enable = true;
      security.enable = true;
      boot.enable = true;
      networking.enable = true;
      stylix.enable = true;
    };
    # use lix instaed of nix
    nixpkgs.overlays = [ (final: prev: {
      inherit (prev.lixPackageSets.stable)
        nixpkgs-review
        nix-eval-jobs
        nix-fast-build
        colmena;
    }) ];
    nix.package = pkgs.lixPackageSets.stable.lix;

    # Define a user account. Don't forget to set a password with ‘passwd’.
    programs.zsh = enabled;
    users.users = {
      remote = {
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

    # Perform garbage collection weekly to maintain low disk usage
    nix.gc = {
      automatic = true;
      dates = "weekly";
      options = "--delete-older-than 1m"; # older than 1 month
    };

    # Optimize storage with the weekly optimise timer. `auto-optimise-store` is
    # deliberately off: it hard-links on every store write and slows every build.
    nix = {
      optimise.automatic = true;
      settings = {
        # Extra binary caches so these are downloaded instead of compiled.
        # numtide: opencode, claude-code, codex (inputs.llm-agents-nix).
        extra-substituters = [ "https://cache.numtide.com" ];
        extra-trusted-public-keys = [
          "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g="
        ];
        # Give up on an unreachable cache quickly instead of stalling the build.
        connect-timeout = 5;
      };
    };

    # enable dynamicly linked executables
    programs.nix-ld.enable = true;
  };
}
