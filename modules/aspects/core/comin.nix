{ inputs, ... }:
{
  den.aspects.core.comin.nixos =
    { config, ... }:
    {
      imports = [ inputs.comin.nixosModules.comin ];

      services.comin = {
        enable = true;
        hostname = config.system.name;
        manifest = {
          url = "${config.services.comin.manifest.cacheUrl}/releases/${config.system.name}.json";
          operation = "switch";
        };
      };
    };
}
