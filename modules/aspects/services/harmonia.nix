{ ... }:
{
  den.aspects.services.harmonia = {
    nixos =
      { config, ... }:
      let
        inherit (config.services) mesh;
        port = 7384;
      in
      {
        sops.secrets.nixServeKey.restartUnits = [ "harmonia.service" ];
        networking.firewall.interfaces.${mesh.interface}.allowedTCPPorts = [ port ];

        # The socket can start before WireGuard adds the private address.
        systemd.sockets.harmonia.socketConfig.FreeBind = true;
        services.harmonia.cache = {
          enable = true;
          signKeyPaths = [ config.sops.secrets.nixServeKey.path ];
          settings.bind = "${mesh.ip}:${toString port}";
        };
      };
  };
}
