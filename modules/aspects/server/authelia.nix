{ ... }:
{
  den.aspects.server.authelia = {
    nixos =
      {
        config,
        lib,
        pkgs,
        ...
      }:
      let
        instance = config.services.authelia.instances.main;
        seed = config.sops.templates."authelia-users-seed.yml";
        live = "/var/lib/authelia-main/users.yml";

        # users.yml = declarative seed (identity, groups, email) merged with live state
        mergeUsers = pkgs.writeShellApplication {
          name = "authelia-merge-users";
          runtimeInputs = [
            pkgs.yq-go
            pkgs.coreutils
          ];
          text = ''
            if [ -f ${live} ]; then
              # shellcheck disable=SC2016 # $state is yq syntax, not shell
              yq eval-all '
                (select(fileIndex==1).users // {}) as $state
                | select(fileIndex==0)
                | .users |= with_entries(.value.password = ($state[.key].password // .value.password))
              ' ${seed.path} ${live} > ${live}.new
              mv ${live}.new ${live}
            else
              cp ${seed.path} ${live}
            fi
            chmod 600 ${live}
          '';
        };
      in
      {
        sops.secrets = {
          autheliaJwtSecret.owner = instance.user;
          autheliaSessionSecret.owner = instance.user;
          autheliaStorageKey.owner = instance.user;
          resendApiKey.owner = instance.user;
        };

        services = {
          authelia.instances.main = {
            enable = true;
            secrets = {
              jwtSecretFile = config.sops.secrets.autheliaJwtSecret.path;
              sessionSecretFile = config.sops.secrets.autheliaSessionSecret.path;
              storageEncryptionKeyFile = config.sops.secrets.autheliaStorageKey.path;
            };
            environmentVariables = {
              AUTHELIA_NOTIFIER_SMTP_PASSWORD_FILE = config.sops.secrets.resendApiKey.path;
            };
            settings = {
              server.address = "tcp://127.0.0.1:8010";

              authentication_backend.file = {
                path = live;
                watch = true;
                password.algorithm = "argon2";
              };

              access_control.default_policy = "one_factor";

              session.cookies = [
                {
                  domain = "peeraten.net";
                  authelia_url = "https://auth.peeraten.net";
                }
                {
                  domain = "keyruu.de";
                  authelia_url = "https://auth.keyruu.de";
                }
              ];

              storage.local.path = "/var/lib/authelia-main/db.sqlite3";

              notifier.smtp = {
                address = "submission://smtp.resend.com:587";
                username = "resend";
                sender = "Authelia <auth@lab.keyruu.de>";
              };
            };
          };

          caddy.virtualHosts."auth.peeraten.net".extraConfig = ''
            import coraza-waf
            import cloudflare-only

            reverse_proxy 127.0.0.1:8010
          '';
          caddy.virtualHosts."auth.keyruu.de".extraConfig = ''
            import coraza-waf

            reverse_proxy 127.0.0.1:8010
          '';

          restic.backupsWithDefaults = {
            authelia = {
              paths = [ "/var/lib/authelia-main" ];
            };
          };
        };

        systemd.services.authelia-main.serviceConfig.ExecStartPre = [ (lib.getExe mergeUsers) ];
      };
  };
}
