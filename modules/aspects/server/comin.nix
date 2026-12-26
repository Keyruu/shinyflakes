{ den, ... }:
{
  den.aspects.server.comin = {
    includes = [ den.aspects.core.comin ];

    nixos =
      { config, pkgs, ... }:
      let
        cacheIp = den.people.lucas.devices.glass.ip;
        cacheHost = "deploy-cache.lab.keyruu.de";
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
              revision="''${COMIN_REVISION:-unknown}"
              generation="''${COMIN_GENERATION:-}"
              errorMsg="''${COMIN_ERROR_MSG:-}"

              title="[$phase] $hostname: $status"
              if [ "$status" = "done" ] || [ "$status" = "built" ] || [ "$status" = "already built" ]; then
                priority=4
                message="Host: $hostname
              Phase: $phase
              Status: $status
              Revision: $revision
              Generation: $generation"
              else
                priority=8
                message="Host: $hostname
              Phase: $phase
              Status: $status
              Revision: $revision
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
        sops.secrets.cominGotifyToken = { };

        networking.hosts = {
          ${cacheIp} = [ cacheHost ];
          # Nix queries IPv6 separately; otherwise the public wildcard sends it to Cloudflare.
          "::ffff:${cacheIp}" = [ cacheHost ];
        };

        services.comin = {
          fetcher.manifest.cacheUrl = "https://${cacheHost}:7443";
          postBuildCommand = "${comin-notify}/bin/comin-notify";
          postDeploymentCommand = "${comin-notify}/bin/comin-notify";
        };
      };
  };
}
