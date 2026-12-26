{ ... }:
{
  den.aspects.glass.nixos =
    { config, ... }:
    let
      inherit (config.services) mesh tailscale;
      hostname = "deploy-cache.lab.keyruu.de";
      port = 7443;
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
      # Servers reach this over the mesh, workstations over the tailnet; the
      # firewall rules below keep it off every other interface.
      services.nginx.virtualHosts."${hostname}:${toString port}" = {
        serverName = hostname;
        onlySSL = true;
        useACMEHost = "lab.keyruu.de";
        listen = [
          {
            addr = "0.0.0.0";
            inherit port;
            ssl = true;
          }
        ];
        locations."~ ^/releases/([a-z0-9][a-z0-9-]*[.]json)$" = {
          alias = "${releaseDir}/manifests/$1";
          extraConfig = ''
            add_header Cache-Control "no-store" always;
          '';
        };
        locations."/".proxyPass = "http://${config.services.harmonia.cache.settings.bind}";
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
