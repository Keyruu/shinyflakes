{ ... }:
{
  den.aspects.services.media.qui = {
    nixos =
      { config, ... }:
      let
        my = config.services.my.qui;
      in
      {
        sops.secrets.quiClientSecret = { };
        sops.templates."qui.env" = {
          restartUnits = [ "qui.service" ];
          content = ''
            QUI__OIDC_CLIENT_SECRET=${config.sops.placeholder.quiClientSecret}
          '';
        };

        services.my.qui = {
          zfs = true;
          port = 7476;
          domain = "qui.lab.keyruu.de";
          title = "qui";
          description = "Manage torrents in qBittorrent.";
          oidc = {
            enable = true;
            redirectUris = [ "https://${my.domain}/api/auth/oidc/callback" ];
            requirePkce = true;
          };
          monitor.healthPath = "/health";
          proxy.enable = true;
          backup.enable = true;
          stack = {
            enable = true;
            user = {
              enable = true;
              uid = 2996;
              gid = 2996;
            };
            directories = [
              {
                # config.toml holds the key that encrypts the qBittorrent password in qui.db
                path = "config";
                mode = "0700";
              }
            ];
            security = {
              enable = true;
              memoryLimit = "1g";
              pidsLimit = 256;
            };

            containers.qui = {
              containerConfig = {
                image = "ghcr.io/autobrr/qui:v1.41.0";
                user = "${toString my.stack.user.uid}:${toString my.stack.user.gid}";
                environments = {
                  TZ = "Europe/Berlin";
                  QUI__LOG_LEVEL = "INFO";
                  QUI__CHECK_FOR_UPDATES = "false";
                  QUI__DISABLE_SELF_UPDATE = "true";
                  QUI__OIDC_ENABLED = "true";
                  QUI__OIDC_ISSUER = "https://id.peeraten.net";
                  QUI__OIDC_CLIENT_ID = "qui";
                  QUI__OIDC_REDIRECT_URL = "https://${my.domain}/api/auth/oidc/callback";
                  QUI__OIDC_DISABLE_BUILT_IN_LOGIN = "true";
                };
                environmentFiles = [ config.sops.templates."qui.env".path ];
                volumes = [ "${my.stack.path}/config:/config" ];
                # shares qBittorrent's netns: reach it at http://localhost:8080
                networks = [ "media-gluetun.container" ];
              };
              unitConfig = {
                After = [ "media-gluetun.service" ];
                Requires = [ "media-gluetun.service" ];
              };
            };
          };
        };

        virtualisation.quadlet.containers.media-gluetun.containerConfig.publishPorts = [
          "127.0.0.1:${toString my.port}:7476"
        ];
      };
  };
}
