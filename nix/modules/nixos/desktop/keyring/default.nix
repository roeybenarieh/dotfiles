{ namespace, lib, config, pkgs, ... }:

with lib;
with lib.${namespace};

{
  options.${namespace}.desktop.keyring = with types; {
    enable = mkBoolOpt false "Run GNOME Keyring and unlock it at password login.";
  };

  config = mkIf config.${namespace}.desktop.keyring.enable {
    # Plasma Login Manager disables the default PAM rules, so
    # enableGnomeKeyring alone does not install the unlock hooks.
    security.pam.services.plasmalogin.rules = {
      auth.gnome_keyring = {
        order = 10200;
        control = "optional";
        modulePath = "${pkgs.gnome-keyring}/lib/security/pam_gnome_keyring.so";
      };
      session.gnome_keyring = {
        order = 10200;
        control = "optional";
        modulePath = "${pkgs.gnome-keyring}/lib/security/pam_gnome_keyring.so";
        settings.auto_start = true;
      };
    };
  };
}
