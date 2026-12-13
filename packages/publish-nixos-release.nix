{ pkgs, ... }:
pkgs.writeShellApplication {
  name = "publish-nixos-release";
  runtimeInputs = with pkgs; [
    coreutils
    gitMinimal
    gnugrep
    jq
    nixVersions.stable
    util-linux
  ];
  text = builtins.readFile ./publish-nixos-release.sh;
}
