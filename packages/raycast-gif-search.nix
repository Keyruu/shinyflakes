{ pkgs, ... }:
let
  # update: datasource=git-refs depName=https://github.com/raycast/extensions branch=main path=extensions/gif-search
  rev = "27f6de4ba59c6c061ca24c142e2ed2e07b98f82b";
in
pkgs.callPackage ./_raycast-extension.nix { } {
  name = "gif-search";
  inherit rev;
  hash = "sha256-E7uzn4U/6tALc9Y5xM+xffFhgIKYaJ0sMFWSFT3uBBI=";
  npmDepsHash = "sha256-/zl+BRCilBByYkk7AyFqlfFgwKl7MXkaKP3BCDwbk8M=";
}
