{ config, lib, pkgs, bank-bridge, ... }:

let
  cfg = config.mySystem.services.bank-bridge;
in
{
  imports = [ bank-bridge.nixosModules.default ];

  options.mySystem.services.bank-bridge = {
    enable = lib.mkEnableOption "Bank Bridge";

    port = lib.mkOption {
      type = lib.types.port;
      default = 8088;
      description = "Port to expose the Bank Bridge API.";
    };

    environmentFile = lib.mkOption {
      type = lib.types.path;
      description = "Path to the secret environment file (from agenix).";
    };
  };

  config = lib.mkIf cfg.enable {
    services.bank-bridge = {
      enable = true;
      port = cfg.port;
      dataDir = "/var/lib/bank-bridge";
      environmentFile = cfg.environmentFile;
      imap.enable = true;
    };
  };
}
