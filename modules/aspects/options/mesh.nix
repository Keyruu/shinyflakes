{ den, ... }:
let
  lucas = den.people.lucas;
in
{
  den.aspects.options.mesh.nixos = { lib, ... }: {
    options.services.mesh = with lib.types; {
      interface = lib.mkOption {
        type = str;
        default = "mesh0";
      };
      ip = lib.mkOption {
        type = str;
      };
      subnet = lib.mkOption {
        type = str;
        default = "10.67.0.0/24";
      };
      networks = lib.mkOption {
        type = attrsOf str;
        default = {
          home = "192.168.100.0/24";
          # glass's NAS share, on the same address as its LAN interface
          nas = "${lucas.devices.glass.lanIp}/32";
        };
        description = "Named networks that can be referenced in canAccess";
      };
    };
  };
}
