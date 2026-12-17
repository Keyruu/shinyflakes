{
  lib,
  stdenvNoCC,
  fetchurl,
  versionCheckHook,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "pocket-id";
  version = "3.2.0";

  src = fetchurl {
    url = "https://github.com/pocket-id/pocket-id/releases/download/v${finalAttrs.version}/pocket-id_linux_amd64";
    hash = "sha256-hSdhlWz/YU2hhSWzlb41g9oKgz0+ujL/HmLnm3YKi2o=";
  };

  # The v3 bootstrap verifies this exact gzip beside the executable before migrating v1/v2 databases.
  upgradeTool = fetchurl {
    url = "https://github.com/pocket-id/upgrade/releases/download/v3.12.0/pocket-id-upgrade_linux_amd64.gz";
    hash = "sha256-7V5iNTZGeFZqxJkw3okMmRGaZoHKdi9VCRW6E0XLCGQ=";
  };

  dontUnpack = true;
  installPhase = ''
    runHook preInstall
    install -Dm755 "$src" "$out/bin/pocket-id"
    install -m644 "$upgradeTool" "$out/bin/pocket-id-upgrade_linux_amd64.gz"
    runHook postInstall
  '';

  nativeInstallCheckInputs = [ versionCheckHook ];
  doInstallCheck = true;
  versionCheckProgramArg = "version";

  meta = {
    mainProgram = "pocket-id";
    license = lib.licenses.bsd2;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = [ "x86_64-linux" ];
  };
})
