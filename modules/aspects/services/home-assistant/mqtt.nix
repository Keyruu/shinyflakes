{ ... }:
{
  den.aspects.services.home-assistant.mqtt = {
    nixos = { config, ... }:
      let
        stackPath = "/etc/stacks/mqtt/data";
      in
      {
        sops = {
          secrets = {
            mqttPasswordFile = {
              owner = "mosquitto";
              group = "mosquitto";
            };
          };
          templates."mqtt.conf" = {
            restartUnits = [ "mqtt.service" ];
            content = # yaml
              ''
                allow_anonymous false
                listener 1883
                listener 9001
                protocol websockets
                persistence true
                password_file /mosquitto/config/pwfile
                persistence_file mosquitto.db
                persistence_location /mosquitto/data/
              '';
          };
        };

        services.my.mqtt = {
        monitor = { enable = false; };
          enable = true;
          port = 1883;
          backup.enable = true;
          stack = {
            enable = true;
            network.enable = true;
            user = {
              enable = true;
              name = "mosquitto";
              group = "mosquitto";
              uid = 1883;
              gid = 1883;
            };
            directories = [ "data" ];
            security.enable = false;
            containers.mqtt = {
              containerConfig = {
                image = "docker.io/eclipse-mosquitto:2.0.23";
                publishPorts = [
                  "127.0.0.1:1883:1883"
                  "192.168.100.7:1883:1883"
                ];
                volumes = [
                  # The image declares VOLUME /mosquitto/data. Mounting only
                  # /mosquitto leaves mosquitto.db in an anonymous volume that
                  # podman deletes whenever the container stops.
                  "${stackPath}:/mosquitto/data"
                  "${config.sops.templates."mqtt.conf".path}:/mosquitto/config/mqtt.conf:ro"
                  "${config.sops.secrets.mqttPasswordFile.path}:/mosquitto/config/pwfile:ro"
                ];
                exec = "mosquitto -c /mosquitto/config/mqtt.conf";
                networkAliases = [ "mqtt" ];
              };
            };
          };
        };
      };
  };
}
