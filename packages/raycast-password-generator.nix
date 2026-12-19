{ pkgs, ... }:
let
  # renovate: datasource=git-refs depName=https://github.com/raycast/extensions branch=main
  rev = "17515b2545ffe8e264a3ed12787b20819de9352e";
in
pkgs.callPackage ./_raycast-extension.nix { } {
  name = "password-generator";
  inherit rev;
  hash = "sha256-C+JBV7icvTZglBwoAnRazlFTf1SStGpWRRM5/1hn0ZI=";
  npmDepsHash = "sha256-M04y+zWtDqNwHZLvA4SR/nJJp3Qc0+z6k8xo66wT6qM=";
}
