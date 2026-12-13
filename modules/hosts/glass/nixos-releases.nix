{ ... }:
{
  den.aspects.glass.nixos =
    { config, ... }:
    let
      inherit (config.services) mesh;
      hostname = "deploy-cache.lab.keyruu.de";
      releaseDir = "/var/lib/nixos-releases";
    in
    {
      users.groups.nixos-releases = { };
      systemd.tmpfiles.rules = [
        "d ${releaseDir} 2770 root nixos-releases -"
        "d ${releaseDir}/roots 2770 root nixos-releases -"
        "d ${releaseDir}/manifests 2770 root nixos-releases -"
        "a+ ${releaseDir} - - - - u:${config.services.nginx.user}:--x"
        "a+ ${releaseDir}/manifests - - - - u:${config.services.nginx.user}:--x"
      ];
      systemd.services.forgejo-runner-nix.serviceConfig = {
        SupplementaryGroups = [ "nixos-releases" ];
        ReadWritePaths = [ releaseDir ];
      };

      networking.hosts.${mesh.ip} = [ hostname ];
      services.nginx.virtualHosts.${hostname} = {
        onlySSL = true;
        useACMEHost = "lab.keyruu.de";
        # Keep the existing wildcard listeners: a mesh-only :443 listener can
        # shadow the other vhosts Shard already reaches over this address.
        extraConfig = ''
          if ($server_addr != ${mesh.ip}) { return 403; }
          allow 10.67.0.1;
          allow ${mesh.ip};
          deny all;
        '';
        locations."~ ^/releases/([a-z0-9][a-z0-9-]*[.]json)$" = {
          alias = "${releaseDir}/manifests/$1";
          extraConfig = ''
            add_header Cache-Control "no-store" always;
          '';
        };
        locations."/".proxyPass = "http://${config.services.harmonia.cache.settings.bind}";
      };
    };
}
