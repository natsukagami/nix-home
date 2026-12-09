{ config, lib, ... }:
with { inherit (lib) types mkOption mkEnableOption; };
let
  cfg = config.common.linux.sops;
in
{
  options.common.linux.sops = {
    enable = mkEnableOption "Enable sops configuration";
    file = mkOption {
      type = types.path;
      description = "Path to the default sops file";
    };
  };
  config = lib.mkIf cfg.enable {
    sops.defaultSopsFile = cfg.file;
    sops.age = {
      keyFile = "/var/lib/sops-nix/keys.txt";
      generateKey = true;
      sshKeyPaths = [ ];
    };
  };
}
