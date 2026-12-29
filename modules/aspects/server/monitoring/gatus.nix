{ lib, ... }:
let
  backupWindow = import ./_backup-window.nix;
in
{
  den.aspects.server.gatus = {
    nixos =
      { config, monitor, ... }:
      let
        site = config.services.my.gatus;
        isInternal = d: lib.hasSuffix ".lab.keyruu.de" d || lib.hasSuffix ".port.peeraten.net" d;

        mkEndpoint = entry: {
          name = entry.name;
          url = if entry.url != null then entry.url else entry.fullUrl;
          inherit (entry) interval conditions;
          group =
            if entry.domain == null then
              "External"
            else if isInternal entry.domain then
              "Internal"
            else
              "External";
          alerts = [ { type = "gotify"; } ];
        };

        endpoints = map mkEndpoint monitor;

        localDomains = lib.concatMap (
          entry: lib.optional (entry.domain != null && isInternal entry.domain) entry.domain
        ) monitor;
      in
      {
        networking.hosts."127.0.0.1" = localDomains;

        networking.firewall.interfaces.${config.services.mesh.interface}.allowedTCPPorts = [ site.port ];

        services.my.gatus = {
          title = "Service Status";
          description = "Check which services are online and see recent outages.";
          domain = "status.peeraten.net";
          port = 8044;
          monitor.enable = false;
          oidc = {
            enable = true;
            allUsers = true;
            redirectUris = [ "https://${site.domain}/authorization-code/callback" ];
            scopes = [ "openid" ];
          };
        };

        sops = {
          secrets.gatusGotifyToken = { };
          secrets.gatusClientSecret = { };
          templates."gatus.env" = {
            restartUnits = [ "gatus.service" ];
            content = ''
              GATUS_GOTIFY_TOKEN=${config.sops.placeholder.gatusGotifyToken}
              GATUS_CLIENT_SECRET=${config.sops.placeholder.gatusClientSecret}
            '';
          };
        };

        services.gatus = {
          enable = true;
          environmentFile = config.sops.templates."gatus.env".path;
          openFirewall = false;
          settings = {
            web.port = site.port;
            security.oidc = {
              issuer-url = "https://id.peeraten.net";
              redirect-url = lib.head site.oidc.redirectUris;
              client-id = site.oidc.clientId;
              client-secret = "\${GATUS_CLIENT_SECRET}";
              inherit (site.oidc) scopes;
            };
            storage = {
              type = "sqlite";
              path = "/var/lib/gatus/data.db";
            };
            ui = {
              title = site.title;
              header = "Uptime monitoring across all hosts";
              logo = "https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/png/gatus.png";
              primaryColor = "#6ea8fe";
            };
            # Checks keep running, only alerts are held back.
            maintenance = {
              inherit (backupWindow) start duration timezone;
            };
            alerting.gotify = {
              server-url = "https://notify.keyruu.de";
              token = "\${GATUS_GOTIFY_TOKEN}";
              title = "Gatus";
              default-alert = {
                enabled = true;
                send-on-resolved = true;
                failure-threshold = 5;
                success-threshold = 5;
              };
            };
            inherit endpoints;
          };
        };
      };
  };
}
