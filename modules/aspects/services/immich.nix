{ ... }:
{
  den.aspects.services.immich = {
    nixos =
      { config, ... }:
      let
        my = config.services.my.immich;
      in
      {
        sops.secrets = {
          immichEnv = { };
          immichClientSecret = { };
        };

        # Partial immich config, deep-merged over immich defaults. UI settings
        # for these keys become read-only.
        sops.templates."immich-config.json" = {
          restartUnits = [ "immich-server.service" ];
          content = builtins.toJSON {
            oauth = {
              enabled = true;
              issuerUrl = "https://id.peeraten.net";
              clientId = "immich";
              clientSecret = config.sops.placeholder.immichClientSecret;
              buttonText = "Login with Pocket ID";
              autoLaunch = true;
              autoRegister = false;
            };
            passwordLogin.enabled = false;
          };
        };

        services.my.immich = {
          enable = true;
          title = "Immich";
          description = "Back up photos and videos, then share them in albums.";
          zfs = true;
          port = 2283;
          domain = "immich.lab.keyruu.de";
          topology = "external";

          # Cross-cutting concern overrides — only where defaults don't fit.
          monitor.healthPath = "/api/server/ping";
          scrape = {
            enable = true;
            port = 8081;
          };
          oidc = {
            enable = true;
            # Web login, account linking and the mobile app use different callbacks.
            redirectUris = [
              "https://immich.lab.keyruu.de/auth/login"
              "https://immich.lab.keyruu.de/user-settings"
              "app.immich:///oauth-callback"
            ];
            # immich sends the secret in the token request body
            tokenEndpointAuthMethod = "client_secret_post";
          };

          proxy.enable = true;
          backup.enable = true;

          stack = {
            enable = true;
            directories = [
              {
                path = "pgdata";
                mode = "0770";
                owner = "999";
                group = "999";
              }
              {
                path = "model-cache";
                mode = "0770";
                owner = "root";
                group = "root";
              }
            ];
            network.enable = true;
            security.enable = false;

            containers = {
              server = {
                containerConfig = {
                  # update: group=immich
                  image = "ghcr.io/immich-app/immich-server:v4.0.1";
                  publishPorts = [
                    "127.0.0.1:${toString my.port}:2283"
                    "127.0.0.1:${toString my.scrape.port}:8081"
                  ];
                  volumes = [
                    "/etc/localtime:/etc/localtime:ro"
                    "/main/immich:/data"
                    "/main:/usr/src/app/extra-main"
                    "${config.sops.templates."immich-config.json".path}:/immich-config.json:ro"
                  ];
                  environments = {
                    IMMICH_CONFIG_FILE = "/immich-config.json";
                    IMMICH_TELEMETRY_INCLUDE = "all";
                    # The default, ::, makes the metrics endpoint answer 400 to everything.
                    IMMICH_HOST = "0.0.0.0";
                  };
                  environmentFiles = [ config.sops.secrets.immichEnv.path ];
                };
                dependsOn = [
                  "redis"
                  "database"
                ];
              };

              machine-learning = {
                containerConfig = {
                  # update: group=immich
                  image = "ghcr.io/immich-app/immich-machine-learning:v4.0.1";
                  volumes = [
                    "${my.stack.path}/model-cache:/cache"
                  ];
                  environmentFiles = [ config.sops.secrets.immichEnv.path ];
                };
              };

              redis = {
                containerConfig = {
                  image = "docker.io/library/redis:6.2-alpine";
                  healthCmd = "redis-cli ping || exit 1";
                  networkAliases = [ "redis" ];
                  notify = "healthy";
                };
              };

              database = {
                containerConfig = {
                  image = "ghcr.io/immich-app/postgres:14-vectorchord0.3.0-pgvectors0.2.0";
                  environmentFiles = [ config.sops.secrets.immichEnv.path ];
                  environments = {
                    POSTGRES_INITDB_ARGS = "--data-checksums";
                  };
                  securityLabelDisable = true;
                  volumes = [
                    "${my.stack.path}/pgdata:/var/lib/postgresql/data:z"
                  ];
                  networkAliases = [ "postgres" ];
                };
              };
            };
          };
        };

        # Photos live outside the stack path — declare a separate backup.
        services.restic.backupsWithDefaults."immich-photos" = {
          paths = [ "/main/immich" ];
        };
      };
  };
}
