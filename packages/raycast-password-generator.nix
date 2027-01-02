{ pkgs, ... }:
let
  # update: datasource=git-refs depName=https://github.com/raycast/extensions branch=main path=extensions/password-generator
  rev = "27f6de4ba59c6c061ca24c142e2ed2e07b98f82b";
in
pkgs.callPackage ./_raycast-extension.nix { } {
  name = "password-generator";
  inherit rev;
  hash = "sha256-slcJKWWISpK6n2A0XRC2wWKx+kqy92SHQ4Q3V+neGl4=";
  npmDepsHash = "sha256-M04y+zWtDqNwHZLvA4SR/nJJp3Qc0+z6k8xo66wT6qM=";
}
