{ ... }:
{
  den.aspects.services.shelfmark = {
    nixos =
      { config, ... }:
      let
        my = config.services.my.shelfmark;
        calibre = config.services.my.calibre-web.stack;
        domain = "shelfmark.port.peeraten.net";
      in
      {
        sops.secrets.shelfmarkClientSecret = { };

        sops.templates."shelfmark.env" = {
          restartUnits = [ "shelfmark.service" ];
          content = ''
            OIDC_CLIENT_SECRET=${config.sops.placeholder.shelfmarkClientSecret}
          '';
        };

        services.my.shelfmark = {
          zfs = true;
          title = "Shelfmark";
          description = "Find books and add them to the shared library.";
          port = 8084;
          inherit domain;
          monitor.healthPath = "/api/health";
          oidc = {
            enable = true;
            redirectUris = [ "https://${domain}/api/auth/oidc/callback" ];
            # The admin group grants the admin role in Shelfmark.
            scopes = [
              "openid"
              "email"
              "profile"
              "groups"
            ];
            requirePkce = true;
            tokenEndpointAuthMethod = "client_secret_basic";
          };
          proxy = {
            enable = true;
            cert.host = "port.peeraten.net";
          };
          backup = {
            enable = true;
            # Skip unfinished downloads in tmp.
            paths = [ "${my.stack.path}/config" ];
          };
          stack = {
            enable = true;
            security.enable = true;
            directories =
              map
                (path: {
                  inherit path;
                  mode = "0750";
                  owner = calibre.user.name;
                  group = "books";
                })
                [
                  "config"
                  "tmp"
                ];

            containers.shelfmark = {
              containerConfig = {
                image = "ghcr.io/calibrain/shelfmark:v1.9.1";
                # Same account as Calibre-Web, so it can import and delete the files.
                user = "${toString calibre.user.uid}:${toString config.users.groups.books.gid}";
                # qBittorrent writes downloads as root:root with umask 007.
                addGroups = [ "0" ];
                # Shares the VPN netns: Prowlarr is localhost:9696, qBittorrent :8080, SABnzbd :8085.
                networks = [ "media-gluetun.container" ];
                volumes = [
                  "${my.stack.path}/config:/config"
                  "${my.stack.path}/tmp:/tmp/shelfmark"
                  "${calibre.path}/ingest:/books"
                  # Same path as in the download clients.
                  "/main/media/downloads:/data/downloads:ro"
                ];
                environments = {
                  TZ = "Europe/Berlin";
                  # The journal has the logs, and /var/log is read-only.
                  ENABLE_LOGGING = "false";
                  SESSION_COOKIE_SECURE = "true";
                  AUTH_METHOD = "oidc";
                  DISABLE_LOCAL_AUTH = "true";
                  OIDC_DISCOVERY_URL = "https://id.peeraten.net/.well-known/openid-configuration";
                  OIDC_CLIENT_ID = my.oidc.clientId;
                  OIDC_ADMIN_GROUP = "admin";
                  OIDC_BUTTON_LABEL = "Pocket ID";
                };
                environmentFiles = [ config.sops.templates."shelfmark.env".path ];
                healthCmd = "curl -fsS http://localhost:8084/api/health";
                healthStartPeriod = "90s";
              };
              unitConfig = {
                After = [ "media-gluetun.service" ];
                Requires = [ "media-gluetun.service" ];
              };
            };
          };
        };

        virtualisation.quadlet.containers.media-gluetun.containerConfig.publishPorts = [
          "127.0.0.1:${toString my.port}:8084"
        ];

        # Release searches can take up to five minutes.
        services.nginx.virtualHosts.${domain}.locations."/".extraConfig = ''
          proxy_read_timeout 330s;
        '';
      };
  };
}
