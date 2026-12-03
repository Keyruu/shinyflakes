{ inputs, ... }:
let
  overlay = final: prev: {
    zellij = final.callPackage ../packages/zellij.nix { inherit inputs; };
  };
in
{
  den.default.nixos.nixpkgs.overlays = [ overlay ];
  den.default.homeManager.nixpkgs.overlays = [ overlay ];

  perSystem = { system, ... }: {
    _module.args.pkgs = import inputs.nixpkgs {
      inherit system;
      overlays = [ overlay ];
      # packages/ builds with this pkgs instance, so its unfree gate applies here
      # and not to the host's nixpkgs config (den.batteries.unfree).
      config.allowUnfreePredicate = pkg: (pkg.pname or "") == "bambu-studio";
    };
  };
}
