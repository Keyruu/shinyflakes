{ ... }:
{
  den.aspects.services.media.sonarr = {
    nixos = { config, ... }:
      let
        my = config.services.my.sonarr;
      in
      {
        services.my.sonarr = {
          zfs = true;
          port = 8989;
          domain = "sonarr.lab.keyruu.de";
          proxy.enable = true;
          backup.enable = true;
          stack = {
            enable = true;
            directories = [ "config" ];
            security.enable = false;

            containers = {
              sonarr = {
                containerConfig = {
                  # update: tag_regex='^release-(\d+)\.(\d+)\.(\d+)(?:\.(\d+))?$'
                  # update: changelog=Sonarr/Sonarr
                  image = "ghcr.io/hotio/sonarr:release-4.0.20.3014";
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
          "127.0.0.1:${toString my.port}:8989"
        ];
      };
  };
}
