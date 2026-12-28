{ config, lib, pkgs, ... }:

let
  cfg = config.mySystem.services.llama-cpp;
  isNvidia = config.mySystem.hardware.nvidia.enable or false;

  # Work around nixpkgs llama-cpp-vulkan 1.2.0 failing when ggml-vulkan tries to
  # FetchContent shaderc/glslang/spirv-tools/spirv-headers inside the sandbox.
  llamaCppVulkan =
    let
      base = pkgs.llama-cpp-vulkan;
      sourcesPath = "${base.src}/ggml/src/ggml-vulkan/cmake/shaderc/sources.json";
      alreadyConfigured = lib.any (f: lib.hasInfix "GGML_VULKAN_SHADERC_SOURCE_DIR" (toString f)) (base.cmakeFlags or [ ]);
    in
    if !alreadyConfigured && builtins.pathExists sourcesPath then
      let
        sources = builtins.fromJSON (builtins.readFile sourcesPath);
        fetchDep = name: pkgs.fetchurl {
          inherit (sources.${name}) url sha256;
          name = "${name}.tar.gz";
        };
        shadercSrc = pkgs.runCommand "llama-cpp-vk-shaderc-src" { } ''
          mkdir -p $out/third_party/{glslang,spirv-tools,spirv-headers}
          tar -xzf ${fetchDep "shaderc"} --strip-components=1 -C $out
          tar -xzf ${fetchDep "glslang"} --strip-components=1 -C $out/third_party/glslang
          tar -xzf ${fetchDep "spirv-tools"} --strip-components=1 -C $out/third_party/spirv-tools
          tar -xzf ${fetchDep "spirv-headers"} --strip-components=1 -C $out/third_party/spirv-headers
        '';
      in
      base.overrideAttrs (old: {
        cmakeFlags = (old.cmakeFlags or [ ]) ++ [
          (lib.cmakeFeature "GGML_VULKAN_SHADERC_SOURCE_DIR" "${shadercSrc}")
        ];
      })
    else
      base;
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
        if isNvidia then pkgs.llama-cpp-cuda else llamaCppVulkan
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
