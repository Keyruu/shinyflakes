{ pkgs, ... }:
let
  # renovate: datasource=git-refs depName=https://github.com/raycast/extensions branch=main
  rev = "5a64524918e1af26a582bb33d608cf535dd84329";
in
pkgs.callPackage ./_raycast-extension.nix { } {
  name = "gif-search";
  inherit rev;
  hash = "sha256-E7uzn4U/6tALc9Y5xM+xffFhgIKYaJ0sMFWSFT3uBBI=";
  npmDepsHash = "sha256-/zl+BRCilBByYkk7AyFqlfFgwKl7MXkaKP3BCDwbk8M=";
}
