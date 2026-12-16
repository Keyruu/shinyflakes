# Keep the trial private until the first administrator has been provisioned.
{ ... }:
{
  den.aspects.server.pocket-id.nixos =
    {
      config,
      lib,
      ...
    }:
    let
      site = config.services.my.pocket-id;
    in
    {
      config = lib.mkIf config.services.pocket-id.enable {
        services.pocket-id.settings.APP_URL = "https://${site.domain}";
        services.my.pocket-id = {
          title = "Pocket ID";
          domain = "id.peeraten.net";
          port = config.services.pocket-id.settings.PORT;
          dashboard.enable = false;
          proxy = {
            server = "caddy";
            cloudflareOnly = true;
            waf = true;
          };
          monitor = {
            enable = site.proxy.enable;
            healthPath = "/healthz";
            conditions = [ "[STATUS] == 204" ];
          };
          backup = {
            enable = true;
            paths = [ config.services.pocket-id.dataDir ];
            systemd.unit = "pocket-id.service";
          };
        };
      };
    };
}
