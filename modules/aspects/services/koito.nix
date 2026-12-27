{ ... }:
{
  den.aspects.services.koito = {
    nixos =
      { config, ... }:
      let
        my = config.services.my.koito;
      in
      {
        services.my.koito = {
          port = 4110;
          domain = "fm.keyruu.de";
          proxy = {
            enable = true;
            server = "caddy";
            cloudflareOnly = true;
          };
          backup.enable = true;
          stack = {
            enable = true;
            # The image has no user of its own; any unprivileged uid works.
            user = {
              enable = true;
              uid = 2997;
              gid = 2997;
            };
            directories = [
              "data"
            ];
            network.enable = true;
            security = {
              enable = true;
              # Local peaks: 452M with parallel 13 MP cover uploads, 39 pids.
              memoryLimit = "1g";
              pidsLimit = 256;
            };

            containers.koito = {
              containerConfig = {
                image = "docker.io/gabehf/koito:v0.3.3";
                publishPorts = [ "127.0.0.1:${toString my.port}:4110" ];
                user = "${toString my.stack.user.uid}:${toString my.stack.user.gid}";
                # U: chown to the container user on start, since data from older
                # root-run versions, restores and import files belong to root.
                volumes = [ "${my.stack.path}/data:/etc/koito:U" ];
                environments = {
                  KOITO_SQLITE_ENABLED = "true";
                  KOITO_CORS_ALLOWED_ORIGINS = "https://keyruu.de,http://localhost:4321";
                  KOITO_ENABLE_FULL_IMAGE_CACHE = "true";
                  KOITO_DEFAULT_THEME = "midnight";
                };
              };
            };
          };
        };
      };
  };
}
