{ pkgs, ... }:
pkgs.writeShellApplication {
  name = "publish-nixos-release";
  # Keep the caller's Nix on PATH so the Glass runner uses iets.
  runtimeInputs = with pkgs; [
    coreutils
    gitMinimal
    gnugrep
    jq
    util-linux
  ];
  text = builtins.readFile ./publish-nixos-release.sh;
}
