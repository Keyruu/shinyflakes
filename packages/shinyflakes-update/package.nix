{
  inputs,
  pkgs,
  ...
}:
pkgs.writeShellApplication {
  name = "shinyflakes-update";
  runtimeInputs = with pkgs; [
    git
    openssh
    nix
    nix-update
    skopeo
    inputs.tack.packages.${pkgs.stdenv.hostPlatform.system}.default
  ];
  text = ''
    exec ${pkgs.python3}/bin/python3 -I ${./update.py} "$@"
  '';
}
