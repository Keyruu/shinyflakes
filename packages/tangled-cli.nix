{ inputs, pkgs }:
let
  system = pkgs.stdenv.hostPlatform.system;
in
inputs.tangled.packages.${system}.cli.overrideAttrs (old: {
  # upstream release profile is fat LTO + 1 codegen unit: single-threaded, takes minutes
  CARGO_PROFILE_RELEASE_LTO = "false";
  CARGO_PROFILE_RELEASE_CODEGEN_UNITS = "16";
})
