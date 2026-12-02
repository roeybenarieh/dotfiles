{ pkgs, namespace, lib, config, ... }:

with lib;
with lib.${namespace};
let
  cfg = config.${namespace}.filesystems;
in
{
  options.${namespace}.filesystems = with types; {
    vfat = mkBoolOpt false "Whether or not to support FAT32 (small SD cards, EFI partitions).";
    exfat = mkBoolOpt false "Whether or not to support exFAT (most SDXC cards and cameras).";
    ntfs = mkBoolOpt false "Whether or not to support NTFS (Windows-formatted drives and cards).";
  };

  config = {
    boot.supportedFilesystems =
      optional cfg.vfat "vfat"
      ++ optional cfg.exfat "exfat"
      ++ optional cfg.ntfs "ntfs";

    environment.systemPackages =
      optional cfg.exfat pkgs.exfatprogs
      ++ optional cfg.ntfs pkgs.ntfs3g;
  };
}
