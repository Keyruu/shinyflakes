{ ... }:
{
  den.aspects.services.forgejo-runner = {
    nixos =
      {
        pkgs,
        config,
        inputs',
        ...
      }:
      {
        sops.secrets.forgejoRunnerToken = { };

        # NikS3 automatically attaches local build logs unless it cannot read them.
        systemd.services.forgejo-runner-nix.serviceConfig.InaccessiblePaths = [ "-/nix/var/log/nix/drvs" ];

        services.forgejo-runner = {
          package = pkgs.forgejo-runner;
          instances.nix = {
            settings = {
              cache.enabled = true;
              server.connections.default = {
                url = "https://git.keyruu.de";
                uuid = "500c43fe-394f-4b10-aac2-6f6b1595e4d2";
              };
              runner.labels = [
                "nixos-${pkgs.stdenv.hostPlatform.system}:host"
              ];
            };
            hostPackages = with pkgs; [
              bash
              coreutils
              curl
              jq
              direnv
              gawk
              git-lfs
              gitFull
              gnused
              config.nix.package
              inputs'.niks3.packages.niks3
              nixos-rebuild-ng
              just
              nodejs
              openssh
              wget
              trivy
            ];
            enable = true;
            secrets.server.connections.default.token_url = config.sops.secrets.forgejoRunnerToken.path;
          };
        };

      };
  };
}
