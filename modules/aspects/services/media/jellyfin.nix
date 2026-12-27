{ ... }:
{
  den.aspects.services.media.jellyfin = {
    nixos =
      {
        config,
        pkgs,
        self',
        ...
      }:
      let
        my = config.services.my.jellyfin;
        domain = "tv.peeraten.net";
        oidProvider = ''
          <item>
            <key>
              <string>pocketid</string>
            </key>
            <value>
              <PluginConfiguration>
                <OidEndpoint>https://id.peeraten.net</OidEndpoint>
                <OidClientId>jellyfin</OidClientId>
                <OidSecret>${config.sops.placeholder.jellyfinClientSecret}</OidSecret>
                <Enabled>true</Enabled>
                <EnableAuthorization>true</EnableAuthorization>
                <EnableAllFolders>true</EnableAllFolders>
                <EnabledFolders />
                <AdminRoles>
                  <string>jellyfin_admins</string>
                </AdminRoles>
                <Roles>
                  <string>jellyfin_users</string>
                  <string>jellyfin_admins</string>
                </Roles>
                <EnableFolderRoles>false</EnableFolderRoles>
                <EnableLiveTvRoles>false</EnableLiveTvRoles>
                <EnableLiveTv>true</EnableLiveTv>
                <EnableLiveTvManagement>false</EnableLiveTvManagement>
                <LiveTvRoles />
                <LiveTvManagementRoles />
                <FolderRoleMappings />
                <DefaultUsernameClaim>preferred_username</DefaultUsernameClaim>
                <RoleClaim>groups</RoleClaim>
                <OidScopes>
                  <string>groups</string>
                </OidScopes>
                <DisableHttps>false</DisableHttps>
                <DoNotValidateEndpoints>false</DoNotValidateEndpoints>
                <DoNotValidateIssuerName>false</DoNotValidateIssuerName>
                <SchemeOverride>https</SchemeOverride>
                <DisablePushedAuthorization>true</DisablePushedAuthorization>
              </PluginConfiguration>
            </value>
          </item>
        '';
      in
      {
        sops.secrets.jellyfinClientSecret = { };

        sops.templates."jellyfin-sso.xml" = {
          restartUnits = [ "jellyfin.service" ];
          content = ''
            <?xml version="1.0" encoding="utf-8"?>
            <PluginConfiguration xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema">
              <SamlConfigs />
              <OidConfigs>
                ${oidProvider}
              </OidConfigs>
            </PluginConfiguration>
          '';
        };

        services.my.jellyfin = {
          zfs = true;
          port = 8096;
          domain = domain;
          title = "Jellyfin";
          description = "Watch movies and TV shows from the shared media library.";
          oidc = {
            enable = true;
            redirectUris = [ "https://${domain}/sso/OID/redirect/pocketid" ];
            # jellyfin plugin needs `groups` scope (no email)
            scopes = [
              "openid"
              "profile"
              "groups"
            ];
            requirePkce = true;
            # PAR is disabled in the plugin config (mixed auth styles), token redemption uses post
            tokenEndpointAuthMethod = "client_secret_post";
          };
          proxy = {
            enable = true;
            cert = {
              provided = false;
              host = domain;
            };
          };
          backup.enable = true;
          stack = {
            enable = true;
            directories = [
              "config"
              "cache"
            ];
            security = {
              enable = true;
              # idle ~35, ~110 with one transcode; each ffmpeg adds roughly 60-80 threads
              pidsLimit = 1024;
            };

            containers = {
              jellyfin = {
                containerConfig = {
                  # update: changelog=jellyfin/jellyfin
                  image = "ghcr.io/jellyfin/jellyfin:10.11.11";
                  # AMD Renoir iGPU for VAAPI transcoding; the render node is enough,
                  # card0 would add modesetting access
                  devices = [ "/dev/dri/renderD128:/dev/dri/renderD128" ];
                  # container root has no DAC_OVERRIDE, so it needs the host's `users`
                  # group (100) for media that is not world-readable
                  addGroups = [ "100" ];
                  # shutdown takes 30-50s; the default kills it after 10s
                  stopTimeout = 60;
                  volumes = [
                    "${my.stack.path}/config:/config"
                    "${my.stack.path}/cache:/cache"
                    "/main/media:/media"
                  ];
                  publishPorts = [
                    "127.0.0.1:${toString my.port}:8096"
                    "${config.services.mesh.ip}:${toString my.port}:8096"
                  ];
                };
                unitConfig = {
                  "X-RestartTrigger" = [ "${self'.packages.jellyfin-sso-plugin}" ];
                };
                # copy instead of ro mount — the plugin writes user-link state back into its
                # config XML during login; declarative config still wins on every restart
                serviceConfig.ExecStartPre = [
                  "${pkgs.coreutils}/bin/install -Dm600 ${
                    config.sops.templates."jellyfin-sso.xml".path
                  } ${my.stack.path}/config/plugins/configurations/SSO-Auth.xml"
                  # Copy the plugin on every start, so updates replace the old files.
                  # jellyfin rewrites meta.json and aborts if it can't.
                  "${pkgs.writeShellScript "jellyfin-sso-plugin" ''
                    set -eu
                    dir=${my.stack.path}/config/plugins/sso-authentication
                    ${pkgs.coreutils}/bin/rm -rf "$dir"
                    ${pkgs.coreutils}/bin/cp -rT --no-preserve=mode,ownership ${self'.packages.jellyfin-sso-plugin} "$dir"
                  ''}"
                ];
              };
            };
          };
        };
      };
  };
}
