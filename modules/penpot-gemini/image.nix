{ pkgs }:
let
  python = pkgs.python3.withPackages (p: [ p.mcp p.uvicorn p.httpx p.python-multipart ]);
  gateway = pkgs.writeText "penpot-gateway.py" (builtins.readFile ./gateway.py);
in
pkgs.dockerTools.buildLayeredImage {
  name = "penpot-gemini";
  config = {
    Cmd = [ "${python}/bin/python" "${gateway}" ];
    WorkingDir = "/state";
  };
}
