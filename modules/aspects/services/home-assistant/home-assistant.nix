{ den, ... }:
{
  den.aspects.services.home-assistant.default = {
    includes = [
      # Satellite services
      den.aspects.services.home-assistant.esphome
      den.aspects.services.home-assistant.matter
      den.aspects.services.home-assistant.mqtt
      den.aspects.services.home-assistant.music-assistant
      den.aspects.services.home-assistant.openthread
      den.aspects.services.home-assistant.zigbee2mqtt
      # Web search for the voice assistant
      den.aspects.services.searxng
    ];

    nixos =
      { config, pkgs, ... }:
      let
        my = config.services.my.home-assistant;
        domain = "hass.peeraten.net";
      in
      {
        boot.kernel.sysctl = {
          "net.ipv4.igmp_max_memberships" = 50;
        };

        networking.firewall = {
          allowedTCPPorts = [
            8123
            51827
          ];
          allowedUDPPorts = [ 5353 ];
        };

        services.my.home-assistant = {
          port = 8123;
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
            directories = [ "config" ];
            security = {
              enable = true;
              # Home Assistant installs packages for custom integrations into the
              # image's site-packages on every start.
              readOnlyRootFilesystem = false;
              pidsLimit = 1024;
            };
            containers.home-assistant = {
              containerConfig = {
                image = "ghcr.io/home-assistant/home-assistant:2026.12.4";
                environments = {
                  TZ = "Europe/Berlin";
                  OPENAI_BASE_URL = "https://api.mistral.ai/v1";
                };
                exposePorts = [
                  "8123"
                  "5353"
                ];
                # DHCP discovery and the Nmap tracker open raw sockets.
                addCapabilities = [ "NET_RAW" ];
                devices = [ ];
                # the default kills it after 10s, before the database is closed
                stopTimeout = 60;
                volumes = [
                  "${my.stack.path}/config:/config"
                  "/etc/localtime:/etc/localtime:ro"
                ];
                networks = [
                  "host"
                ];
              };
              # Copies, not mounts: restoring a backup empties /config and fails
              # halfway on a mounted file. After a restore, the backup's version
              # is used until the service restarts.
              serviceConfig.ExecStartPre = [
                "${pkgs.coreutils}/bin/install -m644 ${./config/configuration.yaml} ${my.stack.path}/config/configuration.yaml"
                "${pkgs.coreutils}/bin/install -Dm644 ${./config/dashboards/zuhause.yaml} ${my.stack.path}/config/dashboards/zuhause.yaml"
              ];
            };
          };
        };

        environment.etc."stacks/home-assistant/custom_sentences".source = ./config/custom_sentences;
      };
  };
}
