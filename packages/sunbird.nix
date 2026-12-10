{
  pkgs,
  ...
}:
let
  version = "2.0.100825";
  site = "https://assets.sunbird.tools/prerelease";

  phoenix = pkgs.stdenvNoCC.mkDerivation {
    pname = "discord-phoenix";
    inherit version;
    src = pkgs.fetchurl {
      name = "discord-phoenix-linux-x64.distro";
      url = "https://development.dl2.discordapp.net/distro/phoenix/development/linux/x64/${version}/full.distro";
      hash = "sha256-DXwvix5nLvluDtKT46Urf/IEvJfuE2pXh/3+V73aVAI=";
    };
    nativeBuildInputs = [ pkgs.brotli ];
    dontUnpack = true;
    installPhase = ''
      mkdir -p "$out"
      brotli -d < "$src" | tar -xf - --strip-components=1 -C "$out"
      chmod +x "$out/bin/discord-phoenix"
    '';
    meta.sourceProvenance = [ pkgs.lib.sourceTypes.binaryNativeCode ];
  };

  phoenixFhs = pkgs.buildFHSEnv {
    name = "discord-phoenix-fhs";
    targetPkgs =
      p: with p; [
        alsa-lib
        atk
        at-spi2-atk
        at-spi2-core
        cairo
        cups
        dbus
        expat
        fontconfig
        freetype
        gdk-pixbuf
        glib
        gtk3
        libappindicator
        libdbusmenu
        libdrm
        libgbm
        libglvnd
        libnotify
        libpulseaudio
        libuuid
        libva
        libx11
        libxcb
        libxcomposite
        libxcursor
        libxdamage
        libxext
        libxfixes
        libxi
        libxkbcommon
        libxrandr
        libxrender
        libxshmfence
        libxscrnsaver
        libxtst
        libcxx
        nspr
        nss
        pango
        pciutils
        pipewire
        stdenv.cc.cc.lib
        systemdLibs
        wayland
      ];
    runScript = "${phoenix}/bin/discord-phoenix";
  };
in
pkgs.writeShellApplication {
  name = "sunbird";
  runtimeInputs = [
    pkgs.coreutils
    pkgs.curl
    pkgs.jq
    pkgs.python3
  ];
  text = ''
    data="''${XDG_DATA_HOME:-$HOME/.local/share}/sunbird"
    mkdir -p "$data"

    manifest=$(curl --fail --silent --show-error --location "${site}/version.json")
    loader="libphoenix-linux-x86_64.so"
    expected=$(jq --exit-status --raw-output --arg loader "$loader" '.loader_crcs[$loader]' <<< "$manifest")
    installed="$data/libphoenix.so"

    if [ ! -f "$installed" ] || [ "$(python -c 'import sys, zlib; print(zlib.crc32(open(sys.argv[1], "rb").read()))' "$installed")" != "$expected" ]; then
      temporary=$(mktemp "$data/libphoenix.so.XXXXXX")
      trap 'rm -f "$temporary"' EXIT
      curl --fail --silent --show-error --location "${site}/plugins/$loader" --output "$temporary"
      actual=$(python -c 'import sys, zlib; print(zlib.crc32(open(sys.argv[1], "rb").read()))' "$temporary")
      if [ "$actual" != "$expected" ]; then
        echo "Sunbird loader checksum mismatch" >&2
        exit 1
      fi
      mv "$temporary" "$installed"
      trap - EXIT
    fi

    export LD_PRELOAD="$installed''${LD_PRELOAD:+:$LD_PRELOAD}"
    exec ${phoenixFhs}/bin/discord-phoenix-fhs "$@"
  '';
  meta = {
    description = "Discord Phoenix with the Sunbird plugin runtime";
    homepage = "https://sunbird.tools/";
    license = pkgs.lib.licenses.unfree;
    sourceProvenance = [ pkgs.lib.sourceTypes.binaryNativeCode ];
    mainProgram = "sunbird";
    platforms = [ "x86_64-linux" ];
  };
}
