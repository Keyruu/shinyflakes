{ pkgs, ... }:
let
  pname = "flectar-mail";
  # update: nix-update --version=unstable
  version = "0.1.0-beta.2";
  src = pkgs.fetchurl {
    url = "https://github.com/flectar/mail/releases/download/v${version}/flectar-mail-${version}-linux-x64.AppImage";
    hash = "sha256-4auDJSqvx+Nfb+Hs/GEeK4Jd2VoEDdYwtMMKlO2qHWM=";
  };
  contents = pkgs.appimageTools.extract { inherit pname version src; };
in
pkgs.appimageTools.wrapType2 {
  inherit pname version src;

  extraInstallCommands = ''
    mkdir -p "$out/share"
    cp -r ${contents}/usr/share/{applications,icons} "$out/share/"
  '';

  meta = {
    description = "Native email client built with Slint and Blitz";
    homepage = "https://github.com/flectar/mail";
    license = pkgs.lib.licenses.agpl3Only;
    mainProgram = pname;
    platforms = [ "x86_64-linux" ];
  };
}
