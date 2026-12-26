{ pkgs, ... }:
let
  # renovate: datasource=git-refs depName=https://github.com/raycast/extensions branch=main
  rev = "5a64524918e1af26a582bb33d608cf535dd84329";
in
pkgs.callPackage ./_raycast-extension.nix { } {
  name = "calendar";
  inherit rev;
  hash = "sha256-YZpbLfb+plmXhJEvRcfINwaPG6THZWw/Xifu7CGEbzw=";
  npmDepsHash = "sha256-FeVPsE9dl0YCNA0rQfHGsuzxZYz++AGZCCnWVxwq2pY=";
}
