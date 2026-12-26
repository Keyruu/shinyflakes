{ inputs, ... }:
{
  den.aspects.core.podman = {
    nixos = { lib, pkgs, config, ... }: {
      imports = [
        inputs.quadlet-nix.nixosModules.quadlet
      ];

      environment.systemPackages = [
        pkgs.docker-compose
      ];

      # Must be the literal interface name: the nftables backend puts this straight
      # into an `iifname { ... }` set, where the iptables `+` wildcard never matches.
      networking.firewall.trustedInterfaces = [ "podman0" ];

      virtualisation = {
        podman = {
          enable = true;
          autoPrune = {
            enable = true;
            dates = "daily";
          };
          dockerCompat = true;
          defaultNetwork.settings = {
            # Required for container networking to be able to use names.
            dns_enabled = true;
          };
        };
        quadlet.autoEscape = true;
      };

      # Images only: `podman system prune` also deletes networks with no
      # running container, and a Quadlet network unit stays "active" after
      # its network is gone, so a stack that is down at prune time (e.g.
      # mid-deploy) can't start again. Containers run with --rm anyway.
      systemd.services.podman-prune.serviceConfig.ExecStart = lib.mkForce [
        "${lib.getExe config.virtualisation.podman.package} image prune --all --force"
      ];
    };
  };
}
