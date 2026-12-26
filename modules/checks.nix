{ lib, self, ... }:
{
  # nixbot builds `checks`: one attribute per host toplevel, so it rebuilds
  # and reports only the hosts whose closure changed. powder needs the
  # private Aikido installer seed (docs/install-nixos.md), which CI lacks.
  perSystem =
    { system, ... }:
    {
      checks = lib.mapAttrs (_: host: host.config.system.build.toplevel) (
        lib.filterAttrs (
          name: host: name != "powder" && host.pkgs.stdenv.hostPlatform.system == system
        ) self.nixosConfigurations
      );
    };
}
