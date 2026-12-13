{ inputs, lib, ... }:
{
  den.aspects.server.comin = {
    nixos = { config, pkgs, ... }: {
      imports = [
        inputs.comin.nixosModules.comin
      ];

      sops.secrets = {
        cominForgejoToken = lib.mkIf (config.services.comin.manifest == null) { };
        cominGotifyToken = { };
      };

      services.comin =
        let
          gitMode = config.services.comin.manifest == null;
          comin-notify = pkgs.writeShellApplication {
            name = "comin-notify";
            runtimeInputs = [ pkgs.gotify-cli ];
            text = # sh
              ''
                GOTIFY_TOKEN=$(cat ${config.sops.secrets.cominGotifyToken.path})
                export GOTIFY_TOKEN

                status="''${COMIN_STATUS:-unknown}"
                hostname="''${COMIN_HOSTNAME:-unknown}"
                phase="''${COMIN_PHASE:-unknown}"
                gitRef="''${COMIN_GIT_REF:-}"
                gitMsg="''${COMIN_GIT_MSG:-''${COMIN_REVISION:-}}"
                generation="''${COMIN_GENERATION:-}"
                errorMsg="''${COMIN_ERROR_MSG:-}"

                title="[$phase] $hostname: $status"
                if [ "$status" = "done" ] || [ "$status" = "built" ] || [ "$status" = "already built" ]; then
                  priority=4
                  message="Host: $hostname
                Phase: $phase
                Status: $status
                Git Ref: $gitRef
                Commit: $gitMsg
                Generation: $generation"
                else
                  priority=8
                  message="Host: $hostname
                Phase: $phase
                Status: $status
                Git Ref: $gitRef
                Commit: $gitMsg
                Generation: $generation
                Error: $errorMsg"
                fi

                if ! gotify push \
                  --url "https://notify.keyruu.de" \
                  --title "$title" \
                  --priority "$priority" \
                  "$message"; then
                  echo "Failed to send gotify notification" >&2
                fi
              '';
          };
        in
        {
          enable = true;
          hostname = config.networking.hostName;
          submodules = gitMode;
          remotes = lib.optionals gitMode [
            {
              name = "forgejo";
              url = "https://git.keyruu.de/lucas/shinyflakes.git";
              auth = {
                username = "x-access-token";
                access_token_path = config.sops.secrets.cominForgejoToken.path;
              };
              branches.main.name = "main";
            }
            {
              name = "github";
              url = "https://github.com/Keyruu/shinyflakes.git";
              branches.main.name = "main";
            }
          ];

          postBuildCommand = "${comin-notify}/bin/comin-notify";
          postDeploymentCommand = "${comin-notify}/bin/comin-notify";
        };
    };
  };
}
