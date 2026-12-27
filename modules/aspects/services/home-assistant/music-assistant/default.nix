{ ... }:
{
  den.aspects.services.home-assistant.music-assistant.nixos =
    { config, ... }:
    let
      my = config.services.my.music-assistant;
    in
    {
      networking.firewall.interfaces = {
        eth0.allowedTCPPorts = [
          8095
          8097
        ];
        # shard's caddy proxies music.peeraten.net here over the mesh
        "${config.services.mesh.interface}".allowedTCPPorts = [ 8095 ];
      };

      services.my.music-assistant = {
        port = 8095;
        domain = "music.peeraten.net";
        proxy = {
          enable = true;
        };
        backup.enable = true;
        stack = {
          enable = true;
          directories = [ "data" ];
          security.enable = false;
          containers = {
            music-assistant.containerConfig = {
              image = "ghcr.io/music-assistant/server:2.11.2";
              environments.TZ = "Europe/Berlin";
              exposePorts = [ "8095" ];
              volumes = [ "${my.stack.path}/data:/data" ];
              networks = [ "host" ];
            };
          };
        };
      };
    };
}
