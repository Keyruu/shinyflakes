{ pkgs, ... }:
let
  # renovate: datasource=git-refs depName=https://github.com/raycast/extensions branch=main
  rev = "49dc935c5bbdbf41ee981b5fafdf6edcfb763715";
in
pkgs.callPackage ./_raycast-extension.nix { } {
  name = "calendar";
  inherit rev;
  hash = "sha256-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=";
  npmDepsHash = "sha256-sOAhwF++BxiVt6bCzXo2bWbg0NcDeOX2p0gz+FIbeIA=";
}
