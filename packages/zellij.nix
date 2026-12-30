{ inputs, pkgs }:
let
  # Crane's default jaq TOML writer hangs evaluation here.
  craneLib = (inputs.crane.mkLib pkgs).overrideScope (
    final: prev: {
      writeTOML = pkgs.writers.writeTOML;
    }
  );
  src = inputs.zellij;
in
craneLib.buildPackage {
  pname = "zellij";
  version = "0.46.0-fork";
  inherit src;
  cargoExtraArgs = "--locked --no-default-features --features plugins_from_target,web_server_capability,terminal";
  env = {
    OPENSSL_NO_VENDOR = 1;
    # upstream release profile is fat LTO + 1 codegen unit: single-threaded, takes minutes
    CARGO_PROFILE_RELEASE_LTO = "false";
    CARGO_PROFILE_RELEASE_CODEGEN_UNITS = "16";
  };

  nativeBuildInputs = [
    pkgs.pkg-config
    (pkgs.lib.getDev pkgs.curl)
  ];
  buildInputs = [
    pkgs.curl
    pkgs.openssl
  ];

  doCheck = false;
  meta.mainProgram = "zellij";
}
