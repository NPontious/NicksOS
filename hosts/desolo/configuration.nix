{ config, pkgs, illogical-flake, lib, ... }:

{
  imports = [ 
    ./hardware-configuration.nix
    ../../common.nix
    ../../modules/tailscale.nix
    ../../modules/illogical.nix
    ../../modules/intel.nix
    ./backup.nix
  ];

  networking.hostName = "desolo";

  services.hardware.bolt.enable = true;
  boot.initrd.availableKernelModules = [ "thunderbolt" "xhci_pci" "ahci" "nvme" "usbhid" "usb_storage" "sd_mod" ];
  boot.initrd.kernelModules = [ "i915" ];

  mySystem.illogical.enableShell = true;
  mySystem.illogical.enableDesktop = false;

  myAppSets.profile = "server";

  mySystem.tailscale.enable = true;
  mySystem.hardware.intel.enable = true;
  mySystem.distributedBuilds.enable = false;

  system.stateVersion = "25.11"; 

  fileSystems."/mnt/data" = {
    device = "/dev/disk/by-uuid/93f7f05e-4fb7-440c-9bd8-824a23d12f45";
    fsType = "btrfs";
    options = [ "defaults" "nofail" ];
  };

  fileSystems."/mnt/roms-disk" = {
    device = "/dev/disk/by-label/roms";
    fsType = "ext4";
    options = [ "defaults" "noatime" "nofail" ];
  };

  fileSystems."/mnt/roms" = {
    device = "/mnt/roms-disk/roms";
    fsType = "none";
    options = [ "bind" "nofail" ];
    depends = [ "/mnt/roms-disk" ];
  };

  fileSystems."/mnt/models" = {
    device = "/mnt/roms-disk/models";
    fsType = "none";
    options = [ "bind" "nofail" ];
    depends = [ "/mnt/roms-disk" ];
  };

  services.nfs.server.enable = true;
  # Only glacio (its LAN address) mounts /mnt/data. root_squash is the default:
  # the arr services write as their own users via the shared media group.
  # Distinct fsid= values are required because /mnt/roms and /mnt/models are bind
  # mounts of the same underlying ext4 filesystem.
  services.nfs.server.exports = ''
    /mnt/data 192.168.100.1(rw,sync,no_subtree_check)
    /mnt/roms 192.168.100.0/24(rw,sync,no_subtree_check,fsid=1) 192.168.101.0/24(rw,sync,no_subtree_check,fsid=1) 100.64.0.0/10(rw,sync,no_subtree_check,fsid=1)
    /mnt/models 192.168.100.0/24(ro,sync,no_subtree_check,fsid=2) 192.168.101.0/24(ro,sync,no_subtree_check,fsid=2) 100.64.0.0/10(ro,sync,no_subtree_check,fsid=2)
  '';
  
  # firewall port for NFSv4
  networking.firewall.allowedTCPPorts = [ 2049 ];

  users.users.isa = {
    isNormalUser = true;
    description = "User account";
    extraGroups = [ config.mySystem.mediaGroup ];
  };

  services.samba = {
    enable = true;
    openFirewall = true;
    settings = {
      global = {
        "workgroup" = "WORKGROUP";
        "server string" = "desolo smb";
        "security" = "user";
      };
      "data" = {
        "path" = "/mnt/data";
        "browseable" = "yes";
        "read only" = "no";
        "guest ok" = "no";
        "valid users" = "nicho, isa";
        "hide unreadable" = "yes";
        "force group" = config.mySystem.mediaGroup;
        "create mask" = "0660";
        "directory mask" = "2770";
      };
      "roms" = {
        "path" = "/mnt/roms";
        "browseable" = "yes";
        "read only" = "no";
        "guest ok" = "no";
        "valid users" = "nicho, isa";
        "hide unreadable" = "yes";
        "force group" = config.mySystem.mediaGroup;
        "create mask" = "0664";
        "directory mask" = "2775";
      };
      "models" = {
        "path" = "/mnt/models";
        "browseable" = "yes";
        "read only" = "no";
        "guest ok" = "no";
        "valid users" = "nicho, isa";
        "hide unreadable" = "yes";
        "force group" = config.mySystem.mediaGroup;
        "create mask" = "0664";
        "directory mask" = "2775";
      };
    };
  };
}
