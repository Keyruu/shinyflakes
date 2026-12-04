{ pkgs, ... }:
let
  # renovate: datasource=git-refs depName=https://github.com/raycast/extensions branch=main
  rev = "ae29937108f5695d593bef7834bc090ad0db76f3";
in
pkgs.callPackage ./_raycast-extension.nix { } {
  name = "gif-search";
  inherit rev;
  hash = "sha256-RqlRNjbhzQ526x5+FJYhar9Edj6xtGeKiOq3Q3ncvOk=";
  npmDepsHash = "sha256-XbHI+2kn1I9e7Bz8AvRNrx51txaOHy2t5mdAYNdOb+0=";
}
