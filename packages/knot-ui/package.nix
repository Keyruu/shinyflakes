# The knot's homepage: a Svelte single-page app built into one self-contained
# index.html (the knot serves exactly one file at `/`), plus the OAuth client
# metadata that shard's Caddy publishes next to it. See README.md.
{
  lib,
  buildNpmPackage,
  nodejs,
}:
buildNpmPackage {
  pname = "knot-ui";
  version = "0.1.0";
  inherit nodejs;

  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./package.json
      ./package-lock.json
      ./index.html
      ./tsconfig.json
      ./vite.config.ts
      ./src
    ];
  };

  npmDepsHash = "sha256-286Uow7zDguYJxV/Zwteuhp0oaiHYXWRzKOwtCdzYlw=";

  # type-check and unit tests gate the build
  preBuild = ''
    npm run check
    npm test
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p $out
    cp dist/index.html dist/oauth-client-metadata.json $out/
    runHook postInstall
  '';

  meta.description = "Browser for knot.keyruu.de with atproto OAuth for private repos";
}
