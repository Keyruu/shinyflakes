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
      packages.public-cache =
        let
          kernel = inputs.self.nixosConfigurations.powder.config.boot.kernelPackages.kernel;
        in
        pkgs.linkFarm "public-cache" {
          inherit (self'.packages) zellij;
          inherit (pkgs) bambu-studio;
          headscale = inputs.self.nixosConfigurations.shard.config.services.headscale.package;
          iets = inputs.self.nixosConfigurations.glass.config.nix.package;
          inherit (inputs'.niks3.packages) niks3;
          inherit (inputs'.nixcord.packages) discord-phoenix-sunbird;
          powder-kernel = kernel.out;
          powder-kernel-modules = kernel.modules;
        };
    };
}
