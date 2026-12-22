{ config, lib, pkgs, ... }:

let
  cfg = config.mySystem.services.llama-cpp;
  isNvidia = config.mySystem.hardware.nvidia.enable or false;
in
{
  options.mySystem.services.llama-cpp = {
    enable = lib.mkEnableOption "llama.cpp server";

    modelsDir = lib.mkOption {
      type = lib.types.str;
      default = "/mnt/models";
      description = "Directory containing GGUF models for llama-server router mode.";
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 8080;
      description = "Port for llama-server to listen on.";
    };

    extraSettings = lib.mkOption {
      type = lib.types.attrs;
      default = { };
      description = "Extra CLI flags passed through to services.llama-cpp.settings.";
    };
  };

  config = lib.mkIf cfg.enable {
    services.llama-cpp = {
      enable = true;
      openFirewall = true;
      package = lib.mkDefault (
        if isNvidia then pkgs.llama-cpp-cuda else pkgs.llama-cpp-vulkan
      );
      settings = {
        host = "0.0.0.0";
        port = cfg.port;
        models-dir = cfg.modelsDir;
        models-max = 1;
        load-mode = "none";
        flash-attn = "on";
        cache-type-k = "q8_0";
        cache-type-v = "q8_0";
        jinja = true;
      } // cfg.extraSettings;
    };

    systemd.services.llama-cpp = {
      wants = [ "network-online.target" ];
      after = [ "network-online.target" "mnt-models.automount" ];
      environment = {
        HOME = "/var/lib/llama-cpp";
        XDG_CACHE_HOME = "/var/cache/llama-cpp";
      };
      # Vulkan/AMD iGPU access requires render/video groups under DynamicUser.
      serviceConfig.SupplementaryGroups = lib.mkIf (!isNvidia) [ "render" "video" ];
    };
  };
}
