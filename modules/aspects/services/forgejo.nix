{ ... }:
{
  den.aspects.services.forgejo = {
    nixos = { config, pkgs, ... }:
      let
        my = config.services.my.forgejo;
        domain = "git.keyruu.de";
        meshIp = config.services.mesh.ip;
        anubisPolicy = pkgs.writeText "forgejo-anubis-policy.yaml" ''
          bots:
            # Machine clients cannot solve challenges; Forgejo still enforces access controls.
            - name: forgejo-api
              path_regex: '^/api/'
              action: ALLOW
            - name: forgejo-git-http
              path_regex: '^/[^/]+/[^/]+/(info/(refs|lfs(/.*)?)|git-(upload|receive)-pack)$'
              action: ALLOW
            - import: (data)/meta/default-config.yaml
        '';
      in
      {
        sops.secrets = {
          forgejoLfsJwtSecret = { };
          forgejoInternalToken = { };
          forgejoJwtSecret = { };
          resendApiKey = { };  # referenced in app.ini template
        };

        sops.templates."forgejo.ini" = {
          restartUnits = [ "forgejo-server.service" ];
          owner = "git";
          group = "git";
          content = # ini
            ''
              APP_NAME = Forgejo
              RUN_MODE = prod
              APP_SLOGAN = This code is shitty because I wrote it!
              RUN_USER = git
              WORK_PATH = /data/gitea

              [repository]
              ROOT = /data/git/repositories

              [repository.local]
              LOCAL_COPY_PATH = /data/gitea/tmp/local-repo

              [repository.upload]
              TEMP_PATH = /data/gitea/uploads

              [server]
              APP_DATA_PATH = /data/gitea
              DOMAIN = ${domain}
              SSH_DOMAIN = git.lab.keyruu.de
              HTTP_PORT = 3000
              ROOT_URL = https://${domain}/
              DISABLE_SSH = false
              SSH_PORT = 222
              SSH_LISTEN_PORT = 2222
              LFS_START_SERVER = true
              LFS_JWT_SECRET = ${config.sops.placeholder.forgejoLfsJwtSecret}
              OFFLINE_MODE = true

              [database]
              PATH = /data/gitea/gitea.db
              DB_TYPE = sqlite3
              HOST = localhost:3306
              NAME = gitea
              USER = root
              PASSWD =
              LOG_SQL = false
              SCHEMA =
              SSL_MODE = disable

              [indexer]
              ISSUE_INDEXER_PATH = /data/gitea/indexers/issues.bleve

              [session]
              PROVIDER_CONFIG = /data/gitea/sessions
              PROVIDER = file

              [picture]
              AVATAR_UPLOAD_PATH = /data/gitea/avatars
              REPOSITORY_AVATAR_UPLOAD_PATH = /data/gitea/repo-avatars

              [attachment]
              PATH = /data/gitea/attachments

              [log]
              MODE = file
              LEVEL = debug
              ROOT_PATH = /data/gitea/log
              FILE_NAME = forgejo.log

              [security]
              INSTALL_LOCK = true
              SECRET_KEY =
              REVERSE_PROXY_LIMIT = 1
              REVERSE_PROXY_TRUSTED_PROXIES = *
              INTERNAL_TOKEN = ${config.sops.placeholder.forgejoInternalToken}
              PASSWORD_HASH_ALGO = pbkdf2_hi

              [service]
              DISABLE_REGISTRATION = true
              REQUIRE_SIGNIN_VIEW = false
              REGISTER_EMAIL_CONFIRM = false
              ENABLE_NOTIFY_MAIL = false
              ALLOW_ONLY_EXTERNAL_REGISTRATION = false
              ENABLE_CAPTCHA = false
              DEFAULT_KEEP_EMAIL_PRIVATE = false
              DEFAULT_ALLOW_CREATE_ORGANIZATION = true
              DEFAULT_ENABLE_TIMETRACKING = true
              NO_REPLY_ADDRESS = noreply.localhost

              [lfs]
              PATH = /data/git/lfs

              [mailer]
              ENABLED        = true
              FROM           = forgejo@lab.keyruu.de
              PROTOCOL       = smtp+starttls
              SMTP_ADDR      = smtp.resend.com
              SMTP_PORT      = 587
              USER           = resend
              PASSWD         = ${config.sops.placeholder.resendApiKey}

              [openid]
              ENABLE_OPENID_SIGNIN = true
              ENABLE_OPENID_SIGNUP = true

              [cron.update_checker]
              ENABLED = true

              [repository.pull-request]
              DEFAULT_MERGE_STYLE = rebase
              DEFAULT_UPDATE_STYLE = rebase

              [repository.signing]
              DEFAULT_TRUST_MODEL = committer

              [oauth2]
              JWT_SECRET = ${config.sops.placeholder.forgejoJwtSecret}
            '';
        };

        services.my.forgejo = {
          title = "Forgejo";
          description = "Git hosting";
          port = 3004;
          inherit domain;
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
            user = {
              enable = true;
              name = "git";
              uid = 1004;
              group = "git";
              gid = 1004;
            };
            directories = [
              {
                path = "data";
                mode = "0750";
                owner = "git";
                group = "git";
              }
            ];
            network.enable = true;
            security.enable = true;

            containers = {
              server = {
                containerConfig = {
                  image = "codeberg.org/forgejo/forgejo:17.0.5";
                  publishPorts = [
                    "127.0.0.1:${toString my.port}:3000"
                    "222:2222"
                  ];
                  volumes = [
                    "${my.stack.path}/data:/data"
                    "${config.sops.templates."forgejo.ini".path}:/data/gitea/conf/app.ini:ro"
                    "/etc/localtime:/etc/localtime:ro"
                  ];
                  environments = {
                    USER_UID = "1004";
                    USER_GID = "1004";
                    # unprivileged port, so sshd doesn't need NET_BIND_SERVICE
                    SSH_LISTEN_PORT = "2222";
                  };
                  # The entrypoint rewrites passwd and sshd_config, and s6 keeps
                  # its state next to the run scripts. Podman copies the image's
                  # /etc in; `podman exec` needs `-u 1004`, not `-u git`.
                  tmpfses = [ "/etc:rw,exec,nosuid,nodev,size=16m,mode=0755" ];
                  # A new, empty data directory also needs CHOWN on first start.
                  addCapabilities = [
                    "DAC_OVERRIDE" # sshd reads its host keys below the 0750 git-owned /data
                    "KILL" # s6 (root) stops Forgejo (git) cleanly
                    "SETGID"
                    "SETUID" # su-exec and sshd switch to git
                    "SYS_CHROOT" # sshd's pre-auth sandbox
                  ];
                  networkAliases = [ "forgejo" ];
                };
                # local estimate: test peak was 77; each SSH session adds several
                security.pidsLimit = 1024;
              };
              anubis = {
                containerConfig = {
                  # update: changelog=TecharoHQ/anubis
                  image = "ghcr.io/techarohq/anubis:v1.29.1";
                  publishPorts = [
                    "${meshIp}:${toString my.port}:3000"
                  ];
                  environments = {
                    BIND = ":3000";
                    TARGET = "http://forgejo:3000";
                    REDIRECT_DOMAINS = domain;
                    JWT_RESTRICTION_HEADER = "CF-Connecting-IP";
                    POLICY_FNAME = "/etc/anubis/policy.yaml";
                  };
                  volumes = [ "${anubisPolicy}:/etc/anubis/policy.yaml:ro" ];
                  networkAliases = [ "anubis" ];
                };
                # local estimates: idle use was about 23 MB and 19 pids
                security = {
                  memoryLimit = "256m";
                  pidsLimit = 256;
                };
              };
            };
          };
        };

        services.nginx.virtualHosts = {
          "git.lab.keyruu.de" = {
            useACMEHost = "lab.keyruu.de";
            forceSSL = true;
            inherit (config.services.nginx.virtualHosts."${my.domain}") locations;
          };
        };

        networking.hosts."127.0.0.1" = [ "git.lab.keyruu.de" ];
      };
  };
}
