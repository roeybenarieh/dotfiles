{ pkgs, ... }:

# Answers OpenChamber's folder trust prompt for folders with an OpenCode
# configuration, as inotify reports changes (extra.openchamber.autoTrust).
#
# Run as `openchamber-autotrust <openchamber-data-dir> <port>`.
pkgs.rustPlatform.buildRustPackage {
  pname = "openchamber-autotrust";
  version = "0.1.0";
  src = ./.;

  cargoLock.lockFile = ./Cargo.lock;

  meta.mainProgram = "openchamber-autotrust";
}
