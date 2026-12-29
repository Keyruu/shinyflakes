{ den, ... }:
{
  den.aspects.server.pocket-id.nixos =
    {
      config,
      lib,
      oidc-config,
      ...
    }:
    let
      inherit (den) people;
      clients = oidc-config;
      icon =
        name:
        "https://raw.githubusercontent.com/homarr-labs/dashboard-icons/a3b1928ca23eb004d33577c7473474aeb0d58bef/png/${name}.png";
      logos = {
        calibre-web.logo_url = icon "calibre-web";
        gatus.logo_url = icon "gatus";
        gotify.logo_url = icon "gotify";
        grafana.logo_url = icon "grafana";
        headscale.logo_url = icon "headscale";
        immich.logo_url = icon "immich";
        jellyfin.logo_url = icon "jellyfin";
        karakeep = {
          logo_url = icon "karakeep";
          dark_logo_url = icon "karakeep-dark";
        };
        matrix = {
          logo_url = icon "matrix";
          dark_logo_url = icon "matrix-light";
        };
        norish.logo_url = "https://raw.githubusercontent.com/norish-recipes/norish/218b597c0dc89d1cd039944344f172860f07ed2a/apps/web/public/brand/icon-512.png";
        paperless.logo_url = icon "paperless-ngx";
        qui.logo_url = icon "qui";
        seerr.logo_url = icon "seerr";
        shelfmark.logo_url = icon "shelfmark";
        silo.logo_url = icon "silo-server";
      };
      secrets = config.sops.secrets;
      groupName = name: "${lib.replaceStrings [ "-" ] [ "_" ] name}_users";
      sharedGroups = map (c: groupName c.name) (builtins.filter (c: c.allUsers) clients);
      grants = p: lib.unique (p.staticGroups ++ sharedGroups ++ map groupName p.service-access);
      groups = lib.unique (
        map (s: groupName s.name) clients ++ lib.concatMap grants (lib.attrValues people)
      );
      public = c: c.tokenEndpointAuthMethod == "none";
      clientSecret = c: "${c.clientId}ClientSecret";
      confidential = builtins.filter (c: !public c) clients;
      users = lib.mapAttrs (_: p: {
        inherit (p) email;
        # The provider sends its own verification flag, bypassing Pocket ID's signup default.
        email_verified = true;
        display_name = p.displayname;
        disabled = p.pocketId.disabled;
        is_admin = !p.pocketId.disabled && builtins.elem "admin" p.staticGroups;
        groups = if p.pocketId.disabled then [ ] else grants p;
      }) people;
    in
    {
      assertions = [
        {
          assertion = lib.allUnique (map (u: lib.toLower u.email) (lib.attrValues users));
          message = "Pocket ID v3 requires unique email addresses, ignoring case.";
        }
        {
          assertion = lib.any (u: u.is_admin) (lib.attrValues users);
          message = "Pocket ID needs at least one active administrator in den.people.";
        }
        {
          assertion =
            lib.allUnique (map (c: c.clientId) clients) && lib.allUnique (map (c: groupName c.name) clients);
          message = "Pocket ID client IDs and normalized service groups must be unique.";
        }
      ];

      sops.secrets = lib.genAttrs (map clientSecret confidential) (_: {
        restartUnits = [ "declarative-pocket-id.service" ];
      });
      services.pocket-id.runtime = {
        enable = true;
        group = lib.genAttrs groups (name: {
          friendly_name = lib.replaceStrings [ "_" ] [ " " ] name;
        });
        user = users;
        client = lib.listToAttrs (
          map (
            c:
            lib.nameValuePair c.name (
              {
                name = c.title;
                client_id = c.clientId;
                callback_urls = c.redirectUris;
                pkce_enabled = c.requirePkce;
                is_public = public c;
                launch_url = "https://${c.domain}";
                allowed_user_groups = [ (groupName c.name) ];
              }
              // (logos.${c.name} or { })
              // lib.optionalAttrs (!public c) {
                client_secretFile = secrets.${clientSecret c}.path;
              }
            )
          ) clients
        );
      };
    };
}
