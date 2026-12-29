{
  inputs,
  pkgs,
}:
let
  system = pkgs.stdenv.hostPlatform.system;
  inherit (inputs.llm-agents.packages.${system}) pi;
  src = ./shinyflakes-update;
  # all of the Nix store the agent's jail gets to see
  closure = pkgs.closureInfo {
    rootPaths = [
      pi
      pkgs.cacert
      "${src}"
    ];
  };
in
pkgs.writeShellApplication {
  name = "shinyflakes-update-agent";
  runtimeInputs = with pkgs; [
    bubblewrap
    git
    gnutar
    nix
    openssh
    inputs.tack.packages.${system}.default
    (import ./tangled-cli.nix { inherit inputs pkgs; })
  ];
  runtimeEnv = {
    AGENT_IETS = "${inputs.iets.packages.${system}.default}/bin/iets";
    AGENT_PI = pkgs.lib.getExe' pi "pi";
    AGENT_CLOSURE = "${closure}/store-paths";
    AGENT_CA_BUNDLE = "${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt";
  };
  text = ''
    exec ${pkgs.nodejs}/bin/node ${src}/agent.mts "$@"
  '';
}
