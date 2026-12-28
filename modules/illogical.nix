{ config, lib, pkgs, illogical-flake, ... }:

let
  cfg = config.mySystem.illogical;
in
{
  options.mySystem.illogical = {
    enableShell = lib.mkEnableOption "headless shell";
    enableDesktop = lib.mkEnableOption "desktop environment";
    enablePhoneLinkExtras = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Install ffmpeg, sshfs, and android-tools on desktop hosts for ii-tools.";
    };
    enablePhoneWebcam = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Load v4l2loopback virtual camera on desktop hosts for phone webcam.";
    };
    scale = lib.mkOption {
      type = lib.types.nullOr (lib.types.either lib.types.int lib.types.float);
      default = null;
      description = "Convenience option: UI scale factor for fallback/all monitors (e.g. 1, 1.25, 1.5, 2).";
    };
    monitors = lib.mkOption {
      type = lib.types.listOf (lib.types.submodule {
        options = {
          output = lib.mkOption {
            type = lib.types.str;
            default = "";
            description = "Monitor output name (e.g. 'HDMI-A-1', 'eDP-1', or '' for all/fallback).";
          };
          mode = lib.mkOption {
            type = lib.types.str;
            default = "preferred";
            description = "Resolution and refresh rate (e.g. 'preferred', '3840x2160@60', 'highrr').";
          };
          position = lib.mkOption {
            type = lib.types.str;
            default = "auto";
            description = "Monitor position (e.g. 'auto', '0x0').";
          };
          scale = lib.mkOption {
            type = lib.types.either lib.types.int lib.types.float;
            default = 1;
            description = "UI scale factor (e.g. 1, 1.25, 1.5, 2).";
          };
        };
      });
      default = [];
      description = "Declarative monitor configurations generated into ~/.config/hypr/monitors.lua.";
    };
    extraConfigLua = lib.mkOption {
      type = lib.types.lines;
      default = "";
      description = "Extra Lua code to append to ~/.config/hypr/monitors.lua (or custom rules/config).";
    };
  };

  config = lib.mkMerge [
    (lib.mkIf (cfg.enableShell || cfg.enableDesktop) {

      programs.dconf.enable = cfg.enableDesktop;

      home-manager.useGlobalPkgs = true;
      home-manager.useUserPackages = true;
      home-manager.backupFileExtension = "bak";

      environment.pathsToLink = [ "/share/applications" "/share/xdg-desktop-portal" ];

      # Workaround for nixpkgs wheel 0.48.0 missing `packaging` in pythonRelaxDepsHook
      # for `format = "setuptools"` packages (which omit pythonRuntimeDepsCheckHook).
      nixpkgs.overlays = [
        (final: prev: {
          pythonPackagesExtensions = prev.pythonPackagesExtensions ++ [
            (pyFinal: pyPrev: {
              material-color-utilities = pyPrev.material-color-utilities.overridePythonAttrs (old: {
                nativeBuildInputs = (old.nativeBuildInputs or [ ]) ++ [ pyFinal.packaging ];
              });
            })
          ];
        })
      ];

      home-manager.users.${config.mySystem.mainUser} = {
        imports = [ illogical-flake.homeManagerModules.default ];
        programs.illogical-impulse.enable = true;
        home.stateVersion = "24.05";
        
        dconf.enable = cfg.enableDesktop;
        
      };
    })

    (lib.mkIf cfg.enableShell {
      home-manager.users.${config.mySystem.mainUser}.programs.illogical-impulse.dotfiles = {
        fish.enable = true;
        starship.enable = true;
      };
    })

    (lib.mkIf cfg.enableDesktop {
      programs.hyprland.enable = true;
      
      home-manager.users.${config.mySystem.mainUser} = {
        programs.illogical-impulse.dotfiles.kitty.enable = true;
        
        qt.platformTheme.name = lib.mkForce "kde";
        
        services.hypridle.enable = lib.mkForce false;

        home.pointerCursor = {
          enable = true;
          name = "Bibata-Modern-Ice";
          package = pkgs.bibata-cursors;
          size = 24;
          gtk.enable = true;
          x11.enable = true;
        };

        programs.illogical-impulse.hyprland = {
          monitors = if cfg.monitors != [] then cfg.monitors
                     else if cfg.scale != null then [ { output = ""; mode = "preferred"; position = "auto"; scale = cfg.scale; } ]
                     else [];
          extraConfigLua = cfg.extraConfigLua;
        };
      };
    })

    (lib.mkIf (cfg.enableDesktop && cfg.enablePhoneLinkExtras) {
      environment.systemPackages = with pkgs; [
        ffmpeg
        sshfs
        android-tools
      ];
    })

    (lib.mkIf (cfg.enableDesktop && cfg.enablePhoneWebcam) {
      boot.extraModulePackages = [ config.boot.kernelPackages.v4l2loopback ];
      boot.kernelModules = [ "v4l2loopback" ];
      boot.extraModprobeConfig = ''
        options v4l2loopback devices=1 video_nr=10 card_label="ii-tools-camera" exclusive_caps=1
      '';
    })
  ];
}
