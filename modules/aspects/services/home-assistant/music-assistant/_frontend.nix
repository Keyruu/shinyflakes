{
  fetchFromGitHub,
  fetchPnpmDeps,
  nodejs,
  pnpm_11,
  pnpmBuildHook,
  pnpmConfigHook,
  stdenvNoCC,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "music-assistant-frontend-karaoke";
  version = "2.17.297.post4";

  src = fetchFromGitHub {
    owner = "music-assistant";
    repo = "frontend";
    rev = "871076355b19c6c96f5dd38fef7147cff40bba8c";
    hash = "sha256-PNpmMUtVJsHFfPn8iOT4hJ35x6hv5jU5Yjm8MoPPGB4=";
  };

  patches = [
    ./patches/frontend-karaoke-lyrics.patch
    ./patches/frontend-offline-fonts.patch
  ];

  nativeBuildInputs = [
    nodejs
    pnpm_11
    pnpmConfigHook
    pnpmBuildHook
  ];

  pnpmDeps = fetchPnpmDeps {
    inherit (finalAttrs) pname version src;
    pnpm = pnpm_11;
    fetcherVersion = 5;
    hash = "sha256-KZOOytT6GaMmGOh1ZX2Gnn25j+dxirEJ8G2GFtKewZY=";
  };

  installPhase = ''
    runHook preInstall

    test -s music_assistant_frontend/index.html
    test -s music_assistant_frontend/__init__.py
    cp -r music_assistant_frontend "$out"

    runHook postInstall
  '';
})
