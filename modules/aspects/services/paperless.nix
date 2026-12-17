{ ... }:
{
  den.aspects.services.paperless = {
    nixos =
      { config, ... }:
      let
        my = config.services.my.paperless;
        provider = provider_id: name: server_url: {
          inherit provider_id name;
          client_id = "paperless";
          secret = config.sops.placeholder.paperlessClientSecret;
          settings = {
            inherit server_url;
            token_auth_method = "client_secret_basic";
          };
        };
      in
      {
        sops.secrets = {
          paperlessSecretKey = { };
          paperlessUsername = { };
          paperlessPassword = { };
          paperlessClientSecret = { };
        };

        sops.templates."paperless.env" = {
          restartUnits = [ "paperless-webserver.service" ];
          content = # sh
            ''
              PAPERLESS_SECRET_KEY=${config.sops.placeholder.paperlessSecretKey}
              PAPERLESS_ADMIN_USER=${config.sops.placeholder.paperlessUsername}
              PAPERLESS_ADMIN_PASSWORD=${config.sops.placeholder.paperlessPassword}
              PAPERLESS_SOCIALACCOUNT_PROVIDERS=${
                builtins.toJSON {
                  openid_connect = {
                    SCOPE = [
                      "openid"
                      "profile"
                      "email"
                    ];
                    OAUTH_PKCE_ENABLED = true;
                    APPS = [
                      (provider "authelia" "Authelia" "https://auth.peeraten.net")
                      (provider "pocketid" "Pocket ID" "https://id.peeraten.net")
                    ];
                  };
                }
              }
            '';
        };

        systemd.tmpfiles.rules = [
          "A+ /main/documents/consume - - - - default:user:paperless:rwx,default:mask::rwx"
        ];

        services.my.paperless = {
          title = "Paperless";
          description = "Document archive";
          zfs = true;
          port = 8000;
          domain = "paperless.lab.keyruu.de";
          dashboard = {
            enable = true;
            groups = [ "paperless_users" ];
          };
          oidc = {
            enable = true;
            # pbkdf2 hash of sops.paperlessClientSecret
            clientSecret = "$pbkdf2-sha512$310000$8Ae87YeR85fdzSb383vraQ$tn7EEPTtuqLfFkYCz9Ob66PPyaDhq.ePyQlE/tU390Y4YTVtweYrWZ5AZRtMWLoiTaDPoMJF1Yny0fcWPpPxdw";
            redirectUris = [
              "https://${my.domain}/accounts/oidc/authelia/login/callback/"
              "https://${my.domain}/accounts/oidc/pocketid/login/callback/"
            ];
            requirePkce = true;
            # pkceChallengeMethod defaults to "S256"
          };
          monitor.conditions = [ "[STATUS] == 403" ];
          proxy = {
            enable = true;
            whitelist.enable = true;
          };
          backup.enable = true;
          stack = {
            enable = true;
            user = {
              enable = true;
              name = "paperless";
              uid = 1006;
              group = "paperless";
              gid = 1006;
            };
            directories = [
              "data"
              {
                path = "redisdata";
                mode = "0750";
                owner = "999";
                group = "999";
              }
            ];
            network.enable = true;
            security.enable = true;

            containers = {
              broker = {
                containerConfig = {
                  image = "docker.io/valkey/valkey:9-alpine";
                  volumes = [
                    "${my.stack.path}/redisdata:/data"
                  ];
                  networkAliases = [ "broker" ];
                  addCapabilities = [
                    "DAC_OVERRIDE"
                    "SETUID"
                    "SETGID"
                    "SETPCAP"
                  ];
                };
                security = {
                  noNewPrivileges = false;
                  readOnlyRootFilesystem = false;
                };
              };

              webserver = {
                containerConfig = {
                  image = "ghcr.io/paperless-ngx/paperless-ngx:3.6.1";
                  publishPorts = [ "127.0.0.1:${toString my.port}:8000" ];
                  volumes = [
                    "${my.stack.path}/data:/usr/src/paperless/data"
                    "/main/documents/media:/usr/src/paperless/media"
                    "/main/documents/export:/usr/src/paperless/export"
                    "/main/documents/consume:/usr/src/paperless/consume"
                  ];
                  environments = {
                    PAPERLESS_REDIS = "redis://paperless-broker:6379";
                    PAPERLESS_URL = "https://${my.domain}";
                    PAPERLESS_OCR_LANGUAGE = "deu";
                    PAPERLESS_TIME_ZONE = "Europe/Berlin";
                    PAPERLESS_CONSUMER_POLLING_INTERVAL = "10";
                    PAPERLESS_FILENAME_FORMAT = "{{ created_year }}/{{ correspondent }}/{{ title }}";
                    PAPERLESS_APPS = "allauth.socialaccount.providers.openid_connect";
                    PAPERLESS_DISABLE_REGULAR_LOGIN = "true";
                    # Link Pocket ID from an existing session instead of creating a second account.
                    PAPERLESS_REDIRECT_LOGIN_TO_SSO = "false";
                    PAPERLESS_SOCIALACCOUNT_ALLOW_SIGNUPS = "false";
                    USERMAP_UID = toString my.stack.user.uid;
                    USERMAP_GID = toString my.stack.user.gid;
                  };
                  environmentFiles = [ config.sops.templates."paperless.env".path ];
                  networkAliases = [ "webserver" ];
                  addCapabilities = [
                    "SETUID"
                    "SETGID"
                    "CHOWN"
                    "FOWNER"
                  ];
                };
                dependsOn = [ "broker" ];
                security.readOnlyRootFilesystem = false;
              };
            };
          };
        };
      };
  };
}
