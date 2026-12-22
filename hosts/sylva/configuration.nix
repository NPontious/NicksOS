{ config, pkgs, illogical-flake, lib, ... }:

{
  imports = [
    ./hardware-configuration.nix
    ../../modules/tailscale.nix
    ../../modules/illogical.nix
    ../../modules/nvidia.nix
    ../../modules/flatpak.nix
    ../../modules/llama-cpp.nix
    ../../common.nix
  ];

  networking.hostName = "sylva";



  services.blueman.enable = true;
  services.displayManager.ly.enable = true;

  # Disable suspend/resume: deep S3 suspend hangs on resume with the hybrid
  # AMD iGPU + NVIDIA dGPU (fans at full tilt, system unresponsive until reboot).
  systemd.targets.suspend.enable = false;

  boot.supportedFilesystems = [ "ntfs3" "nfs" ];

  fileSystems."/mnt/Random" = {
    device = "/dev/disk/by-uuid/20763881763859AC";
    fsType = "ntfs3";
    options = [ "rw" "uid=1000" "gid=100" "nofail" "x-gvfs-show" "windows_names" ];
  };

  fileSystems."/mnt/GameDrive" = {
    device = "/dev/disk/by-uuid/1e2e4891-ddb0-4008-9643-b2ff27394f22";
    fsType = "ext4";
    options = [ "rw" "nofail" "x-gvfs-show" "exec" ];
  };

  fileSystems."/mnt/Emulation" = {
    device = "/dev/disk/by-uuid/6498762D9875FE3C";
    fsType = "ntfs3";
    options = [ "rw" "nofail" "x-gvfs-show" "exec" ];
  };

  fileSystems."/mnt/roms" = {
    device = "100.126.152.28:/mnt/roms";
    fsType = "nfs";
    options = [
      "nfsvers=4.2"
      "x-systemd.automount"
      "noauto"
      "x-systemd.idle-timeout=600"
      "nofail"
      "soft"
      "timeo=30"
      "retrans=2"
    ];
  };

  fileSystems."/mnt/models" = {
    device = "100.126.152.28:/mnt/models";
    fsType = "nfs";
    options = [
      "ro"
      "nfsvers=4.2"
      "x-systemd.automount"
      "noauto"
      "x-systemd.idle-timeout=600"
      "nofail"
      "soft"
      "timeo=30"
      "retrans=2"
    ];
  };

  mySystem.illogical.enableShell = true;
  mySystem.illogical.enableDesktop = true;
  mySystem.illogical.scale = 1;
  mySystem.illogical.monitors = [
    {
      output = "DP-5";
      mode = "3440x1440@144";
      position = "auto";
      scale = 1;
      #mirror = "DP-5"
    }
  ];
  mySystem.illogical.extraConfigLua = ''
    hl.monitor({
        output = "HDMI-A-2",
        mode = "preferred",
        position = "auto",
        scale = 1,
    })
  '';

  myAppSets = {
    profile = "gaming";
    software_dev.enable = true;
    engineering.enable = true;
    documents.enable = true;
    creativity.enable = true;
  };


  
  mySystem.tailscale.enable = true;
  services.tailscale.useRoutingFeatures = "both";
  boot.kernel.sysctl = {
    "net.ipv4.ip_forward" = 1;
    "net.ipv6.conf.all.forwarding" = 1;
  };
  mySystem.flatpak.enable = true;
  mySystem.hardware.nvidia.enable = true;
  mySystem.services.llama-cpp = {
    enable = true;
    extraSettings = {
      n-gpu-layers = 99;
      cpu-moe = true;
      ctx-size = 32768;
    };
  };
  mySystem.buildServer.enable = true;

  system.stateVersion = "25.11";
 
}
