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
      # Keep the images of all Quadlet containers, running or not: pruning while
      # a deploy or backup has them stopped means downloading them again.
      systemd.services.podman-prune.serviceConfig.ExecStart =
        let
          prune = pkgs.writeShellApplication {
            name = "podman-prune-images";
            runtimeInputs = [
              config.virtualisation.podman.package
              pkgs.gnused
            ];
            text = ''
              shopt -s nullglob
              declare -A keep
              for unit in "''${QUADLET_DIR:-/etc/containers/systemd}"/*.container; do
                ref=$(sed -n 's/^Image=//p' "$unit")
                id=$(podman image inspect --format '{{.Id}}' "$ref" 2>/dev/null) || continue
                keep[$id]=1
              done

              # Without --force, podman refuses to remove images in use.
              podman images --no-trunc --format '{{.ID}} {{.Repository}}:{{.Tag}}' | while read -r id name; do
                id=''${id#sha256:}
                [ -z "''${keep[$id]:-}" ] || continue
                case $name in *'<none>'*) name=$id ;; esac
                podman image rm "$name" || true
              done
            '';
          };
        in
        lib.mkForce [ (lib.getExe prune) ];
    };
  };
}
