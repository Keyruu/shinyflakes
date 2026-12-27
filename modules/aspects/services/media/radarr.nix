{ ... }:
{
  den.aspects.services.media.radarr = {
    nixos = { config, ... }:
      let
        my = config.services.my.radarr;
      in
      {
        services.my.radarr = {
          zfs = true;
          port = 7878;
          domain = "radarr.lab.keyruu.de";
          proxy.enable = true;
          backup.enable = true;
          stack = {
            enable = true;
            directories = [ "config" ];
            security.enable = false;

            containers = {
              radarr = {
                containerConfig = {
                  # update: tag_regex='^release-(\d+)\.(\d+)\.(\d+)(?:\.(\d+))?$'
                  # update: changelog=Radarr/Radarr
                  image = "ghcr.io/hotio/radarr:release-7.1.2.11103";
                  environments = {
                    PUID = "0";
                    PGID = "0";
                    UMASK = "022";
                    TZ = "Europe/Berlin";
                  };
                  volumes = [
                    "/etc/localtime:/etc/localtime:ro"
                    "${my.stack.path}/config:/config"
                    "/main/media:/data"
                  ];
                  networks = [
                    "media-gluetun.container"
                  ];
                };
                unitConfig = {
                  After = [ "media-gluetun.service" ];
                  Requires = [ "media-gluetun.service" ];
                };
              };
            };
          };
        };

        virtualisation.quadlet.containers.media-gluetun.containerConfig.publishPorts = [
          "127.0.0.1:${toString my.port}:7878"
        ];
      };
  };
}
