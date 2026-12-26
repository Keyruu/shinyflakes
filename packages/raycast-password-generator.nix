{ pkgs, ... }:
let
  # renovate: datasource=git-refs depName=https://github.com/raycast/extensions branch=main
  rev = "5a64524918e1af26a582bb33d608cf535dd84329";
in
pkgs.callPackage ./_raycast-extension.nix { } {
  name = "password-generator";
  inherit rev;
  hash = "sha256-slcJKWWISpK6n2A0XRC2wWKx+kqy92SHQ4Q3V+neGl4=";
  npmDepsHash = "sha256-M04y+zWtDqNwHZLvA4SR/nJJp3Qc0+z6k8xo66wT6qM=";
}
