{ ... }:
{
  den.aspects.services.media.bazarr = {
    nixos = { config, ... }:
      let
        my = config.services.my.bazarr;
      in
      {
        services.my.bazarr = {
          zfs = true;
          port = 6767;
          domain = "bazarr.lab.keyruu.de";
          proxy.enable = true;
          backup.enable = true;
          stack = {
            enable = true;
            directories = [ "config" ];
            security.enable = false;

            containers = {
              bazarr = {
                containerConfig = {
                  # update: tag_regex='^release-(\d+)\.(\d+)\.(\d+)(?:\.(\d+))?$'
                  # update: changelog=morpheus65535/bazarr
                  image = "ghcr.io/hotio/bazarr:release-1.6.3";
                  environments = {
                    PUID = "0";
                    PGID = "0";
                    UMASK = "022";
                    TZ = "Europe/Berlin";
                    WEBUI_PORTS = "6767/tcp,6767/udp";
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
          "127.0.0.1:${toString my.port}:6767"
        ];
      };
  };
}
