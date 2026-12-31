{ pkgs, ... }:
pkgs.buildGoModule (finalAttrs: {
  pname = "tailmux";
  # update: nix-update
  version = "2.3.1";
  src = pkgs.fetchFromGitHub {
    owner = "GrowlyX";
    repo = "tailmux";
    tag = "v${finalAttrs.version}";
    hash = "sha256-AkTBaToHGpfYs92G5rrhHhGY0TY3PvsSQO/wKzG++j4=";
  };
  vendorHash = "sha256-VzI1DhTTO5YsJkNG+CzwCxuPSxTvng3T0gl5m/OdBuM=";
  subPackages = [ "cmd/tailmux" ];
  ldflags = [ "-X main.version=${finalAttrs.version}" ];
  meta = {
    mainProgram = "tailmux";
    license = pkgs.lib.licenses.bsd3;
    platforms = pkgs.lib.platforms.linux;
  };
})
