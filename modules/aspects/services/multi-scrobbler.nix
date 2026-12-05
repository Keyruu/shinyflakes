# Multi-scrobbler — lastfm/liblistenbrainz/spotify scrobble aggregator.
# Single-container stack on shard; joins the koito stack's network so
# the container can reach koito at http://koito:4110.
{ ... }:
{
  den.aspects.services.multi-scrobbler = {
    nixos =
      { config, ... }:
      let
        my = config.services.my.multi-scrobbler;
      in
      {
        sops.secrets = {
          multiScrobblerKoitoToken = { };
          multiScrobblerListenBrainzToken = { };
          multiScrobblerLastfmApiKey = { };
          multiScrobblerLastfmSharedSecret = { };
        };

        sops.templates."multi-scrobbler.env" = {
          restartUnits = [ "multi-scrobbler.service" ];
          content = ''
            KOITO_ID=koito
            KOITO_USER=admin
            KOITO_TOKEN=${config.sops.placeholder.multiScrobblerKoitoToken}
            KOITO_URL=http://koito:4110
            LZE_ID=listenbrainz-endpoint
            LZE_ENABLE=true
            LZE_TOKEN=${config.sops.placeholder.multiScrobblerListenBrainzToken}
            LASTFM_API_KEY=${config.sops.placeholder.multiScrobblerLastfmApiKey}
            LASTFM_SECRET=${config.sops.placeholder.multiScrobblerLastfmSharedSecret}
            SOURCE_LASTFM_ID=lastfm-source
            SOURCE_LASTFM_NAME=Last.fm
            SOURCE_LASTFM_ENABLE=true
            SOURCE_LASTFM_API_KEY=${config.sops.placeholder.multiScrobblerLastfmApiKey}
            SOURCE_LASTFM_SECRET=${config.sops.placeholder.multiScrobblerLastfmSharedSecret}
          '';
        };

        services.my.multi-scrobbler = {
          port = 9078;
          domain = "scrobble.keyruu.de";
          proxy.enable = false;
          monitor.enable = false;
          stack = {
            enable = true;
            directories = [
              # Image runs as its built-in nonroot uid 65532; PUID/PGID are not honoured.
              {
                path = "config";
                mode = "0750";
                owner = "65532";
                group = "65532";
              }
            ];

            containers.multi-scrobbler.containerConfig = {
              user = "65532:65532";
              image = "ghcr.io/foxxmd/multi-scrobbler:0.21.2";
              publishPorts = [ "127.0.0.1:${toString my.port}:9078" ];
              volumes = [ "${my.stack.path}/config:/config" ];
              environments = {
                TZ = "Europe/Berlin";
                BASE_URL = "https://${my.domain}";
              };
              environmentFiles = [ config.sops.templates."multi-scrobbler.env".path ];
              networks = [ config.virtualisation.quadlet.networks.koito.ref ];
            };
          };
        };

        services.caddy.virtualHosts."${my.domain}" = {
          extraConfig = ''
            import coraza-waf
            import cloudflare-only

            # ListenBrainz endpoint is its own bearer-token auth (LZE_TOKEN);
            # skip forward_auth so player submissions work without browser cookies.
            handle /1* {
              reverse_proxy http://127.0.0.1:${toString my.port}
            }

            handle {
              forward_auth 127.0.0.1:8010 {
                uri /api/authz/forward-auth?policy=multi_scrobbler_access
                copy_headers Remote-User Remote-Groups Remote-Name Remote-Email
              }

              reverse_proxy http://127.0.0.1:${toString my.port}
            }
          '';
        };
      };
  };
}
