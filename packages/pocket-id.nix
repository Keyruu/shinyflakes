{
  lib,
  stdenvNoCC,
  fetchurl,
  versionCheckHook,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "pocket-id";
  # update: nix-update
  version = "3.4.0";

  src = fetchurl {
    url = "https://github.com/pocket-id/pocket-id/releases/download/v${finalAttrs.version}/pocket-id_linux_amd64";
    hash = "sha256-KKfHZALkEDqIEq6aiKg+G0LrT7calw0EAO3NcvV+gFw=";
  };

  dontUnpack = true;
  installPhase = ''
    runHook preInstall
    install -Dm755 "$src" "$out/bin/pocket-id"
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
