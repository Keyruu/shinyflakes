{ ... }:
{
  den.aspects.glass.nixos =
    { config, ... }:
    let
      inherit (config.services) mesh tailscale;
      hostname = "deploy-cache.lab.keyruu.de";
      port = 7443;
      releaseDir = "/var/lib/nixos-releases";
      cache = {
        serverName = hostname;
        onlySSL = true;
        useACMEHost = "lab.keyruu.de";
        locations."~ ^/releases/([a-z0-9][a-z0-9-]*[.]json)$" = {
          alias = "${releaseDir}/manifests/$1";
          extraConfig = ''
            add_header Cache-Control "no-store" always;
          '';
        };
        locations."/".proxyPass = "http://${config.services.harmonia.cache.settings.bind}";
      };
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
      # Keep evaluation caching, but only pin builds with explicit release links.
      services.forgejo-runner.instances.nix.settings.runner.envs.IETS_CONFIG = "build-gc-root = false";

      systemd.services.forgejo-iets-gc = {
        description = "Expire Forgejo's unused Iets cache entries before nightly Nix GC";
        startAt = "23:30";
        serviceConfig = {
          Type = "oneshot";
          # Iets requires the cache owner's UID and systemd's private state directory.
          User = "forgejo-runner-nix";
          inherit (config.systemd.services.forgejo-runner-nix.serviceConfig) DynamicUser StateDirectory;
          ExecStart = "${config.iets.package}/bin/iets cache gc --ttl 3 --cache-dir \${STATE_DIRECTORY}/.cache/iets";
        };
      };

      systemd.services.forgejo-runner-nix.serviceConfig = {
        SupplementaryGroups = [ "nixos-releases" ];
        ReadWritePaths = [ releaseDir ];
      };

      # CI must verify releases on the existing mesh endpoint during rollout.
      services.nginx.virtualHosts.${hostname} = cache // {
        extraConfig = ''
          if ($server_addr != ${mesh.ip}) { return 403; }
          allow 10.67.0.1;
          allow ${mesh.ip};
          deny all;
        '';
      };

      services.nginx.virtualHosts."${hostname}:${toString port}" = cache // {
        listen = [
          {
            addr = "0.0.0.0";
            inherit port;
            ssl = true;
          }
        ];
      };

      networking.firewall.interfaces = {
        ${mesh.interface}.allowedTCPPorts = [ port ];
        ${tailscale.interfaceName}.allowedTCPPorts = [ port ];
      };

      # Trusted container bridges bypass the default firewall. Subnet-routed LAN
      # traffic also arrives on tailscale0, but isn't subject to tag:router ACLs.
      networking.nftables.tables.deploy-cache = {
        family = "ip";
        content = ''
          chain input {
            type filter hook input priority filter - 1; policy accept;
            tcp dport ${toString port} iifname != { "lo", "${mesh.interface}", "${tailscale.interfaceName}" } drop
            tcp dport ${toString port} iifname "${tailscale.interfaceName}" ip daddr != 100.69.0.0/24 drop
          }
        '';
      };
    };
}
