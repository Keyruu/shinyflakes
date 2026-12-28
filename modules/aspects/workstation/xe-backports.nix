{
  den.aspects.workstation.xe-backports.nixos = {
    imports = [ ./_xe-modules.nix ];
    specialisation.stock-kernel.configuration.disabledModules = [ ./_xe-modules.nix ];
  };
}
