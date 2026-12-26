{ pkgs, ... }:
pkgs.writeShellApplication {
  name = "publish-nixos-release";
  # nix-store comes from the caller's PATH (glass's iets).
  runtimeInputs = with pkgs; [
    coreutils
    gitMinimal
    jq
    util-linux
  ];
  text = builtins.readFile ./publish-nixos-release.sh;
}
