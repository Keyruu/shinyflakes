# Ships Caddy's access logs to Loki for the visitor panels in Grafana, with the
# country looked up in the GeoLite2 database that edge-protection keeps current.
{ ... }:
{
  den.aspects.server.access-logs = {
    nixos =
      { config, lib, ... }:
      lib.mkIf config.services.monitoring.logs.enable {
        services.fluent-bit.settings = {
          parsers = [
            {
              name = "caddy";
              format = "json";
            }
          ];
          pipeline = {
            inputs = [
              {
                name = "tail";
                tag = "caddy.access";
                path = "${config.services.caddy.logDir}/access-*.log";
                path_key = "file";
                parser = "caddy";
                # Entries with long headers exceed the 32k default.
                buffer_max_size = "256k";
                skip_long_lines = true;
              }
            ];
            filters = [
              {
                name = "lua";
                match = "caddy.access";
                script = "${./access-logs.lua}";
                call = "access_log";
              }
              {
                name = "modify";
                match = "caddy.access";
                Add = [
                  "hostname ${config.networking.hostName}"
                  "instance ${config.networking.hostName}"
                ];
              }
              {
                name = "geoip2";
                match = "caddy.access";
                database = "${config.services.geoipupdate.settings.DatabaseDirectory}/GeoLite2-Country.mmdb";
                lookup_key = "client_ip";
                record = "country client_ip %{country.iso_code}";
              }
            ];
          };
        };

        systemd.services.fluent-bit = {
          # The geoip2 filter fails to start without the database.
          wants = [ "geoipupdate.service" ];
          after = [ "geoipupdate.service" ];
          serviceConfig.SupplementaryGroups = [ config.services.caddy.group ];
        };
      };
  };
}
