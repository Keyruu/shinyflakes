{ ... }:
{
  den.aspects.services.media.seerr = {
    nixos =
      {
        config,
        pkgs,
        lib,
        ...
      }:
      let
        my = config.services.my.seerr;
        settings = "${my.stack.path}/config/settings.json";

        # jq * is a deep merge: objects merge recursively, arrays/scalars are replaced.
        mergeSettings = pkgs.writeShellApplication {
          name = "seerr-merge-settings";
          runtimeInputs = [
            pkgs.jq
            pkgs.coreutils
          ];
          text = ''
            # first boot: seerr creates settings.json during setup, merge applies on next restart
            [ -f ${settings} ] || exit 0
            # root writes in a directory the container controls: a symlink planted here
            # would let it read, overwrite and take ownership of host files
            if [ -L ${settings} ]; then
              echo "${settings} is a symlink, refusing to merge" >&2
              exit 1
            fi
            rm -f ${settings}.new
            jq -s '.[0] * .[1]' ${settings} ${
              config.sops.templates."seerr-settings.json".path
            } > ${settings}.new
            # ExecStartPre runs as root; seerr (node, uid 1000) must keep write access
            chown --reference=${settings} ${settings}.new
            mv ${settings}.new ${settings}
          '';
        };
      in
      {
        sops.secrets = {
          seerrClientSecret = { };
          seerrGotifyToken = { };
          jellyfinKey = { };
          sonarrKey = { };
          radarrKey = { };
        };

        sops.templates."seerr-settings.json" = {
          restartUnits = [ "seerr.service" ];
          content = builtins.toJSON {
            main = {
              oidcLogin = true;
              localLogin = false;
              mediaServerLogin = false;
              applicationTitle = "Requests";
              applicationUrl = "https://requests.peeraten.net";
            };
            network.trustProxy = true;
            oidc.providers = [
              {
                slug = "pocketid";
                name = "Pocket ID";
                issuerUrl = "https://id.peeraten.net";
                clientId = "seerr";
                clientSecret = config.sops.placeholder.seerrClientSecret;
                newUserLogin = false;
              }
            ];
            jellyfin = {
              ip = config.services.mesh.ip;
              port = 8096;
              useSsl = false;
              externalHostname = "https://tv.peeraten.net";
              apiKey = config.sops.placeholder.jellyfinKey;
            };
            sonarr = [
              {
                id = 0;
                name = "Sonarr";
                hostname = "localhost";
                port = 8989;
                apiKey = config.sops.placeholder.sonarrKey;
                useSsl = false;
                baseUrl = "";
                externalUrl = "https://sonarr.lab.keyruu.de";
                activeProfileId = 9;
                activeProfileName = "WEB (1080p-2160p)";
                activeDirectory = "/data/Series";
                animeSeriesType = "anime";
                activeAnimeProfileId = 7;
                activeAnimeProfileName = "Remux-1080p - Anime";
                activeAnimeDirectory = "/data/Anime";
                tags = [ ];
                animeTags = [ ];
                is4k = false;
                isDefault = true;
                enableSeasonFolders = false;
                syncEnabled = true;
                preventSearch = false;
                tagRequests = true;
                monitorNewItems = "all";
              }
            ];
            radarr = [
              {
                id = 0;
                name = "Radarr";
                hostname = "localhost";
                port = 7878;
                apiKey = config.sops.placeholder.radarrKey;
                useSsl = false;
                activeProfileId = 9;
                activeProfileName = "SQP-1 (1080p-2160p)";
                externalUrl = "https://radarr.lab.keyruu.de";
                activeDirectory = "/data/Movies";
                is4k = false;
                minimumAvailability = "released";
                tags = [ ];
                isDefault = true;
                syncEnabled = true;
                preventSearch = false;
                tagRequests = true;
              }
            ];
            notifications.agents.gotify = {
              enabled = true;
              types = 4062;
              options = {
                url = "https://notify.keyruu.de";
                token = config.sops.placeholder.seerrGotifyToken;
                priority = 0;
                locale = "en";
              };
            };
          };
        };

        services.my.seerr =
          let
            domain = "requests.peeraten.net";
          in
          {
            zfs = true;
            port = 5055;
            inherit domain;
            title = "Seerr";
            description = "Request movies and TV shows for Jellyfin.";
            oidc = {
              enable = true;
              redirectUris = [
                "https://${domain}/login"
                "https://${domain}/profile/settings/linked-accounts"
              ];
              scopes = [
                "openid"
                "email"
                "profile"
                "groups"
              ];
              tokenEndpointAuthMethod = "client_secret_post";
            };
            proxy = {
              enable = true;
              cert = {
                provided = false;
                host = domain;
              };
            };
            backup.enable = true;
            stack = {
              enable = true;
              # image runs as node (uid 1000)
              directories = [
                {
                  path = "config";
                  # settings.json holds API keys and is written world-readable
                  mode = "0700";
                  owner = "1000";
                  group = "1000";
                }
              ];
              security = {
                enable = true;
                memoryLimit = "1g";
                pidsLimit = 128;
              };

              containers.seerr = {
                containerConfig = {
                  # digest-pinned: preview-new-oidc is a moving tag (OIDC not in stable yet)
                  image = "ghcr.io/seerr-team/seerr:preview-new-oidc@sha256:2b714a6d17590b554d388d70adc6c4ea6507d9367c23eb42e4319693b55aa054";
                  runInit = true;
                  environments = {
                    TZ = "Europe/Berlin";
                  };
                  volumes = [ "${my.stack.path}/config:/app/config" ];
                  # read-only root: Next.js caches optimized images here; the rest goes to config or /tmp
                  tmpfses = [ "/app/.next/cache:rw,size=256m,mode=0700,U" ];
                  networks = [ "media-gluetun.container" ];
                  healthCmd = "wget --no-verbose --tries=1 --spider http://localhost:5055/api/v1/settings/public || exit 1";
                  healthStartPeriod = "20s";
                  healthTimeout = "3s";
                  healthInterval = "15s";
                  healthRetries = 3;
                };
                unitConfig = {
                  After = [ "media-gluetun.service" ];
                  Requires = [ "media-gluetun.service" ];
                };
                serviceConfig.ExecStartPre = [ (lib.getExe mergeSettings) ];
              };
            };
          };

        virtualisation.quadlet.containers.media-gluetun.containerConfig = {
          # ports live on the netns owner; mesh publish is what shard's proxy targets
          publishPorts = [
            "127.0.0.1:${toString my.port}:5055"
            "${config.services.mesh.ip}:${toString my.port}:5055"
          ];
          # let netns containers reach mesh-published services (seerr → jellyfin)
          # without leaving through the VPN
          environments.FIREWALL_OUTBOUND_SUBNETS = config.services.mesh.subnet;
        };
      };
  };
}
