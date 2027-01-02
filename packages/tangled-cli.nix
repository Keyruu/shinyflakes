{ pkgs, ... }:
# Upstream's static release binary. Building it from the tangled input compiles
# its whole Rust workspace again whenever the knot or bobbin change.
pkgs.stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "tangled-cli";
  # bump by hand: the updater has no datasource for Tangled tags
  version = "0.1.0";
  src = pkgs.fetchurl {
    url = "https://tangled.org/tangled.org/core/tags/cli-v${finalAttrs.version}/download/tangled-v${finalAttrs.version}-x86_64-linux.tar.gz";
    hash = "sha256-lEWQ8ib2BEf4kYb+scBih+sUYIQ9rOxXU+QVCBoO23M=";
  };
  installPhase = ''
    runHook preInstall
    mkdir -p $out
    cp -r bin share $out/
    runHook postInstall
  '';
  doInstallCheck = true;
  installCheckPhase = ''
    HOME=$TMPDIR $out/bin/tangled --version | grep -F ${finalAttrs.version}
  '';
  meta = {
    description = "Work with Tangled repositories, issues and pull requests from the terminal";
    license = pkgs.lib.licenses.mit;
    mainProgram = "tangled";
    platforms = [ "x86_64-linux" ];
  };
})
