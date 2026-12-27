{ pkgs, ... }:
let
  # update: datasource=git-refs depName=https://github.com/raycast/extensions branch=main path=extensions/gif-search
  rev = "7705eb923c4fc5e012ea5d3de55b3ea87bacd91c";
in
pkgs.callPackage ./_raycast-extension.nix { } {
  name = "gif-search";
  inherit rev;
  hash = "sha256-RqlRNjbhzQ526x5+FJYhar9Edj6xtGeKiOq3Q3ncvOk=";
  npmDepsHash = "sha256-XbHI+2kn1I9e7Bz8AvRNrx51txaOHy2t5mdAYNdOb+0=";
}
