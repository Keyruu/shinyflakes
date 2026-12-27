{ pkgs, ... }:
let
  # update: datasource=git-refs depName=https://github.com/raycast/extensions branch=main path=extensions/karakeep
  rev = "7705eb923c4fc5e012ea5d3de55b3ea87bacd91c";
in
pkgs.callPackage ./_raycast-extension.nix { } {
  name = "karakeep";
  inherit rev;
  hash = "sha256-boQR52q7RV9agCzs+c/K1rP5kcUzXRIev/pP+5hMgO8=";
  npmDepsHash = "sha256-rzZmx1Fa6Qyj6AKIClW6mscU1x/IenbAbGci2dOJwpo=";
  # karakeep's package.json overrides `ray build` with `-o dist`, so its
  # output ends up in ./dist instead of the default raycast extensions dir
  # that the upstream installPhase expects.
  installPhase = ''
    runHook preInstall
    mkdir -p $out
    cp -r dist/* $out/
    runHook postInstall
  '';
}
