{ ... }:
{
  den.aspects.services.norish.nixos =
    { config, ... }:
    let
      my = config.services.my.norish;
      inherit (config.sops) templates;
    in
    {
      sops.secrets = {
        mistralKey = { };
        norishDbPassword = { };
        norishClientSecret = { };
        norishRendererToken = { };
      };
      sops.templates = {
        "norish-app.env" = {
          restartUnits = [ "norish-app.service" ];
          content = ''
            DATABASE_PASSWORD=${config.sops.placeholder.norishDbPassword}
            AI_API_KEY=${config.sops.placeholder.mistralKey}
            OIDC_CLIENT_SECRET=${config.sops.placeholder.norishClientSecret}
          '';
        };
        "norish-db.env" = {
          restartUnits = [ "norish-db.service" ];
          content = "POSTGRES_PASSWORD=${config.sops.placeholder.norishDbPassword}";
        };
        "norish-renderer.env" = {
          restartUnits = [
            "norish-app.service"
            "norish-obscura.service"
          ];
          content = "OBSCURA_CDP_TOKEN=${config.sops.placeholder.norishRendererToken}";
        };
      };

      # Keep the database socket private on the host even if Postgres changes its directory mode.
      systemd.tmpfiles.rules = [
        "d /run/norish 0700 root root -"
        "d /run/norish/postgresql 3775 70 70 -"
      ];

      services.my.norish = {
        title = "Norish";
        description = "Save recipes, plan meals and share a grocery list.";
        domain = "norish.peeraten.net";
        port = 3038;
        proxy = {
          enable = true;
          server = "nginx";
          public = true;
          cloudflareOnly = true;
          websocketPath = "/trpc";
          cert = {
            provided = false;
            host = my.domain;
          };
        };
        oidc = {
          enable = true;
          redirectUris = [ "https://${my.domain}/api/auth/callback/oidc" ];
          requirePkce = true;
          tokenEndpointAuthMethod = "client_secret_post";
        };
        monitor.url = "http://127.0.0.1:${toString my.port}/api/v1/health/live";
        backup.enable = true;
        stack = {
          enable = true;
          network.enable = true;
          security.enable = true;
          directories = [
            {
              path = "uploads";
              owner = "1000";
              group = "1000";
              mode = "0700";
            }
            {
              path = "postgres";
              owner = "70";
              group = "70";
              mode = "0700";
            }
            {
              path = "valkey";
              owner = "999";
              group = "1000";
              mode = "0700";
            }
          ];

          containers = {
            app = {
              dependsOn = [
                "db"
                "valkey"
                "obscura"
              ];
              containerConfig = {
                image = "docker.io/norishapp/norish:v0.28.0-beta";
                user = "1000:1000";
                publishPorts = [
                  "127.0.0.1:${toString my.port}:3000"
                  "${config.services.mesh.ip}:${toString my.port}:3000"
                ];
                volumes = [ "${my.stack.path}/uploads:/app/uploads" ];
                environmentFiles = [
                  templates."norish-app.env".path
                  templates."norish-renderer.env".path
                ];
                environments = {
                  AUTH_URL = "https://${my.domain}";
                  PASSWORD_AUTH_ENABLED = "false";
                  OIDC_NAME = "Pocket ID";
                  OIDC_ISSUER = "https://id.peeraten.net";
                  OIDC_CLIENT_ID = my.oidc.clientId;
                  DATABASE_HOST = "norish-db";
                  DATABASE_USER = "norish";
                  DATABASE = "norish";
                  VALKEY_URL = "valkey://norish-valkey:6379";
                  OBSCURA_ENDPOINT = "ws://norish-obscura:9222";
                  # Norish seeds these settings on first boot; subsequent changes go through its admin UI.
                  AI_ENABLED = "true";
                  AI_PROVIDER = "generic-openai";
                  AI_ENDPOINT = "https://api.mistral.ai/v1";
                  AI_MODEL = "mistral-small-latest";
                  VIDEO_PARSING_ENABLED = "true";
                  TRANSCRIPTION_PROVIDER = "mistral";
                  TRANSCRIPTION_MODEL = "voxtral-mini-latest";
                };
              };
            };
            db.containerConfig = {
              image = "docker.io/library/postgres:17-alpine";
              user = "70:70";
              volumes = [
                "${my.stack.path}/postgres:/var/lib/postgresql/data"
                "/run/norish/postgresql:/var/run/postgresql"
              ];
              environments = {
                POSTGRES_DB = "norish";
                POSTGRES_USER = "norish";
              };
              environmentFiles = [ templates."norish-db.env".path ];
              healthCmd = "pg_isready -h 127.0.0.1 -U norish -d norish";
              healthInterval = "5s";
              notify = "healthy";
            };
            valkey.containerConfig = {
              image = "docker.io/valkey/valkey:9-alpine";
              user = "999:1000";
              volumes = [ "${my.stack.path}/valkey:/data" ];
              healthCmd = "valkey-cli ping";
              healthInterval = "5s";
              notify = "healthy";
            };
            obscura.containerConfig = {
              image = "docker.io/norishapp/obscura:0.2.7-norish.1";
              user = "65532:65532";
              environmentFiles = [ templates."norish-renderer.env".path ];
            };
          };
        };
      };
    };
}
