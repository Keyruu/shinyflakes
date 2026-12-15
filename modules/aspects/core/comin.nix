{ den, inputs, ... }:
let
  cacheIp = den.people.lucas.devices.glass.ip;
  cacheHost = "deploy-cache.lab.keyruu.de";
  cacheUrl = "https://${cacheHost}";
in
{
  den.aspects.core.comin.nixos =
    { config, ... }:
    {
      imports = [ inputs.comin.nixosModules.comin ];

      networking.hosts = {
        ${cacheIp} = [ cacheHost ];
        # Nix queries IPv6 separately; otherwise the public wildcard sends it to Cloudflare.
        "::ffff:${cacheIp}" = [ cacheHost ];
      };

      services.comin = {
        enable = true;
        hostname = config.networking.hostName;
        manifest = {
          inherit cacheUrl;
          url = "${cacheUrl}/releases/${config.services.comin.hostname}.json";
          operation = "switch";
        };
      };
    };
}
