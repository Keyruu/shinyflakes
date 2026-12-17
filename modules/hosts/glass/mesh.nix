{ den, ... }:
{
  den.aspects.glass.nixos =
    { config, ... }:
    let
      inherit (config.services) mesh;
    in
    {
      services.mesh.ip = den.people.lucas.devices.glass.ip;
      sops.secrets.glassMeshKey.mode = "0600";

      # Keep dhcpcd from removing the address owned by wg-quick on restart.
      networking.dhcpcd.denyInterfaces = [ mesh.interface ];
      networking.wg-quick.interfaces.${mesh.interface} = {
        address = [ "${mesh.ip}/24" ];
        privateKeyFile = config.sops.secrets.glassMeshKey.path;
        peers = [
          {
            publicKey = "ctHXSXda0q3R/NjILCPkWzlJzMc9ekKKpNHpe2Avyh8=";
            allowedIPs = [ "10.67.0.1/32" ];
            endpoint = "168.119.225.165:51234";
            persistentKeepalive = 25;
          }
        ];
      };
    };
}
