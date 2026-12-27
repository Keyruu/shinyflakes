{ pkgs, ... }:
pkgs.buildGoModule (finalAttrs: {
  pname = "tailmux";
  # update: nix-update
  version = "2.2.0";
  src = pkgs.fetchFromGitHub {
    owner = "GrowlyX";
    repo = "tailmux";
    tag = "v${finalAttrs.version}";
    hash = "sha256-z8Fi7mMnpd566u883lhS+MrNBeBgI2Uf5Vs26tHZPS8=";
  };
  vendorHash = "sha256-+sdZm32vjrJnA3Eh2BXud02NPU7BqSTkpevxyjpTeP8=";
  subPackages = [ "cmd/tailmux" ];
  ldflags = [ "-X main.version=${finalAttrs.version}" ];
  meta = {
    mainProgram = "tailmux";
    license = pkgs.lib.licenses.bsd3;
    platforms = pkgs.lib.platforms.linux;
  };
})
