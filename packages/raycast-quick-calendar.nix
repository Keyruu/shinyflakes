{ pkgs, ... }:
let
  # renovate: datasource=git-refs depName=https://github.com/raycast/extensions branch=main
  rev = "ae29937108f5695d593bef7834bc090ad0db76f3";
in
pkgs.callPackage ./_raycast-extension.nix { } {
  name = "calendar";
  inherit rev;
  hash = "sha256-qJ6/n4ZXlYF11kiCKddaJp6hHNbhdK6STrOY5rZT4Ck=";
  npmDepsHash = "sha256-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=";
}
