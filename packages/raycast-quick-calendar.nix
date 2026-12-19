{ pkgs, ... }:
let
  # renovate: datasource=git-refs depName=https://github.com/raycast/extensions branch=main
  rev = "17515b2545ffe8e264a3ed12787b20819de9352e";
in
pkgs.callPackage ./_raycast-extension.nix { } {
  name = "calendar";
  inherit rev;
  hash = "sha256-/WWHDM6KtEbA9B/DumX6hvqfIvyLENmoy5e3o0hanZA=";
  npmDepsHash = "sha256-FeVPsE9dl0YCNA0rQfHGsuzxZYz++AGZCCnWVxwq2pY=";
}
