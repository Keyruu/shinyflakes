{ ... }:
{
  den.aspects.server.nginx = {
    nixos = { config, lib, ... }: {
      security.acme = {
        acceptTerms = true;
        defaults.email = "me@keyruu.de";
      };

      services.nginx = {
        enable = true;
        recommendedGzipSettings = true;
        recommendedOptimisation = true;
        recommendedProxySettings = true;
        recommendedTlsSettings = true;
        # Only local resolvers: gixy rejects public ones (cache poisoning).
        resolver.addresses = lib.filter (
          ns: lib.any (prefix: lib.hasPrefix prefix ns) [ "10." "192.168." "127." "::1" "fd" ]
        ) config.networking.nameservers;
      };

      networking.firewall.allowedTCPPorts = [
        80
        443
      ];

      users.users.nginx.extraGroups = [ "acme" ];

      services.nginx.clientMaxBodySize = "5000M";
    };
  };
}
