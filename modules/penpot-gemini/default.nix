{ config, pkgs, ... }:
let
  user = config.mySystem.mainUser;
  state = "${config.users.users.${user}.home}/.local/state/penpot-gemini";
  image = import ./image.nix { inherit pkgs; };
in
{
  systemd.tmpfiles.rules = [ "d ${state} 0700 ${user} users -" ];
  virtualisation.oci-containers.containers.penpot-gemini = {
    image = "${image.imageName}:${image.imageTag}";
    imageFile = image;
    user = "1000:100"; # glacio's primary user owns the private socket directory.
    volumes = [ "${state}:/state:rw" ];
    environment = {
      APPROVER = "nicholas.pontious@gmail.com";
      PUBLIC_ORIGIN = "https://glacio.tail4a2d4d.ts.net:8443";
      APPROVAL_ORIGIN = "https://glacio.tail4a2d4d.ts.net:9443";
    };
    dependsOn = [ "penpot-penpot-mcp" ];
    extraOptions = [
      "--network=penpot_penpot" "--read-only" "--cap-drop=ALL"
      "--security-opt=no-new-privileges" "--pids-limit=64" "--memory=384m"
    ];
  };
  # Serve and Funnel save their own routing state. Both proxy Unix sockets;
  # the gateway exposes no TCP listener on the host or its Docker network.
}
