{ ... }:
{
  den.aspects.services.radicale = {
    nixos = { config, ... }:
      let
        my = config.services.my.radicale;
        domain = "calendar.peeraten.net";
      in
      {
        sops.secrets.radicaleUsers = {
          mode = "0440";
          owner = "radicale";
          group = "radicale";
        };

        environment.etc."stacks/radicale/config/config".text = # ini
          ''
            [server]
            hosts = 0.0.0.0:${toString my.port}

            [auth]
            type = htpasswd
            htpasswd_filename = /config/users
            htpasswd_encryption = bcrypt

            [storage]
            filesystem_folder = /data/collections
          '';

        services.my.radicale = {
          enable = true;
          port = 5232;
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
              uid = 2999;
              gid = 2999;
            };
            directories = [
              {
                path = "data";
                mode = "0750";
                owner = "radicale";
                group = "radicale";
              }
              {
                path = "config";
                mode = "0750";
                owner = "radicale";
                group = "radicale";
              }
            ];
            security = {
              enable = true;
              # Local estimates: a 2000-event import peaked at 60 MB and 10 pids.
              memoryLimit = "512m";
              pidsLimit = 128;
            };

            containers = {
              radicale = {
                containerConfig = {
                  # update: changelog=tomsquest/docker-radicale
                  image = "docker.io/tomsquest/docker-radicale:3.9.4.0";
                  # The image's radicale user. Skips the root entrypoint, which
                  # would need capabilities to chown /data and drop to this uid.
                  user = "${toString my.stack.user.uid}:${toString my.stack.user.gid}";
                  # Everything it writes, temp files included, is under /data.
                  readOnlyTmpfs = false;
                  publishPorts = [
                    "127.0.0.1:${toString my.port}:5232"
                    "${config.services.mesh.ip}:${toString my.port}:5232"
                  ];
                  volumes = [
                    "${my.stack.path}/data:/data"
                    "${my.stack.path}/config/config:/config/config:ro"
                    "${config.sops.secrets.radicaleUsers.path}:/config/users:ro"
                  ];
                };
                unitConfig = {
                  X-RestartTrigger = [
                    "${config.environment.etc."stacks/radicale/config/config".source}"
                  ];
                };
              };
            };
          };
        };
      };
  };
}
