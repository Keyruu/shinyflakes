{ den, ... }:
{
  den.aspects.server.mesh-server.nixos =
    { config, ... }:
    let
      inherit (config.services) mesh;
      glass = den.people.lucas.devices.glass;
    in
    {
      sops.secrets.meshServerKey.mode = "0600";
      networking.firewall.allowedUDPPorts = [ 51234 ];
      networking.wg-quick.interfaces.${mesh.interface} = {
        address = [ "${mesh.ip}/24" ];
        listenPort = 51234;
        privateKeyFile = config.sops.secrets.meshServerKey.path;
        peers = [
          {
            inherit (glass) publicKey;
            allowedIPs = [ "${glass.ip}/32" ];
          }
        ];
      };
    };
}
