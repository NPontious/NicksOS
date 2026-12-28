{ config, lib, pkgs, ha-fordpass, ... }:

let
  fordpass-pkg = pkgs.buildHomeAssistantComponent {
    owner = "marq24";
    domain = "fordpass";
    version = "flake";
    src = ha-fordpass;
  };
in

{
  options.mySystem.services.home-assistant.enable = lib.mkEnableOption "Home Assistant";

  config = lib.mkIf config.mySystem.services.home-assistant.enable {
    services.home-assistant = {
      enable = true;
      # Work around aiopyarr test collection failure with pytest-asyncio 0.26.0 / newer pytest
      package = (pkgs.home-assistant.override {
        packageOverrides = self: super: {
          aiopyarr = super.aiopyarr.overridePythonAttrs {
            doCheck = false;
          };
        };
      }).overrideAttrs (oldAttrs: {
        doInstallCheck = false;
      });
      customComponents = [
        fordpass-pkg
      ];
      extraComponents = [
        "default_config"
        "met"
        "esphome"
        "radio_browser"
        "sonarr"
        "radarr"
        "jellyfin"
        "lidarr"
        "steam_online"
        "tailscale"
        "qbittorrent"
        "immich"
        "paperless_ngx"
        "google"
        "panel_custom"
        "nut"
        "zha"
      ];
      config = {
        default_config = {};
        automation = "!include automations.yaml";
        frontend = {
          themes = "!include_dir_merge_named themes";
        };
      };
    };
  };
}
