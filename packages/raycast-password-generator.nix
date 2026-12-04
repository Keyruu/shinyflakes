{ pkgs, ... }:
let
  # renovate: datasource=git-refs depName=https://github.com/raycast/extensions branch=main
  rev = "ae29937108f5695d593bef7834bc090ad0db76f3";
in
pkgs.callPackage ./_raycast-extension.nix { } {
  name = "password-generator";
  inherit rev;
  hash = "sha256-49CvREXw5jVsveZ1Qx75Lj7R6Xy3GmAc+Ma5125rPeI=";
  npmDepsHash = "sha256-ZuXJbesD5Ip24GERElGMCDZ/b3P7488+/or/XMnY91k=";
}
