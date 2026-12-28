{ ... }:
{
  den.aspects.services.romm.nixos =
    { config, ... }:
    let
      my = config.services.my.romm;
      library = "/main/media/ROMs";
    in
    {
      sops.secrets = {
        rommAuthSecretKey = { };
        rommDbPassword = { };
        rommDbRootPassword = { };
        rommRetroAchievementsApiKey = { };
        rommScreenScraperPassword = { };
        rommScreenScraperUser = { };
        rommSteamGridDbApiKey = { };
      };

      sops.templates = {
        "romm-app.env" = {
          restartUnits = [ "romm-app.service" ];
          content = ''
            ROMM_AUTH_SECRET_KEY=${config.sops.placeholder.rommAuthSecretKey}
            DB_PASSWD=${config.sops.placeholder.rommDbPassword}
            RETROACHIEVEMENTS_API_KEY=${config.sops.placeholder.rommRetroAchievementsApiKey}
            SCREENSCRAPER_PASSWORD=${config.sops.placeholder.rommScreenScraperPassword}
            SCREENSCRAPER_USER=${config.sops.placeholder.rommScreenScraperUser}
            STEAMGRIDDB_API_KEY=${config.sops.placeholder.rommSteamGridDbApiKey}
          '';
        };
        "romm-db.env" = {
          restartUnits = [ "romm-db.service" ];
          content = ''
            MARIADB_PASSWORD=${config.sops.placeholder.rommDbPassword}
            MARIADB_ROOT_PASSWORD=${config.sops.placeholder.rommDbRootPassword}
          '';
        };
      };

      services.my.romm = {
        title = "RomM";
        description = "Browse and play games from the ROM library.";
        zfs = true;
        port = 8380;
        domain = "romm.lab.keyruu.de";
        topology = "internal";
        proxy.enable = true;
        monitor.url = "http://127.0.0.1:${toString my.port}/api/heartbeat";
        backup.enable = true;

        stack = {
          enable = true;
          network.enable = true;
          security.enable = true;
          directories = [
            {
              path = "app";
              mode = "0750";
              owner = "1000";
              group = "1000";
            }
            {
              path = "redis";
              mode = "0750";
              owner = "1000";
              group = "1000";
            }
            {
              path = "db";
              mode = "0700";
              # mysql in the image. As root, a switch would lock out the running database.
              owner = "999";
              group = "999";
            }
          ];

          containers = {
            app = {
              dependsOn = [ "db" ];
              unitConfig.RequiresMountsFor = [ "/main/media" ];
              # The image renders its nginx configuration at startup.
              security.readOnlyRootFilesystem = false;
              containerConfig = {
                image = "docker.io/rommapp/romm:5.5.2";
                user = "1000:1000";
                publishPorts = [ "127.0.0.1:${toString my.port}:8080" ];
                volumes = [
                  "${my.stack.path}/app:/romm"
                  "${library}:/romm/library"
                  "${my.stack.path}/redis:/redis-data"
                ];
                environments = {
                  DB_HOST = "db";
                  DB_NAME = "romm";
                  DB_USER = "romm";
                  ENABLE_SCHEDULED_UPDATE_LAUNCHBOX_METADATA = "true";
                  HLTB_API_ENABLED = "true";
                  LAUNCHBOX_API_ENABLED = "true";
                  ROMM_BASE_URL = "https://${my.domain}";
                  STEAM_API_ENABLED = "true";
                };
                environmentFiles = [ config.sops.templates."romm-app.env".path ];
                healthCmd = "wget -q -O /dev/null http://127.0.0.1:8080/api/heartbeat";
                healthStartPeriod = "90s";
              };
            };

            db.containerConfig = {
              image = "docker.io/library/mariadb:13.1.2";
              networkAliases = [ "db" ];
              volumes = [ "${my.stack.path}/db:/var/lib/mysql" ];
              environments = {
                MARIADB_DATABASE = "romm";
                MARIADB_USER = "romm";
              };
              environmentFiles = [ config.sops.templates."romm-db.env".path ];
              addCapabilities = [
                "CHOWN"
                "DAC_OVERRIDE"
                "FOWNER"
                "SETGID"
                "SETUID"
              ];
              healthCmd = "healthcheck.sh --connect --innodb_initialized";
              healthInterval = "5s";
              healthStartPeriod = "30s";
              notify = "healthy";
            };
          };
        };
      };
    };
}
