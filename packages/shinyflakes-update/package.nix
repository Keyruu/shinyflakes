{
  inputs,
  pkgs,
}:
let
  system = pkgs.stdenv.hostPlatform.system;
in
pkgs.writeShellApplication {
  name = "shinyflakes-update";
  runtimeInputs = with pkgs; [
    git
    openssh
    nix
    nix-update
    nodejs # npm
    prefetch-npm-deps
    skopeo
    dix
    inputs.tack.packages.${system}.default
    # pull requests; must be logged in as the bot (see the service aspect)
    (import ../tangled-cli.nix { inherit inputs pkgs; })
  ];
  # Node runs the TypeScript directly by stripping its types.
  text = ''
    exec ${pkgs.nodejs}/bin/node ${./.}/update.mts "$@"
  '';
}
