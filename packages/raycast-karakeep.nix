{ pkgs, ... }:
let
  # update: datasource=git-refs depName=https://github.com/raycast/extensions branch=main path=extensions/karakeep
  rev = "27f6de4ba59c6c061ca24c142e2ed2e07b98f82b";
in
pkgs.callPackage ./_raycast-extension.nix { } {
  name = "karakeep";
  inherit rev;
  hash = "sha256-KYTjDk48Jp5WRXrvLpakEgmp3yUU1HZgiRxoZeNz5kQ=";
  npmDepsHash = "sha256-yFIqcZ6/2pGAc/bve4kZy7d5yrUWhDCTyvhAMExsy9w=";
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
