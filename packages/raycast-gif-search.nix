{ pkgs, ... }:
let
  # renovate: datasource=git-refs depName=https://github.com/raycast/extensions branch=main
  rev = "17515b2545ffe8e264a3ed12787b20819de9352e";
in
pkgs.callPackage ./_raycast-extension.nix { } {
  name = "gif-search";
  inherit rev;
  hash = "sha256-E7uzn4U/6tALc9Y5xM+xffFhgIKYaJ0sMFWSFT3uBBI=";
  npmDepsHash = "sha256-/zl+BRCilBByYkk7AyFqlfFgwKl7MXkaKP3BCDwbk8M=";
}
