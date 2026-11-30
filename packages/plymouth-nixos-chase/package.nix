# Plymouth boot splash: the NixOS logo with a light chasing around the
# snowflake's six lambdas, plus a cyberpunk glitch burst once per loop.
#
# Vendored from plymouth-nixos-chase in github.com/DanielTallon/nix-packages
# (MIT, Copyright (c) 2026 DanielTallon; see LICENSE-MIT). Differences: the
# snowflake is drawn `scale` times bigger than in the source logo, and there is
# no video variant. The logo itself is NixOS branding artwork (CC BY 4.0).
#
# Tweak with .override { settings = { … }; } (any of these):
#   scale:  snowflake size against the source logo; 1.5:1 against the wordmark's caps (upstream) is 1.0
#   gap:    space between snowflake and wordmark, as a share of the snowflake height
#   steps:  frames per lambda (6 lambdas, so 6 * steps frames per turn)
#   ticks:  Plymouth refreshes (50 Hz) per frame; one turn = 6 * steps * ticks / 50 s
#   trail:  how many lambdas behind the lit one still glow
#   dim:    brightness of an unlit lambda, 0 to 1
#   height: logo height in pixels, drawn 1:1 (400 is ~37% of 1080p, ~28% of 1440p)
#   glitch: 0 = off; N = loop N turns of the chase with a glitch burst near the end
{
  lib,
  stdenvNoCC,
  fetchurl,
  python3,
  resvg,
  optipng,
  # One attrset rather than separate arguments: callPackage would fill `dim`
  # (and other names) with nixpkgs packages of that name.
  settings ? { },
}:
let
  inherit
    (lib.recursiveUpdate {
      steps = 4;
      ticks = 4;
      trail = 2;
      dim = 0.3;
      height = 400;
      glitch = 2;
      scale = 1.4;
      gap = 0.16;
    } settings)
    steps
    ticks
    trail
    dim
    height
    glitch
    scale
    gap
    ;

  name = "nixos-chase" + lib.optionalString (glitch > 0) "-glitch";

  # "NixOS Logo" by Simon Frankau, Tim Cuthbertson and Daniel Baker, from
  # github.com/NixOS/branding, CC BY 4.0. Logomark + wordmark, white text.
  logo = fetchurl {
    url = "https://github.com/NixOS/branding/releases/download/nixos-branding-guide-v0.2.0/nixos-logo-default-gradient-white-regular-vertical-minimal.svg";
    hash = "sha256-jHlVDGJtVs+VcyXvoT6XKiuFO6TdKu5y4VFXAkHfCWs=";
  };

  python = python3.withPackages (ps: [ ps.pillow ]);
in
stdenvNoCC.mkDerivation {
  pname = "plymouth-theme-${name}";
  version = "1.0";
  src = logo;
  dontUnpack = true;

  nativeBuildInputs = [
    python
    resvg
    optipng
  ];

  buildPhase = ''
    python3 -I ${./logo-layout.py} ${logo} logo.svg ${toString scale} ${toString gap}
    python3 -I ${./logo-chase.py} logo.svg frames ${toString steps} ${toString trail} ${toString dim}
    for f in frames/*.svg; do
      resvg --height ${toString height} "$f" "''${f%.svg}.png"
    done
    rm frames/*.svg
  ''
  + lib.optionalString (glitch > 0) ''
    python3 -I ${./logo-glitch.py} frames glitched ${toString glitch}
    rm -r frames
    mv glitched frames
  ''
  + ''
    optipng -quiet -o1 frames/*.png
  '';

  installPhase = ''
    themedir=$out/share/plymouth/themes/${name}
    mkdir -p "$themedir"
    cp frames/frame-*.png "$themedir/"
    frame_count=$(ls frames/*.png | wc -l)

    sed -e "s/FRAME_COUNT_PLACEHOLDER/$frame_count/" \
        -e "s/TICKS_PER_FRAME_PLACEHOLDER/${toString ticks}/" \
        ${./nixos-chase.script} > "$themedir/${name}.script"

    cat > "$themedir/${name}.plymouth" <<EOF
    [Plymouth Theme]
    Name=${name}
    Description=NixOS logo with a light chasing around the snowflake
    ModuleName=script

    [script]
    ImageDir=$themedir
    ScriptFile=$themedir/${name}.script
    EOF

    install -Dm644 ${./LICENSE-MIT} $out/share/doc/${name}/LICENSE-MIT
  '';

  meta = {
    description = "Plymouth boot splash: the NixOS logo with a light chasing around the snowflake";
    homepage = "https://github.com/DanielTallon/nix-packages/tree/main/plymouth-nixos-chase";
    # Scripts: MIT. Logo artwork: CC BY 4.0 (NixOS branding), adapted (animated brightness).
    license = with lib.licenses; [
      mit
      cc-by-40
    ];
    platforms = lib.platforms.linux;
  };
}
