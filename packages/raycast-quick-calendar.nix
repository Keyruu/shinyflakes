{ pkgs, ... }:
let
  # update: datasource=git-refs depName=https://github.com/raycast/extensions branch=main path=extensions/calendar
  rev = "27f6de4ba59c6c061ca24c142e2ed2e07b98f82b";
in
pkgs.callPackage ./_raycast-extension.nix { } {
  name = "calendar";
  inherit rev;
  hash = "sha256-YZpbLfb+plmXhJEvRcfINwaPG6THZWw/Xifu7CGEbzw=";
  npmDepsHash = "sha256-FeVPsE9dl0YCNA0rQfHGsuzxZYz++AGZCCnWVxwq2pY=";
}
