{ ... }:
{
  den.aspects.services.terraria = {
    nixos = { config, ... }: {
      services.my.terraria = {
        monitor = { enable = false; };
        stack = {
          enable = false;
          directories = [ "config" ];
          security.enable = false;

          containers = {
            terraria = {
              containerConfig = {
                # update: tag_regex='^terraria-(\d+)\.(\d+)\.(\d+)\.(\d+)$'
                # update: changelog=PassiveLemon/terraria-docker
                image = "docker.io/passivelemon/terraria-docker:terraria-1.4.6.1";
                publishPorts = [ "7777:7777" ];
                volumes = [
                  "/etc/stacks/terraria/config:/opt/terraria/config/"
                ];
                environments = {
                  WORLD = "wow";
                  SECURE = "0";
                };
              };
            };
          };
        };
      };
    };
  };
}
