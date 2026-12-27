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
          multiScrobblerListenBrainzUserToken = { };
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
            # Last.fm target: free API keys may scrobble, only reading history is Pro.
            # First start needs the interactive auth at https://scrobble.keyruu.de; the
            # session key is then cached in the config dir (currentCreds-lastfm-*.json).
            LASTFM_ID=lastfm-target
            LASTFM_NAME=Last.fm
            LASTFM_ENABLE=true
            LASTFM_API_KEY=${config.sops.placeholder.multiScrobblerLastfmApiKey}
            LASTFM_SECRET=${config.sops.placeholder.multiScrobblerLastfmSharedSecret}
            LASTFM_REDIRECT_URI=https://${my.domain}/lastfm/callback
            # ListenBrainz account as source; SOURCE_LZ_* is MS's env prefix for it.
            SOURCE_LZ_ID=listenbrainz-source
            SOURCE_LZ_NAME=ListenBrainz
            SOURCE_LZ_ENABLE=true
            SOURCE_LZ_USER=keyruu
            SOURCE_LZ_TOKEN=${config.sops.placeholder.multiScrobblerListenBrainzUserToken}
          '';
        };

        services.my.multi-scrobbler = {
          port = 9078;
          domain = "scrobble.keyruu.de";
          proxy.enable = false;
          monitor.enable = false;
          stack = {
            enable = true;
            security = {
              enable = true;
              # Local estimates: peaked at ~230 MB and 22 pids, including a 10k scrobble import.
              memoryLimit = "1g";
              pidsLimit = 128;
            };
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
              image = "ghcr.io/foxxmd/multi-scrobbler:0.21.7";
              publishPorts = [ "127.0.0.1:${toString my.port}:9078" ];
              volumes = [ "${my.stack.path}/config:/config" ];
              # State lives in /config. SQLite still needs /tmp, or large sorts
              # (e.g. database migrations) fail with "disk I/O error".
              readOnlyTmpfs = false;
              tmpfses = [ "/tmp:rw,noexec,nosuid,nodev,size=512m,mode=1777" ];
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

            # The dashboard uses the admin password in /config; player submissions use LZE_TOKEN.
            reverse_proxy http://127.0.0.1:${toString my.port}
          '';
        };
      };
  };
}
