{ inputs, lib, ... }:
{
  perSystem =
    {
      inputs',
      pkgs,
      self',
      system,
      ...
    }:
    lib.mkIf (system == "x86_64-linux") {
      packages.public-cache = pkgs.linkFarm "public-cache" {
        inherit (self'.packages) zellij;
        headscale = inputs.self.nixosConfigurations.shard.config.services.headscale.package;
        iets = inputs.self.nixosConfigurations.glass.config.nix.package;
        inherit (inputs'.niks3.packages) niks3;
        inherit (inputs'.chilpa.packages) chilpa;
      };
    };
}
