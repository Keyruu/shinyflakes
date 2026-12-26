{ inputs, ... }:
{
  den.aspects.core.comin.nixos =
    { config, ... }:
    {
      imports = [ inputs.comin.nixosModules.comin ];
      # The module takes the package from pkgs.comin.
      nixpkgs.overlays = [ inputs.comin.overlays.default ];

      services.comin = {
        enable = true;
        hostname = config.system.name;
        fetcher = {
          type = "manifest";
          manifest = {
            url = "${config.services.comin.fetcher.manifest.cacheUrl}/releases/${config.system.name}.json";
            operation = "switch";
          };
        };
      };
    };
}
