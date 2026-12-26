{ pkgs, ... }:
pkgs.buildGoModule (finalAttrs: {
  pname = "tailmux";
  # update: nix-update
  version = "2.1.2";
  src = pkgs.fetchFromGitHub {
    owner = "GrowlyX";
    repo = "tailmux";
    tag = "v${finalAttrs.version}";
    hash = "sha256-Stczd5nRGmFBEnHvMAy+rJetAYQbEEV/gcfUru2uZlU=";
  };
  vendorHash = "sha256-cxV5ll4yPgn1eIfeUChnARNdQtbv614MOzSh6vPERHs=";
  subPackages = [ "cmd/tailmux" ];
  ldflags = [ "-X main.version=${finalAttrs.version}" ];
  meta = {
    mainProgram = "tailmux";
    license = pkgs.lib.licenses.bsd3;
    platforms = pkgs.lib.platforms.linux;
  };
})
